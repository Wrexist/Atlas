import XCTest
@testable import Peptide

final class WeeklyCheckInEngineTests: XCTestCase {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// Sunday Jan 11 2026, noon UTC. Week 0 is Mon Jan 5 – Sun Jan 11.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 11, hour: 12))!
    }

    private func day(_ offset: Int, hour: Int = 8) -> Date {
        let start = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .hour, value: offset * 24 + hour, to: start)!
    }

    private func weigh(_ offset: Int, _ kg: Double) -> WeightEntry {
        WeightEntry(date: day(offset), kg: kg)
    }

    private func eat(_ offset: Int, kcal: Int, protein: Int) -> DailyConsumption {
        DailyConsumption(
            date: calendar.startOfDay(for: day(offset)),
            caloriesKcal: kcal,
            proteinG: protein,
            carbsG: 0,
            fatG: 0,
            waterOz: 0
        )
    }

    private let targets = NutritionTargets(calories: 2000, proteinG: 150, carbsG: 200, fatG: 70, fiberG: 30)

    private func build(
        weights: [WeightEntry] = [],
        consumption: [DailyConsumption] = [],
        targets: NutritionTargets? = nil,
        goalRaw: String? = nil,
        targetsFollowEstimate: Bool = false,
        workoutDates: [Date] = [],
        planned: Int? = nil,
        sleep: [(date: Date, value: Double)] = []
    ) -> WeeklyCheckIn? {
        WeeklyCheckInEngine.build(
            weights: weights,
            consumption: consumption,
            targets: targets,
            goalRaw: goalRaw,
            targetsFollowEstimate: targetsFollowEstimate,
            workoutDates: workoutDates,
            plannedWorkoutsPerWeek: planned,
            sleepHours: sleep,
            now: now,
            calendar: calendar
        )
    }

    /// Three weeks of flat weigh-ins, three per week.
    private var flatThreeWeeks: [WeightEntry] {
        [-20, -18, -16, -13, -11, -9, -6, -4, -2].map { weigh($0, 80.0) }
    }

    /// Steady change at `kgPerWeek` over four weeks, three weigh-ins a week.
    private func steady(kgPerWeek: Double) -> [WeightEntry] {
        [-27, -25, -23, -20, -18, -16, -13, -11, -9, -6, -4, -2].map { weigh($0, 80 + kgPerWeek * Double($0 + 1) / 7) }
    }

    /// A week of logging that sits on the calorie and protein targets.
    private var onTargetWeek: [DailyConsumption] {
        (-6...0).map { eat($0, kcal: 2000, protein: 160) }
    }

    // MARK: - Gate

    func test_build_nothingLogged_returnsNil() {
        XCTAssertNil(build())
    }

    func test_build_onlyOldData_returnsNil() {
        XCTAssertNil(build(weights: [weigh(-40, 80)], consumption: [eat(-40, kcal: 2000, protein: 100)]))
    }

    // MARK: - Weight

    func test_weight_bothWeeks_changeIsDifferenceOfWeeklyTrendAverages() throws {
        let weight = try XCTUnwrap(build(weights: [
            weigh(-13, 80.0), weigh(-10, 80.2), weigh(-8, 80.4),
            weigh(-5, 79.6), weigh(-1, 79.8),
        ])?.weight)
        XCTAssertEqual(weight.currentKg, 79.7, accuracy: 0.001)
        // Trend 80.0, 80.116, 80.240 then 79.870, 79.822, carried over
        // each day of the week: 79.909 against 80.102. The raw averages'
        // −0.5 is a jump the trend only partly follows.
        XCTAssertEqual(try XCTUnwrap(weight.changeKgPerWeek), -0.1924, accuracy: 0.001)
        XCTAssertEqual(weight.weighInsThisWeek, 2)
        XCTAssertEqual(weight.trend.count, 5)
    }

    func test_weight_onlyThisWeek_hasNoChange() throws {
        let weight = try XCTUnwrap(build(weights: [weigh(-3, 81), weigh(-1, 80)])?.weight)
        XCTAssertNil(weight.changeKgPerWeek)
        XCTAssertEqual(weight.currentKg, 80.5, accuracy: 0.001)
    }

    func test_weight_noWeighInThisWeek_showsLatestReading() throws {
        let weight = try XCTUnwrap(build(weights: [weigh(-12, 82), weigh(-9, 81)])?.weight)
        XCTAssertEqual(weight.currentKg, 81)
        XCTAssertEqual(weight.weighInsThisWeek, 0)
        XCTAssertNil(weight.changeKgPerWeek)
    }

    func test_weight_onlyOlderThanTwoWeeks_isNil() throws {
        let checkIn = try XCTUnwrap(build(weights: [weigh(-20, 80)], workoutDates: [day(-1)]))
        XCTAssertNil(checkIn.weight)
    }

    func test_weight_steadyLoss_changeMatchesTheRate() throws {
        let weight = try XCTUnwrap(build(weights: steady(kgPerWeek: -0.5))?.weight)
        XCTAssertEqual(try XCTUnwrap(weight.changeKgPerWeek), -0.5, accuracy: 0.01)
    }

    func test_weight_changeIsTheSharedTrendChange() throws {
        let weights = [weigh(-20, 85), weigh(-12, 80), weigh(-5, 79.4), weigh(-2, 79)]
        let weight = try XCTUnwrap(build(weights: weights)?.weight)
        XCTAssertEqual(weight.changeKgPerWeek, WeightTrendEngine.weeklyChange(weights, now: now, calendar: calendar))
    }

    func test_suggestion_oneWaterSpikeOnCut_isNotGaining() {
        let checkIn = build(
            weights: flatThreeWeeks + [weigh(-1, 81.5)], consumption: onTargetWeek, targets: targets, goalRaw: "loseFat"
        )
        XCTAssertNotEqual(checkIn?.suggestion, .gainingOnCut(kcal: 150))
        XCTAssertLessThan(abs(checkIn?.weight?.changeKgPerWeek ?? 1), WeeklyCheckInEngine.stallThresholdKg)
    }

    func test_trend_seedsFromEarlierWeeksButPlotsOnlyTheFortnight() throws {
        let weight = try XCTUnwrap(build(weights: [weigh(-25, 90), weigh(-5, 80)])?.weight)
        XCTAssertEqual(weight.trend.count, 1)
        XCTAssertGreaterThan(weight.trend[0].kg, 80)
    }

    // MARK: - Nutrition

    func test_nutrition_adherence_countsDaysWithinTenPercent() throws {
        let nutrition = try XCTUnwrap(build(
            consumption: [
                eat(-4, kcal: 2000, protein: 150),
                eat(-3, kcal: 2150, protein: 140),
                eat(-2, kcal: 2300, protein: 100),
                eat(-1, kcal: 1700, protein: 160),
            ],
            targets: targets
        )?.nutrition)
        XCTAssertEqual(nutrition.loggedDays, 4)
        XCTAssertEqual(nutrition.averageKcal, 2038)
        XCTAssertEqual(try XCTUnwrap(nutrition.kcalAdherence), 0.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(nutrition.proteinAdherence), 0.75, accuracy: 0.001)
    }

    func test_nutrition_unloggedDays_areLeftOut() throws {
        let nutrition = try XCTUnwrap(build(
            consumption: [eat(-2, kcal: 0, protein: 0), eat(-1, kcal: 1800, protein: 120)],
            targets: targets
        )?.nutrition)
        XCTAssertEqual(nutrition.loggedDays, 1)
        XCTAssertEqual(nutrition.averageKcal, 1800)
    }

    func test_nutrition_uncountedDays_areLeftOutAndCounted() throws {
        let uncounted: Set<String> = [DayKey.compact(day(-3), calendar: calendar), DayKey.compact(day(-2), calendar: calendar)]
        let checkIn = WeeklyCheckInEngine.build(
            weights: [],
            consumption: [eat(-3, kcal: 600, protein: 30), eat(-2, kcal: 700, protein: 40), eat(-1, kcal: 2000, protein: 160)],
            targets: targets,
            goalRaw: nil,
            workoutDates: [],
            plannedWorkoutsPerWeek: nil,
            sleepHours: [],
            uncountedIntakeDays: uncounted,
            now: now,
            calendar: calendar
        )
        let nutrition = try XCTUnwrap(checkIn?.nutrition)
        XCTAssertEqual(nutrition.loggedDays, 1)
        XCTAssertEqual(nutrition.averageKcal, 2000)
        XCTAssertEqual(nutrition.uncountedDays, 2)
        XCTAssertEqual(nutrition.countedDays, 4)
    }

    func test_weight_weighInsWhileSettling_areLeftOut() throws {
        let settling = Set([-2, -1].map { DayKey.compact(day($0), calendar: calendar) })
        let checkIn = WeeklyCheckInEngine.build(
            weights: flatThreeWeeks + [weigh(-1, 83.0)],
            consumption: [],
            targets: nil,
            goalRaw: nil,
            workoutDates: [],
            plannedWorkoutsPerWeek: nil,
            sleepHours: [],
            uncountedWeighInDays: settling,
            now: now,
            calendar: calendar
        )
        let filtered = try XCTUnwrap(checkIn?.weight)
        let plain = try XCTUnwrap(build(weights: flatThreeWeeks.filter { $0.date < day(-2) })?.weight)
        XCTAssertEqual(filtered, plain)
    }

    func test_nutrition_partialToday_isLeftOut() throws {
        let nutrition = try XCTUnwrap(build(
            consumption: [eat(-2, kcal: 2000, protein: 150), eat(-1, kcal: 2000, protein: 150), eat(0, kcal: 400, protein: 20)],
            targets: targets
        )?.nutrition)
        XCTAssertEqual(nutrition.loggedDays, 2)
        XCTAssertEqual(nutrition.averageKcal, 2000)
        XCTAssertEqual(try XCTUnwrap(nutrition.kcalAdherence), 1.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(nutrition.proteinAdherence), 1.0, accuracy: 0.001)
    }

    func test_nutrition_everyDayLogged_countsSixOfSixDays() throws {
        let nutrition = try XCTUnwrap(build(consumption: onTargetWeek)?.nutrition)
        XCTAssertEqual(nutrition.loggedDays, 6)
        XCTAssertEqual(nutrition.countedDays, 6)
    }

    func test_nutrition_noTargets_hasNoAdherence() throws {
        let nutrition = try XCTUnwrap(build(consumption: [eat(-1, kcal: 1800, protein: 120)])?.nutrition)
        XCTAssertNil(nutrition.kcalAdherence)
        XCTAssertNil(nutrition.proteinAdherence)
    }

    func test_nutrition_previousWeekAverage_isReported() throws {
        let nutrition = try XCTUnwrap(build(
            consumption: [eat(-9, kcal: 2400, protein: 100), eat(-8, kcal: 2200, protein: 100), eat(-1, kcal: 2000, protein: 100)]
        )?.nutrition)
        XCTAssertEqual(nutrition.previousAverageKcal, 2300)
    }

    // MARK: - Training

    func test_training_twoSessionsOneDay_countOnce() throws {
        let training = try XCTUnwrap(build(workoutDates: [day(-1, hour: 7), day(-1, hour: 18), day(-3)])?.training)
        XCTAssertEqual(training.days, 2)
    }

    func test_training_plannedDays_isTheGoal() throws {
        let training = try XCTUnwrap(build(workoutDates: [day(-1)], planned: 4)?.training)
        XCTAssertEqual(training.goal, 4)
        XCTAssertEqual(training.goalSource, .planned)
    }

    func test_training_noPlan_goalIsThreeWeekAverage() throws {
        let previous = [-8, -10, -12, -15, -17, -22, -24, -26, -27].map { day($0) }
        let training = try XCTUnwrap(build(workoutDates: previous + [day(-1)])?.training)
        XCTAssertEqual(training.previousDays, 3)
        XCTAssertEqual(training.goal, 3)
        XCTAssertEqual(training.goalSource, .usual)
    }

    // MARK: - Sleep

    func test_sleep_averagesEachWeek() throws {
        let sleep = try XCTUnwrap(build(sleep: [
            (day(-9), 8.0), (day(-8), 7.0), (day(-2), 6.0), (day(-1), 7.0), (day(0), 0),
        ])?.sleep)
        XCTAssertEqual(sleep.averageHours, 6.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(sleep.previousAverageHours), 7.5, accuracy: 0.001)
    }

    // MARK: - Suggestion

    func test_suggestion_cutStalledTwoWeeks_eatsLess() {
        let checkIn = build(weights: flatThreeWeeks, consumption: onTargetWeek, targets: targets, goalRaw: "loseFat")
        XCTAssertEqual(checkIn?.suggestion, .weightStalledEatLess(kcal: 150))
    }

    func test_suggestion_stalledButOffTarget_hitsTargetFirst() {
        let checkIn = build(
            weights: flatThreeWeeks,
            consumption: (-6...0).map { eat($0, kcal: 2600, protein: 160) },
            targets: targets,
            goalRaw: "loseFat"
        )
        XCTAssertEqual(checkIn?.suggestion, .hitCalorieTarget)
    }

    func test_suggestion_bulkStalled_eatsMore() {
        let checkIn = build(weights: flatThreeWeeks, consumption: onTargetWeek, targets: targets, goalRaw: "buildMuscle")
        XCTAssertEqual(checkIn?.suggestion, .weightStalledEatMore(kcal: 150))
    }

    func test_suggestion_oneFlatWeek_isNotAStall() {
        let weights = [weigh(-20, 82), weigh(-18, 82)] + flatThreeWeeks.suffix(6)
        let checkIn = build(weights: weights, consumption: onTargetWeek, targets: targets, goalRaw: "loseFat")
        XCTAssertNotEqual(checkIn?.suggestion, .weightStalledEatLess(kcal: 150))
    }

    func test_suggestion_cutLosingOverOnePercent_eatsMore() {
        let checkIn = build(weights: steady(kgPerWeek: -1.0), consumption: onTargetWeek, targets: targets, goalRaw: "loseFat")
        XCTAssertEqual(checkIn?.suggestion, .losingFast(kcal: 150))
    }

    func test_suggestion_cutGainingWeight_eatsLess() {
        let weights = [weigh(-12, 80), weigh(-10, 80), weigh(-8, 80), weigh(-5, 80.5), weigh(-3, 80.5), weigh(-1, 80.5)]
        let checkIn = build(weights: weights, consumption: onTargetWeek, targets: targets, goalRaw: "loseFat")
        XCTAssertEqual(checkIn?.suggestion, .gainingOnCut(kcal: 150))
    }

    func test_suggestion_bulkLosingWeight_eatsMore() {
        let weights = [weigh(-12, 80), weigh(-10, 80), weigh(-8, 80), weigh(-5, 79.5), weigh(-3, 79.5), weigh(-1, 79.5)]
        let checkIn = build(weights: weights, consumption: onTargetWeek, targets: targets, goalRaw: "buildMuscle")
        XCTAssertEqual(checkIn?.suggestion, .losingOnBulk(kcal: 150))
    }

    func test_suggestion_lowProtein_prioritizesProtein() {
        let checkIn = build(consumption: (-6...0).map { eat($0, kcal: 2000, protein: 90) }, targets: targets)
        XCTAssertEqual(checkIn?.suggestion, .prioritizeProtein)
    }

    func test_suggestion_belowPlannedWorkouts_plansWorkouts() {
        let checkIn = build(consumption: onTargetWeek, targets: targets, workoutDates: [day(-2)], planned: 4)
        XCTAssertEqual(checkIn?.suggestion, .planWorkouts(goal: 4))
    }

    func test_suggestion_shortSleep_prioritizesSleep() {
        let checkIn = build(sleep: [(day(-2), 6.0), (day(-1), 6.5)])
        XCTAssertEqual(checkIn?.suggestion, .prioritizeSleep)
    }

    func test_suggestion_cutWithFewWeighIns_asksForMore() {
        let checkIn = build(weights: [weigh(-1, 80)], consumption: onTargetWeek, targets: targets, goalRaw: "loseFat")
        XCTAssertEqual(checkIn?.suggestion, .weighInMore)
    }

    func test_suggestion_singleWeighInEachWeek_onCut_asksToWeighInMore() {
        let checkIn = build(weights: [weigh(-13, 80.0), weigh(-1, 80.4)], consumption: onTargetWeek, targets: targets, goalRaw: "loseFat")
        XCTAssertEqual(checkIn?.suggestion, .weighInMore)
    }

    func test_suggestion_threeWeighIns_gaining_onCut_cutsCalories() {
        let weights = [weigh(-13, 80.0), weigh(-5, 80.4), weigh(-3, 80.4), weigh(-1, 80.4)]
        let checkIn = build(weights: weights, consumption: onTargetWeek, targets: targets, goalRaw: "loseFat")
        XCTAssertEqual(checkIn?.suggestion, .gainingOnCut(kcal: 150))
    }

    func test_suggestion_oneWeighInPerEarlierWeek_isNotAStall() {
        let weights = [weigh(-20, 80.0), weigh(-13, 80.0), weigh(-5, 80.0), weigh(-3, 80.0), weigh(-1, 80.0)]
        let checkIn = build(weights: weights, consumption: onTargetWeek, targets: targets, goalRaw: "loseFat")
        XCTAssertNotEqual(checkIn?.suggestion, .weightStalledEatLess(kcal: 150))
    }

    func test_suggestion_stalledWhileTargetsFollowEstimate_saysTargetAdjustsItself() {
        let checkIn = build(
            weights: flatThreeWeeks, consumption: onTargetWeek, targets: targets, goalRaw: "loseFat",
            targetsFollowEstimate: true
        )
        XCTAssertEqual(checkIn?.suggestion, .targetAdjustsItself)
    }

    func test_suggestion_gainingOnCutWhileTargetsFollowEstimate_saysTargetAdjustsItself() {
        let weights = [weigh(-12, 80), weigh(-10, 80), weigh(-8, 80), weigh(-5, 80.5), weigh(-3, 80.5), weigh(-1, 80.5)]
        let checkIn = build(
            weights: weights, consumption: onTargetWeek, targets: targets, goalRaw: "loseFat",
            targetsFollowEstimate: true
        )
        XCTAssertEqual(checkIn?.suggestion, .targetAdjustsItself)
    }

    func test_suggestion_losingFastWhileTargetsFollowEstimate_stillWarns() {
        let checkIn = build(
            weights: steady(kgPerWeek: -1.0), consumption: onTargetWeek, targets: targets, goalRaw: "loseFat",
            targetsFollowEstimate: true
        )
        XCTAssertEqual(checkIn?.suggestion, .losingFast(kcal: 150))
    }

    func test_suggestion_offTargetWhileTargetsFollowEstimate_stillHitsTargetFirst() {
        let checkIn = build(
            weights: flatThreeWeeks,
            consumption: (-6...0).map { eat($0, kcal: 2600, protein: 160) },
            targets: targets,
            goalRaw: "loseFat",
            targetsFollowEstimate: true
        )
        XCTAssertEqual(checkIn?.suggestion, .hitCalorieTarget)
    }

    func test_suggestion_everythingOnTrack_keepsGoing() {
        let weights = [weigh(-12, 80.3), weigh(-10, 80.2), weigh(-8, 80.1), weigh(-5, 79.9), weigh(-3, 79.8), weigh(-1, 79.7)]
        let checkIn = build(
            weights: weights,
            consumption: onTargetWeek,
            targets: targets,
            goalRaw: "loseFat",
            workoutDates: [day(-5), day(-3), day(-1)],
            planned: 3,
            sleep: [(day(-2), 7.5)]
        )
        XCTAssertEqual(checkIn?.suggestion, .keepGoing)
    }

    // MARK: - Schedule

    func test_isCheckInDay_sundayAndMonday_only() {
        XCTAssertTrue(WeeklyCheckInEngine.isCheckInDay(now, calendar: calendar))
        XCTAssertTrue(WeeklyCheckInEngine.isCheckInDay(day(1), calendar: calendar))
        XCTAssertFalse(WeeklyCheckInEngine.isCheckInDay(day(3), calendar: calendar))
    }
}
