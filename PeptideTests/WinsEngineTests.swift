import XCTest
@testable import Peptide

final class WinsEngineTests: XCTestCase {

    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        // December 2026: the 16th is a Wednesday, the 20th a Sunday.
        stockholm.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    // MARK: - Ordering

    func test_wins_everyFactTrue_listsInFixedOrderWithHabitsLast() {
        let habitID = UUID()
        var context = WinsEngine.Context()
        context.habitsDone = [.init(id: habitID, name: "Stretch", systemImage: "figure.cooldown")]
        context.firstMealLogged = true
        context.inBedByPlan = true
        context.stepsTargetHit = true
        context.waterTargetHit = true
        context.caloriesInRange = true
        context.proteinTargetHit = true
        context.personalRecordSet = true
        context.workoutDone = true
        context.weeklyPlanMet = true

        let kinds = WinsEngine.wins(context).map(\.kind)

        XCTAssertEqual(kinds, [
            .workout, .personalRecord, .protein, .calories, .water, .steps, .bedtime, .firstMeal, .weeklyPlan, .habit(habitID),
        ])
    }

    func test_wins_weeklyPlanMet_comesAfterTheDaysOwnWinsBeforeHabits() {
        let habitID = UUID()
        var context = WinsEngine.Context()
        context.habitsDone = [.init(id: habitID, name: "Stretch", systemImage: "figure.cooldown")]
        context.weeklyPlanMet = true
        context.workoutDone = true

        let wins = WinsEngine.wins(context)

        XCTAssertEqual(wins.map(\.kind), [.workout, .weeklyPlan, .habit(habitID)])
        XCTAssertEqual(wins[1].systemImage, "flag.checkered")
    }

    func test_wins_addedWins_comeFirstInTheOrderAdded() {
        var context = WinsEngine.Context()
        context.workoutDone = true
        let first = WinsDay.AddedWin(text: "Called mum")
        let second = WinsDay.AddedWin(text: "Took a walk")

        let wins = WinsEngine.wins(context, added: [first, second])

        XCTAssertEqual(wins.map(\.kind), [.added(first.id), .added(second.id), .workout])
        XCTAssertEqual(wins.first?.title, "Called mum")
    }

    func test_wins_habitDone_usesTheHabitsNameAndSymbol() {
        var context = WinsEngine.Context()
        context.habitsDone = [.init(id: UUID(), name: "Read 20 pages", systemImage: "book.fill")]

        let win = WinsEngine.wins(context).first

        XCTAssertEqual(win?.title, "Read 20 pages")
        XCTAssertEqual(win?.systemImage, "book.fill")
    }

    // MARK: - Behaviour only

    func test_wins_freshDay_hasNoWins() {
        XCTAssertTrue(WinsEngine.wins(WinsEngine.Context()).isEmpty)
    }

    func test_wins_plannedWorkoutNotDone_isNoWin() {
        var context = WinsEngine.Context()
        context.workoutPlanned = true

        XCTAssertTrue(WinsEngine.wins(context).isEmpty)
    }

    func test_caloriesInRange_withinTenPercent_isAWin() {
        XCTAssertTrue(WinsEngine.caloriesInRange(eaten: 2_150, target: 2_000))
        XCTAssertTrue(WinsEngine.caloriesInRange(eaten: 1_800, target: 2_000))
    }

    func test_caloriesInRange_farOffOrNoTarget_isNoWin() {
        XCTAssertFalse(WinsEngine.caloriesInRange(eaten: 2_300, target: 2_000))
        XCTAssertFalse(WinsEngine.caloriesInRange(eaten: 1_500, target: 2_000))
        XCTAssertFalse(WinsEngine.caloriesInRange(eaten: 2_000, target: nil))
        XCTAssertFalse(WinsEngine.caloriesInRange(eaten: 0, target: 0))
    }

    func test_proteinTargetHit_atOrAboveTarget_isAWin() {
        XCTAssertTrue(WinsEngine.proteinTargetHit(eatenG: 150, targetG: 150))
        XCTAssertFalse(WinsEngine.proteinTargetHit(eatenG: 149, targetG: 150))
        XCTAssertFalse(WinsEngine.proteinTargetHit(eatenG: 150, targetG: nil))
    }

    func test_inBedByPlan_asleepBeforePlanPlusGrace_isAWin() {
        let closedOn = date(15, 0)
        // Planned 22:30, asleep 22:40.
        XCTAssertTrue(WinsEngine.inBedByPlan(
            closedOn: closedOn, plannedBedtime: 22 * 60 + 30, sleepStart: date(15, 22, 40), calendar: stockholm
        ))
    }

    func test_inBedByPlan_asleepWellAfterPlan_isNoWin() {
        let closedOn = date(15, 0)
        XCTAssertFalse(WinsEngine.inBedByPlan(
            closedOn: closedOn, plannedBedtime: 22 * 60 + 30, sleepStart: date(15, 23, 30), calendar: stockholm
        ))
    }

    func test_inBedByPlan_planPastMidnight_readsOnTheNextDay() {
        let closedOn = date(15, 0)
        // Planned 00:30, asleep 00:20 on the 16th.
        XCTAssertTrue(WinsEngine.inBedByPlan(
            closedOn: closedOn, plannedBedtime: 24 * 60 + 30, sleepStart: date(16, 0, 20), calendar: stockholm
        ))
    }

    /// 25 October 2026 has 25 hours in Stockholm: 22:30 is still 22:30.
    func test_inBedByPlan_daylightSavingDay_readsWallClockTime() {
        let closedOn = stockholm.date(from: DateComponents(year: 2026, month: 10, day: 25))!
        let asleep = stockholm.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 22, minute: 40))!

        XCTAssertTrue(WinsEngine.inBedByPlan(
            closedOn: closedOn, plannedBedtime: 22 * 60 + 30, sleepStart: asleep, calendar: stockholm
        ))
    }

    func test_inBedByPlan_noPlanOrNoSleep_isNoWin() {
        XCTAssertFalse(WinsEngine.inBedByPlan(closedOn: nil, plannedBedtime: nil, sleepStart: date(15, 22), calendar: stockholm))
        XCTAssertFalse(WinsEngine.inBedByPlan(closedOn: date(15, 0), plannedBedtime: 1_350, sleepStart: nil, calendar: stockholm))
    }

    func test_personalRecordSet_recordDatedToday_isAWin() {
        let record = PersonalRecord(exerciseID: "bench", bestEstimatedOneRepMaxKg: 100, bestEstimatedOneRepMaxAt: date(16, 18))

        XCTAssertTrue(WinsEngine.personalRecordSet([record], on: date(16), calendar: stockholm))
        XCTAssertFalse(WinsEngine.personalRecordSet([record], on: date(17), calendar: stockholm))
    }

    // MARK: - Count

    func test_showsCount_belowThree_isHidden() {
        var context = WinsEngine.Context()
        context.workoutDone = true
        context.waterTargetHit = true

        XCTAssertFalse(WinsEngine.showsCount(WinsEngine.wins(context)))
    }

    func test_showsCount_fromThree_isShown() {
        var context = WinsEngine.Context()
        context.workoutDone = true
        context.waterTargetHit = true

        XCTAssertTrue(WinsEngine.showsCount(WinsEngine.wins(context, added: [WinsDay.AddedWin(text: "Stretched")])))
    }

    func test_showsCount_weeklyPlanOnAWorkoutDay_isNotCountedTwice() {
        var context = WinsEngine.Context()
        context.workoutDone = true
        context.waterTargetHit = true
        context.weeklyPlanMet = true

        XCTAssertFalse(WinsEngine.showsCount(WinsEngine.wins(context)))
    }

    // MARK: - Empty day

    func test_suggestion_emptyDay_isAWalk() {
        XCTAssertEqual(WinsEngine.suggestion(WinsEngine.Context()), .walk)
    }

    func test_suggestion_plannedWorkoutNotDone_isTheWorkout() {
        var context = WinsEngine.Context()
        context.workoutPlanned = true

        XCTAssertEqual(WinsEngine.suggestion(context), .workout)
    }

    // MARK: - Prompt days

    func test_promptKind_wednesdayAndSunday_asksForOneGoodThing() {
        XCTAssertEqual(WinsEngine.promptKind(for: date(16, 21), calendar: stockholm), .oneGoodThing)
        XCTAssertEqual(WinsEngine.promptKind(for: date(20, 21), calendar: stockholm), .oneGoodThing)
    }

    func test_promptKind_otherWeekdays_asksNothing() {
        for day in [14, 15, 17, 18, 19] {
            XCTAssertNil(WinsEngine.promptKind(for: date(day, 21), calendar: stockholm), "December \(day)")
        }
    }

    /// 00:30 Thursday in Stockholm is still Wednesday in UTC, where CI
    /// runs: the injected calendar's day decides.
    func test_promptKind_justAfterMidnight_readsTheCalendarsDay() {
        XCTAssertNil(WinsEngine.promptKind(for: date(17, 0, 30), calendar: stockholm))
    }

    // MARK: - Close

    func test_offersClose_fromSevenInTheEvening() {
        XCTAssertFalse(WinsEngine.offersClose(minuteOfDay: 18 * 60 + 59))
        XCTAssertTrue(WinsEngine.offersClose(minuteOfDay: 19 * 60))
    }

    func test_goodThingSuggestions_takeTheFirstThreeWins() {
        var context = WinsEngine.Context()
        context.workoutDone = true
        context.proteinTargetHit = true
        context.waterTargetHit = true
        context.stepsTargetHit = true
        let wins = WinsEngine.wins(context)

        XCTAssertEqual(WinsEngine.goodThingSuggestions(wins), wins.prefix(3).map(\.title))
    }

    func test_goodThingSuggestions_repeatedTitle_showsOnce() {
        var context = WinsEngine.Context()
        context.workoutDone = true
        context.waterTargetHit = true
        let wins = WinsEngine.wins(context, added: [WinsDay.AddedWin(text: "Finished a workout")])

        XCTAssertEqual(WinsEngine.goodThingSuggestions(wins), ["Finished a workout", "Reached your water goal"])
    }
}
