import XCTest
@testable import Peptide

final class DayScoreEngineTests: XCTestCase {

    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    /// Every part applies and every part is in full.
    private var fullDay: DayScoreEngine.Input {
        var input = DayScoreEngine.Input()
        input.workoutDone = true
        input.proteinEatenG = 150
        input.proteinTargetG = 150
        input.caloriesEaten = 2_400
        input.calorieTarget = 2_400
        input.mealsLogged = 3
        input.bedtimeMinutesLate = 0
        input.habitsDue = 2
        input.habitsDone = 2
        return input
    }

    private func score(_ input: DayScoreEngine.Input) -> Int? {
        DayScoreEngine.result(input)?.score
    }

    // MARK: - Weights

    func test_weights_partsBesideTheCheckIn_sumToOneHundred() {
        let parts = DayScoreEngine.Part.allCases.filter { $0 != .checkIn }
        XCTAssertEqual(parts.reduce(0) { $0 + $1.weight }, 100)
    }

    func test_result_everyPartInFull_isOneHundred() {
        XCTAssertEqual(score(fullDay), 100)
    }

    func test_result_noWorkoutOrSteps_losesMovesThirty() {
        var input = fullDay
        input.workoutDone = false
        input.workoutPlanned = true

        XCTAssertEqual(score(input), 70)
    }

    func test_result_proteinHalfway_losesHalfOfTwentyFive() {
        var input = fullDay
        input.proteinEatenG = 75

        XCTAssertEqual(score(input), 88)
    }

    // MARK: - Renormalisation

    func test_result_noTargetsNoBedtime_sharesWeightOverWhatApplies() {
        var input = DayScoreEngine.Input()
        input.workoutDone = true
        input.mealsLogged = 1

        // Move 30 in full, logging 10 at half: 35 of 40.
        XCTAssertEqual(score(input), 88)
        XCTAssertEqual(DayScoreEngine.result(input)?.credits.map(\.part), [.move, .logging])
    }

    func test_result_missingSleepStart_dropsBedtimeWeight() {
        var input = fullDay
        input.bedtimeMinutesLate = nil
        input.proteinEatenG = 0

        // Protein's 25 of the remaining 85 is lost.
        XCTAssertEqual(score(input), 71)
        XCTAssertNil(DayScoreEngine.result(input)?.credit(.bedtime))
    }

    // MARK: - Cap

    func test_result_proteinFarOverTarget_capsCreditAtOne() {
        var input = fullDay
        input.proteinEatenG = 400
        input.habitsDone = 5

        XCTAssertEqual(score(input), 100)
        XCTAssertEqual(DayScoreEngine.result(input)?.credit(.protein), 1)
        XCTAssertEqual(DayScoreEngine.result(input)?.credit(.habits), 1)
    }

    func test_result_anythingDone_neverBelowOne() {
        var input = DayScoreEngine.Input()
        input.workoutPlanned = true
        input.proteinTargetG = 150
        input.calorieTarget = 2_400
        input.steps = 40

        XCTAssertEqual(score(input), 1)
    }

    // MARK: - Move

    func test_move_restPlannedAtClose_isFullCredit() {
        var input = DayScoreEngine.Input()
        input.plannedRest = true

        XCTAssertEqual(DayScoreEngine.credit(.move, input), 1)
    }

    func test_move_unplannedDayWithoutSteps_doesNotApply() {
        XCTAssertNil(DayScoreEngine.credit(.move, DayScoreEngine.Input()))
    }

    func test_move_stepGoalReached_isFullCredit() {
        var input = DayScoreEngine.Input()
        input.steps = 9_000
        input.stepGoal = 8_000

        XCTAssertEqual(DayScoreEngine.credit(.move, input), 1)
    }

    func test_move_halfTheSteps_isHalfCredit() {
        var input = DayScoreEngine.Input()
        input.steps = 4_000
        input.stepGoal = 8_000

        XCTAssertEqual(DayScoreEngine.credit(.move, input) ?? 0, 0.5, accuracy: 0.001)
    }

    // MARK: - Bedtime

    func test_bedtime_withinGrace_isFullCredit() {
        XCTAssertEqual(DayScoreEngine.bedtimeCredit(minutesLate: -20), 1)
        XCTAssertEqual(DayScoreEngine.bedtimeCredit(minutesLate: 15), 1)
    }

    func test_bedtime_late_fallsLinearlyToZeroAtNinety() {
        XCTAssertEqual(DayScoreEngine.bedtimeCredit(minutesLate: 60), 0.4, accuracy: 0.001)
        XCTAssertEqual(DayScoreEngine.bedtimeCredit(minutesLate: 90), 0)
        XCTAssertEqual(DayScoreEngine.bedtimeCredit(minutesLate: 180), 0)
    }

    func test_bedtimeMinutesLate_sleepStartFortyMinutesAfterPlan_isForty() {
        let closedOn = stockholm.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        let planned = WinsEngine.plannedBedtimeDate(closedOn: closedOn, minute: 22 * 60 + 30, calendar: stockholm)
        let sleepStart = stockholm.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 23, minute: 10))

        XCTAssertEqual(DayScoreEngine.bedtimeMinutesLate(planned: planned, sleepStart: sleepStart), 40)
    }

    func test_bedtimeMinutesLate_sleepStartOfAnotherNight_isNil() {
        let closedOn = stockholm.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        let planned = WinsEngine.plannedBedtimeDate(closedOn: closedOn, minute: 23 * 60, calendar: stockholm)
        let sleepStart = stockholm.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 2))

        XCTAssertNil(DayScoreEngine.bedtimeMinutesLate(planned: planned, sleepStart: sleepStart))
    }

    // MARK: - Calories

    func test_calories_withinTenPercent_isFullCredit() {
        XCTAssertEqual(DayScoreEngine.calorieCredit(eaten: 2_600, target: 2_400), 1)
    }

    func test_calories_twentyPercentOver_isHalfCredit() {
        XCTAssertEqual(DayScoreEngine.calorieCredit(eaten: 2_880, target: 2_400) ?? 0, 0.5, accuracy: 0.001)
    }

    func test_calories_noMealLogged_doesNotApply() {
        var input = DayScoreEngine.Input()
        input.calorieTarget = 2_400

        XCTAssertNil(DayScoreEngine.credit(.calories, input))
    }

    // MARK: - Logging

    func test_logging_everythingLoggedWithNoMeals_isNoCredit() {
        var input = DayScoreEngine.Input()
        input.loggedEverything = true

        XCTAssertEqual(DayScoreEngine.credit(.logging, input), 0)
        XCTAssertNil(DayScoreEngine.result(input))
    }

    func test_result_restDayWithNothingLogged_cannotBeATopDay() {
        var input = DayScoreEngine.Input()
        input.plannedRest = true
        input.loggedEverything = true

        let result = DayScoreEngine.result(input)

        XCTAssertEqual(result?.score, 75)
        XCTAssertNotEqual(result?.band, .top)
    }

    func test_logging_moreMealsThanNeeded_capsAtOne() {
        var input = DayScoreEngine.Input()
        input.mealsLogged = 5

        XCTAssertEqual(DayScoreEngine.credit(.logging, input), 1)
    }

    func test_result_logMarkedIncomplete_leavesProteinAndCaloriesOut() {
        var input = fullDay
        input.proteinEatenG = 20
        input.caloriesEaten = 600
        input.loggedEverything = false

        let result = DayScoreEngine.result(input)

        XCTAssertNil(result?.credit(.protein))
        XCTAssertNil(result?.credit(.calories))
        XCTAssertEqual(result?.score, 100)
    }

    func test_result_logCompleteUnanswered_keepsProteinAndCalories() {
        var input = fullDay
        input.loggedEverything = nil

        XCTAssertEqual(DayScoreEngine.result(input)?.credit(.protein), 1)
        XCTAssertEqual(DayScoreEngine.result(input)?.credit(.calories), 1)
    }

    // MARK: - No number

    func test_result_pausedDay_hasNoScore() {
        var input = fullDay
        input.isPaused = true

        XCTAssertNil(DayScoreEngine.result(input))
    }

    func test_result_emptyDay_hasNoScore() {
        XCTAssertNil(DayScoreEngine.result(DayScoreEngine.Input()))
    }

    func test_result_nothingDone_hasNoScoreRatherThanZero() {
        var input = DayScoreEngine.Input()
        input.workoutPlanned = true
        input.proteinTargetG = 150

        XCTAssertNil(DayScoreEngine.result(input))
    }

    // MARK: - Check-in

    func test_result_checkInDone_isEarnedInFull() {
        var input = fullDay
        input.checkIn = .done

        XCTAssertEqual(DayScoreEngine.result(input)?.credit(.checkIn), 1)
    }

    func test_result_checkInNotYet_marksTheDayDownByItsShare() {
        var input = fullDay
        input.checkIn = .notYet

        // 100 of 105.
        XCTAssertEqual(score(input), 95)
        XCTAssertEqual(DayScoreEngine.result(input)?.credit(.checkIn), 0)
    }

    func test_result_minimumWithoutCheckIn_leavesThePartOut() {
        XCTAssertNil(DayScoreEngine.result(fullDay)?.credit(.checkIn))
    }

    func test_result_perfectDayWithCheckInInTheMinimum_isOneHundred() {
        var input = fullDay
        input.checkIn = .done

        XCTAssertEqual(score(input), 100)
    }

    func test_result_perfectDayWithoutCheckInInTheMinimum_isOneHundred() {
        XCTAssertEqual(score(fullDay), 100)
    }

    func test_result_checkInNotYetAlone_hasNoScore() {
        var input = DayScoreEngine.Input()
        input.checkIn = .notYet

        XCTAssertNil(DayScoreEngine.result(input))
    }

    #if DEBUG
    /// `test_captureDayResult` closes today on the screenshot seed, so
    /// the seed's today has to score.
    func test_result_screenshotSeedsToday_hasAScore() {
        let now = Date()
        let calendar = Calendar.current
        let profile = ScreenshotSeedData.build(referenceDate: now).profile
        let consumption = LifestyleDataLogic.consumption(in: profile, for: now)
        var input = DayScoreEngine.Input()
        input.workoutDone = profile.workoutHistory.contains { calendar.isDate($0.date, inSameDayAs: now) }
        input.proteinEatenG = consumption.proteinG
        input.proteinTargetG = profile.nutritionTargets?.proteinG
        input.caloriesEaten = consumption.caloriesKcal
        input.calorieTarget = profile.nutritionTargets?.calories
        input.mealsLogged = profile.mealHistory.filter { calendar.isDate($0.date, inSameDayAs: now) }.count

        XCTAssertTrue(input.workoutDone)
        XCTAssertGreaterThan(input.mealsLogged, 0)
        XCTAssertNotNil(DayScoreEngine.result(input))
    }
    #endif

    // MARK: - Bands

    func test_band_thresholds() {
        XCTAssertEqual(DayScoreEngine.Band.forScore(100), .top)
        XCTAssertEqual(DayScoreEngine.Band.forScore(85), .top)
        XCTAssertEqual(DayScoreEngine.Band.forScore(84), .strong)
        XCTAssertEqual(DayScoreEngine.Band.forScore(70), .strong)
        XCTAssertEqual(DayScoreEngine.Band.forScore(69), .good)
        XCTAssertEqual(DayScoreEngine.Band.forScore(50), .good)
        XCTAssertEqual(DayScoreEngine.Band.forScore(49), .counts)
        XCTAssertEqual(DayScoreEngine.Band.forScore(1), .counts)
    }

    func test_result_bandFollowsScore() {
        var input = fullDay
        input.workoutDone = false
        input.workoutPlanned = true

        XCTAssertEqual(DayScoreEngine.result(input)?.band, .strong)
    }

    // MARK: - Comparison

    func test_comparison_firstWeek_isDayNumber() {
        XCTAssertEqual(DayScoreEngine.comparison(score: 90, earlier: [50, 60], lastWeek: [50, 60]), .day(3))
    }

    func test_comparison_aboveEveryEarlierDayAfterAWeek_isPersonalBest() {
        let earlier = [60, 70, 65, 80, 55, 62, 71]

        XCTAssertEqual(DayScoreEngine.comparison(score: 81, earlier: earlier, lastWeek: earlier), .personalBest)
    }

    func test_comparison_bestOfTheWeekButNotEver_isBestThisWeek() {
        let lastWeek = [60, 70, 65, 72, 55, 62, 71]

        XCTAssertEqual(DayScoreEngine.comparison(score: 72, earlier: lastWeek + [95], lastWeek: lastWeek), .bestThisWeek)
    }

    func test_comparison_aboveTheWeeksAverage_isTheDifference() {
        let lastWeek = [65, 65, 65, 80, 65, 65, 65]

        // Average 67.
        XCTAssertEqual(DayScoreEngine.comparison(score: 75, earlier: lastWeek, lastWeek: lastWeek), .aboveAverage(8))
    }

    func test_comparison_belowTheWeeksAverage_showsNothing() {
        let lastWeek = [60, 70, 60, 80, 60, 70, 60]

        XCTAssertNil(DayScoreEngine.comparison(score: 50, earlier: lastWeek, lastWeek: lastWeek))
    }

    // MARK: - Evening nudge

    private let evening = 19 * 60

    /// A workout, 60 of 150 g protein, two meals and two habits open: 67.
    private var proteinShortDay: DayScoreEngine.Input {
        var input = DayScoreEngine.Input()
        input.workoutDone = true
        input.proteinEatenG = 60
        input.proteinTargetG = 150
        input.mealsLogged = 2
        input.habitsDue = 2
        return input
    }

    func test_nudge_proteinShakeJustReachesSeventy_namesTheShake() {
        XCTAssertEqual(score(proteinShortDay), 67)

        let nudge = DayScoreEngine.nudge(proteinShortDay, minuteOfDay: evening)

        XCTAssertEqual(nudge, DayScoreEngine.Nudge(points: 3, action: .proteinShake))
        XCTAssertEqual(nudge?.line, "+3 to 70: a protein shake")
    }

    func test_nudge_onlyCheckInShort_namesTheCheckIn() {
        var input = DayScoreEngine.Input()
        input.workoutDone = true
        input.mealsLogged = 2
        input.bedtimeMinutesLate = 120
        input.checkIn = .notYet
        // Move 30 and logging 10 of 60.
        XCTAssertEqual(score(input), 67)

        let nudge = DayScoreEngine.nudge(input, minuteOfDay: evening)

        XCTAssertEqual(nudge, DayScoreEngine.Nudge(points: 3, action: .checkIn))
        XCTAssertEqual(nudge?.line, "+3 to 70: do the check-in")
    }

    func test_nudge_beforeSix_isNil() {
        XCTAssertNil(DayScoreEngine.nudge(proteinShortDay, minuteOfDay: 17 * 60 + 59))
        XCTAssertNotNil(DayScoreEngine.nudge(proteinShortDay, minuteOfDay: 18 * 60))
    }

    func test_nudge_onlyStepsShort_namesAWalk() {
        var input = DayScoreEngine.Input()
        input.steps = 5_000
        input.stepGoal = 10_000
        input.proteinEatenG = 150
        input.proteinTargetG = 150
        input.mealsLogged = 2
        input.caloriesEaten = 3_000
        input.calorieTarget = 2_000
        XCTAssertEqual(score(input), 67)

        XCTAssertEqual(DayScoreEngine.nudge(input, minuteOfDay: evening), DayScoreEngine.Nudge(points: 3, action: .walk))
    }

    func test_nudge_oneMealLogged_namesDinner() {
        var input = DayScoreEngine.Input()
        input.steps = 6_500
        input.stepGoal = 10_000
        input.mealsLogged = 1
        XCTAssertEqual(score(input), 61)

        let nudge = DayScoreEngine.nudge(input, minuteOfDay: evening)

        XCTAssertEqual(nudge, DayScoreEngine.Nudge(points: 9, action: .logDinner))
        XCTAssertEqual(nudge?.line, "+9 to 70: log dinner")
    }

    func test_nudge_noSingleActionEnough_isNil() {
        var input = DayScoreEngine.Input()
        input.steps = 4_000
        input.stepGoal = 10_000
        input.proteinEatenG = 100
        input.proteinTargetG = 150
        input.mealsLogged = 2
        XCTAssertEqual(score(input), 59)

        XCTAssertNil(DayScoreEngine.nudge(input, minuteOfDay: evening))
    }

    func test_nudge_atSeventy_isNil() {
        var input = proteinShortDay
        input.habitsDone = 1
        XCTAssertEqual(score(input), 73)

        XCTAssertNil(DayScoreEngine.nudge(input, minuteOfDay: evening))
    }

    func test_nudge_belowFiftyFive_isNil() {
        var input = proteinShortDay
        input.proteinEatenG = 0
        input.mealsLogged = 0
        XCTAssertLessThan(score(input) ?? 0, 55)

        XCTAssertNil(DayScoreEngine.nudge(input, minuteOfDay: evening))
    }

    func test_nudge_pausedDay_isNil() {
        var input = proteinShortDay
        input.isPaused = true

        XCTAssertNil(DayScoreEngine.nudge(input, minuteOfDay: evening))
    }

    // MARK: - Comeback

    private func day(_ day: Int, hour: Int = 21) -> Date {
        stockholm.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func test_comeback_twoDaysWithoutClose_isComeback() {
        XCTAssertTrue(DayScoreEngine.isComeback(today: day(15), lastClosed: day(12, hour: 22), calendar: stockholm))
    }

    func test_comeback_oneDayWithoutClose_isNot() {
        XCTAssertFalse(DayScoreEngine.isComeback(today: day(15), lastClosed: day(13), calendar: stockholm))
    }

    func test_comeback_closedYesterday_isNot() {
        XCTAssertFalse(DayScoreEngine.isComeback(today: day(15, hour: 0), lastClosed: day(14, hour: 23), calendar: stockholm))
    }

    func test_comeback_neverClosedBefore_isNot() {
        XCTAssertFalse(DayScoreEngine.isComeback(today: day(15), lastClosed: nil, calendar: stockholm))
    }

    func test_comeback_acrossDaylightSavingChange_countsCalendarDays() {
        let lastClosed = stockholm.date(from: DateComponents(year: 2026, month: 3, day: 27, hour: 21))!
        let today = stockholm.date(from: DateComponents(year: 2026, month: 3, day: 30, hour: 21))!

        XCTAssertTrue(DayScoreEngine.isComeback(today: today, lastClosed: lastClosed, calendar: stockholm))
    }
}
