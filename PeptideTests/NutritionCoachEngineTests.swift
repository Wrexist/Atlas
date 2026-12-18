import XCTest
@testable import Peptide

final class NutritionCoachEngineTests: XCTestCase {

    private let calendar = Calendar.current
    private let now = Date()

    /// Noon `daysAgo` days before today — clear of midnight and DST edges.
    private func noon(daysAgo: Int) -> Date {
        let today = calendar.startOfDay(for: now)
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today
        return calendar.date(byAdding: .hour, value: 12, to: day) ?? day
    }

    private func log(_ calories: Int, protein: Int, daysAgo: Int, into profile: inout UserProfile) {
        LifestyleDataLogic.logMealEntry(into: &profile, entry: MealEntry(
            date: noon(daysAgo: daysAgo),
            category: .lunch,
            name: "Meal",
            calories: calories,
            proteinG: protein,
            carbsG: 100,
            fatG: 50,
            source: .manual
        ))
    }

    private var loggedProfile: UserProfile {
        var profile = UserProfile.fresh
        profile.nutritionTargets = NutritionTargets(calories: 2000, proteinG: 150, carbsG: 200, fatG: 70, fiberG: 30)
        log(2000, protein: 160, daysAgo: 1, into: &profile)
        log(1800, protein: 140, daysAgo: 2, into: &profile)
        log(2200, protein: 150, daysAgo: 4, into: &profile)
        log(3000, protein: 90, daysAgo: 10, into: &profile)
        profile.weightHistory = [
            WeightEntry(date: noon(daysAgo: 20), kg: 85),
            WeightEntry(date: noon(daysAgo: 12), kg: 80),
            WeightEntry(date: noon(daysAgo: 2), kg: 79),
        ]
        return profile
    }

    func test_summary_averagesOnlyLoggedDaysInsideTheWeek() {
        let summary = NutritionCoachEngine.summary(of: loggedProfile, now: now, calendar: calendar)
        XCTAssertEqual(summary.days, 7)
        XCTAssertEqual(summary.loggedDays, 3)
        XCTAssertEqual(summary.averageCalories, 2000)
        XCTAssertEqual(summary.averageProteinG, 150)
        XCTAssertEqual(summary.averageCarbsG, 100)
    }

    func test_summary_nearEmptyDay_isLeftOutOfAveragesAndProteinCount() {
        var profile = loggedProfile
        log(60, protein: 2, daysAgo: 3, into: &profile)
        let summary = NutritionCoachEngine.summary(of: profile, now: now, calendar: calendar)
        XCTAssertEqual(summary.loggedDays, 3)
        XCTAssertEqual(summary.averageCalories, 2000)
        XCTAssertEqual(summary.proteinDaysHit, 2)
        XCTAssertEqual(summary.partialLogDays, 1)
        XCTAssertTrue(NutritionCoachEngine.brief(summary, unit: .metric).contains("left out of these numbers: 1."))
    }

    func test_summary_partialLogToday_leavesAveragesUnchanged() {
        var profile = loggedProfile
        log(450, protein: 20, daysAgo: 0, into: &profile)
        let summary = NutritionCoachEngine.summary(of: profile, now: now, calendar: calendar)
        XCTAssertEqual(summary.loggedDays, 3)
        XCTAssertEqual(summary.averageCalories, 2000)
        XCTAssertEqual(summary.averageProteinG, 150)
    }

    func test_summary_incompleteDay_leavesTheAverages() {
        var profile = loggedProfile
        log(600, protein: 30, daysAgo: 3, into: &profile)
        profile.incompleteDays = [DayKey.compact(noon(daysAgo: 3), calendar: calendar)]
        let summary = NutritionCoachEngine.summary(of: profile, now: now, calendar: calendar)
        XCTAssertEqual(summary.loggedDays, 3)
        XCTAssertEqual(summary.averageCalories, 2000)
        XCTAssertEqual(summary.uncountedDays, 1)
        XCTAssertTrue(NutritionCoachEngine.brief(summary, unit: .metric).contains("(paused or marked incomplete by the user): 1."))
    }

    func test_summary_weighInsAfterPause_leaveTheTrend() {
        var profile = loggedProfile
        profile.routinePause = RoutinePause(
            reason: .travel,
            start: noon(daysAgo: 4),
            resumeAt: calendar.startOfDay(for: noon(daysAgo: 3)),
            dayKeys: [DayKey.compact(noon(daysAgo: 4), calendar: calendar)],
            updatedAt: noon(daysAgo: 4)
        )
        let summary = NutritionCoachEngine.summary(of: profile, now: now, calendar: calendar)
        // The weigh-in two days ago sits in the pause's settle window.
        XCTAssertNil(summary.weightChangeKgPerWeek)
    }

    func test_summary_countsDaysThatReachedProtein() {
        let summary = NutritionCoachEngine.summary(of: loggedProfile, now: now, calendar: calendar)
        XCTAssertEqual(summary.proteinDaysHit, 2)
    }

    func test_summary_weightTrend_isTheCheckInsTrendChange() {
        let profile = loggedProfile
        let summary = NutritionCoachEngine.summary(of: profile, now: now, calendar: calendar)
        XCTAssertEqual(
            summary.weightChangeKgPerWeek,
            WeightTrendEngine.weeklyChange(LifestyleDataLogic.dedupedWeightHistory(profile), now: now, calendar: calendar)
        )
        XCTAssertEqual(summary.weightChangeKgPerWeek ?? 0, -1.2497, accuracy: 0.001)
    }

    func test_brief_statesTargetsAdherenceAndTrend() {
        let summary = NutritionCoachEngine.summary(of: loggedProfile, now: now, calendar: calendar)
        let brief = NutritionCoachEngine.brief(summary, unit: .metric)
        XCTAssertTrue(brief.contains("Daily targets: 2000 kcal, protein 150 g"))
        XCTAssertTrue(brief.contains("Fully logged days: 3 of 7."))
        XCTAssertTrue(brief.contains("Protein target (150 g) reached on 2 of 3 logged days."))
        XCTAssertTrue(brief.contains("Weight trend: -1.2 kg a week (smoothed, this week against last)"), brief)
        XCTAssertFalse(brief.contains("Meal"), "Meal names never leave the device")
    }

    func test_brief_emptyProfile_saysWhatIsMissing() {
        let summary = NutritionCoachEngine.summary(of: .fresh, now: now, calendar: calendar)
        let brief = NutritionCoachEngine.brief(summary, unit: .metric)
        XCTAssertNil(summary.averageCalories)
        XCTAssertTrue(brief.contains("Daily targets: not set."))
        XCTAssertTrue(brief.contains("no fully logged days"))
        XCTAssertTrue(brief.contains("not enough weigh-ins"))
    }

    func test_brief_withAdaptiveEstimate_usesItsSmoothedTrend() {
        var summary = NutritionCoachEngine.summary(of: loggedProfile, now: now, calendar: calendar)
        summary.expenditure = AdaptiveTDEEEngine.Estimate(
            kcal: 2450, source: .adaptive, intakeDays: 24, weightChangeKgPerWeek: -0.3
        )
        let brief = NutritionCoachEngine.brief(summary, unit: .metric)
        XCTAssertTrue(brief.contains("Estimated maintenance: 2450 kcal"), brief)
        XCTAssertFalse(brief.contains("follow it"), "Adaptive targets are off, so nothing follows the estimate")
        XCTAssertTrue(brief.contains("Weight trend: -0.3 kg a week"), brief)
        XCTAssertFalse(brief.contains("this week against last"), "A second weekly rate would contradict the estimate's trend")
    }

    func test_brief_withFormulaEstimate_usesTheCheckInTrendAndSaysItsAFormula() {
        var summary = NutritionCoachEngine.summary(of: loggedProfile, now: now, calendar: calendar)
        summary.expenditure = AdaptiveTDEEEngine.Estimate(
            kcal: 2300, source: .formula, intakeDays: 0, weightChangeKgPerWeek: nil
        )
        let brief = NutritionCoachEngine.brief(summary, unit: .metric)
        XCTAssertTrue(brief.contains("formula"), brief)
        XCTAssertTrue(brief.contains("Weight trend: -1.2 kg a week (smoothed, this week against last)"), brief)
    }

    func test_brief_tinyWeeklyRate_readsAsStable() {
        var summary = NutritionCoachEngine.summary(of: loggedProfile, now: now, calendar: calendar)
        summary.expenditure = AdaptiveTDEEEngine.Estimate(kcal: 2450, source: .adaptive, intakeDays: 24, weightChangeKgPerWeek: -0.02)
        summary.targetsFollowEstimate = true
        let brief = NutritionCoachEngine.brief(summary, unit: .metric)
        XCTAssertTrue(brief.contains("Weight trend: stable"), brief)
        XCTAssertTrue(brief.contains("The targets above follow it."), brief)
    }

    func test_brief_statesThePlannedPhase() {
        var summary = NutritionCoachEngine.summary(of: loggedProfile, now: now, calendar: calendar)
        summary.phase = DietPhase(direction: .lose, weeklyBasisPoints: 50, updatedAt: now)
        let brief = NutritionCoachEngine.brief(summary, unit: .metric)
        XCTAssertTrue(brief.contains("Plan: lose weight at 0.5% of body weight a week."), brief)
    }

    func test_formattedWeightChange_convertsForImperial() {
        XCTAssertEqual(NutritionCoachEngine.formattedWeightChange(-1, unit: .imperial), "-2.2 lb")
        XCTAssertEqual(NutritionCoachEngine.formattedWeightChange(0.5, unit: .metric), "+0.5 kg")
    }
}
