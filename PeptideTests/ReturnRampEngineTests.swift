import XCTest
@testable import Peptide

/// The easier first weeks back after 14+ days without a workout: 85 % load
/// and two thirds of the sets, then 95 %, each step twice as long after
/// six weeks off, and never stacked on a deload.
final class ReturnRampEngineTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// 2026-12-12 08:00 UTC.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 8))!
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: now)!
    }

    private func ramp(_ offsets: [Int], at today: Int = 0) -> ReturnRampEngine.Ramp? {
        ReturnRampEngine.ramp(workoutDays: offsets.map(day), now: day(today), calendar: calendar)
    }

    func test_sixteenDaysOff_firstSessionAt85Percent() {
        let result = ramp([-20, -18, -16])
        XCTAssertEqual(result, ReturnRampEngine.Ramp(step: .firstWeek, daysOff: 16))
        let normal = ProgressionEngine.Suggestion(weightKg: 100, reps: 8, reason: .repeatLoad)
        let adjusted = ProgressionEngine.adjusted(normal, for: result!.step.adjustment, incrementKg: 2.5, lastKg: 100)
        XCTAssertEqual(adjusted.weightKg, 85)
        XCTAssertEqual(adjusted.reps, 8, "The first week cuts sets, not reps")
    }

    func test_fiftyDaysOff_rampLastsFourWeeks() {
        let workouts = [-60, -10, -5, 0, 5, 10, 15]
        XCTAssertEqual(ramp(workouts, at: 3)?.step, .firstWeek)
        XCTAssertEqual(ramp(workouts, at: 3)?.daysOff, 50)
        XCTAssertEqual(ramp(workouts, at: 4)?.step, .secondWeek)
        XCTAssertEqual(ramp(workouts, at: 17)?.step, .secondWeek)
        XCTAssertNil(ramp(workouts, at: 18))
    }

    func test_shortBreak_rampsOneWeekPerStep() {
        let workouts = [-30, -6, -1, 4]
        XCTAssertEqual(ramp(workouts)?.step, .firstWeek)
        XCTAssertEqual(ramp(workouts, at: 1)?.step, .secondWeek)
        XCTAssertNil(ramp(workouts, at: 8))
    }

    func test_thirteenDaysOff_noRamp() {
        XCTAssertNil(ramp([-20, -13]))
    }

    func test_secondWorkoutOnReturnDay_staysFirstWeek() {
        XCTAssertEqual(ramp([-30, 0])?.step, .firstWeek)
    }

    func test_noHistory_noRamp() {
        XCTAssertNil(ramp([]))
    }

    func test_secondWeek_lowersLoadTo95Percent() {
        let next = ProgressionEngine.Suggestion(weightKg: 102.5, reps: 8, reason: .addWeight)
        XCTAssertEqual(ProgressionEngine.adjusted(next, for: .returnSecondWeek, incrementKg: 2.5, lastKg: 100).weightKg, 95,
                       "95 % of the last load, not of the progressed one")
    }

    func test_restored_addsBackDroppedSetsOnlyWhileUntouched() {
        let seeded = ProgressionEngine.Suggestion(weightKg: 85, reps: 8, reason: .repeatLoad)
        let trimmed = [SetEntry(index: 1, weightKg: 85, reps: 8), SetEntry(index: 2, weightKg: 85, reps: 8)]
        let result = ReturnRampEngine.restored(trimmed, to: 3, seeded: seeded)
        XCTAssertEqual(result.map(\.weightKg), [85, 85, 85])
        XCTAssertEqual(result.map(\.index), [1, 2, 3])

        var logged = trimmed
        logged[0].completed = true
        XCTAssertEqual(ReturnRampEngine.restored(logged, to: 3, seeded: seeded), logged, "A logged set keeps the exercise as it is")
        var edited = trimmed
        edited[1].weightKg = 90
        XCTAssertEqual(ReturnRampEngine.restored(edited, to: 3, seeded: seeded), edited, "An edited set keeps the exercise as it is")
        XCTAssertEqual(ReturnRampEngine.restored(trimmed + [SetEntry(index: 3, weightKg: 85, reps: 8)], to: 3, seeded: seeded).count, 3,
                       "Nothing to add when no set was dropped")
    }

    func test_retrimmed_dropsRestoredSetsOnlyWhileUntouched() {
        let seeded = ProgressionEngine.Suggestion(weightKg: 102.5, reps: 8, reason: .repeatLoad)
        let restored = (1...3).map { SetEntry(index: $0, weightKg: 102.5, reps: 8) }
        XCTAssertEqual(ReturnRampEngine.retrimmed(restored, from: 3, seeded: seeded).map(\.index), [1, 2])

        var logged = restored
        logged[0].completed = true
        XCTAssertEqual(ReturnRampEngine.retrimmed(logged, from: 3, seeded: seeded), logged, "A logged set keeps the exercise as it is")
        var edited = restored
        edited[2].reps = 10
        XCTAssertEqual(ReturnRampEngine.retrimmed(edited, from: 3, seeded: seeded), edited, "An edited set keeps the exercise as it is")
        let added = restored + [SetEntry(index: 4, weightKg: 102.5, reps: 8)]
        XCTAssertEqual(ReturnRampEngine.retrimmed(added, from: 3, seeded: seeded), added, "An added set keeps the exercise as it is")
    }

    func test_setCount_twoThirdsButAtLeastTwo() {
        XCTAssertEqual(ReturnRampEngine.setCount(working: 3), 2)
        XCTAssertEqual(ReturnRampEngine.setCount(working: 4), 3)
        XCTAssertEqual(ReturnRampEngine.setCount(working: 5), 3)
        XCTAssertEqual(ReturnRampEngine.setCount(working: 2), 2)
        XCTAssertEqual(ReturnRampEngine.setCount(working: 1), 1)
    }

    func test_trimmed_dropsLastPendingWorkingSetsAndKeepsWarmups() {
        let sets = [
            SetEntry(index: 0, weightKg: 40, reps: 8, isWarmup: true),
            SetEntry(index: 1, weightKg: 80, reps: 8),
            SetEntry(index: 2, weightKg: 80, reps: 8),
            SetEntry(index: 3, weightKg: 80, reps: 8),
        ]
        let trimmed = ReturnRampEngine.trimmed(sets)
        XCTAssertEqual(trimmed.map(\.index), [0, 1, 2])
    }

    func test_rampAndDeloadSameDay_lighterOneApplies() {
        XCTAssertEqual(ProgressionEngine.lightest([.deload, .returnFirstWeek]), .returnFirstWeek)
        XCTAssertEqual(ProgressionEngine.lightest([.deload, .returnSecondWeek]), .deload)
        XCTAssertEqual(ProgressionEngine.lightest([nil, .lowRecovery, .returnSecondWeek]), .lowRecovery)
        XCTAssertNil(ProgressionEngine.lightest([nil, nil]))
    }

    // MARK: - After a sick pause

    private func sickPause(days: Int, from start: Int, reason: RoutinePause.Reason = .sick) -> RoutinePause {
        PauseEngine.start(reason, days: days, now: day(start), previous: nil, calendar: calendar)
    }

    private func ramp(_ offsets: [Int], pause: RoutinePause?, at today: Int = 0) -> ReturnRampEngine.Ramp? {
        ReturnRampEngine.ramp(workoutDays: offsets.map(day), pause: pause, now: day(today), calendar: calendar)
    }

    func test_fiveDaysSick_firstSessionBackAt95Percent() {
        let result = ramp([-8], pause: sickPause(days: 5, from: -6))
        XCTAssertEqual(result, ReturnRampEngine.Ramp(step: .secondWeek, daysOff: 5, afterIllness: true))
    }

    func test_weekSick_firstSessionsBackTakeTheFirstWeekStep() {
        XCTAssertEqual(ramp([-10], pause: sickPause(days: 8, from: -9))?.step, .firstWeek)
    }

    func test_sickPause_secondSessionBackStillEased() {
        XCTAssertEqual(ramp([-8, -1], pause: sickPause(days: 5, from: -6))?.afterIllness, true)
    }

    func test_sickPause_thirdSessionBackIsNormal() {
        XCTAssertNil(ramp([-8, -1, 0], pause: sickPause(days: 5, from: -6), at: 1))
    }

    func test_twoDaysSick_noRamp() {
        XCTAssertNil(ramp([-5], pause: sickPause(days: 2, from: -3)))
    }

    func test_travelPause_noIllnessRamp() {
        XCTAssertNil(ramp([-8], pause: sickPause(days: 5, from: -6, reason: .travel)))
    }

    func test_sickPauseEndedEarly_countsTheDaysItCovered() {
        let ended = PauseEngine.end(sickPause(days: 7, from: -3), now: day(-1), calendar: calendar)
        let result = ramp([-5], pause: ended)
        XCTAssertEqual(result?.daysOff, 3)
        XCTAssertEqual(result?.step, .secondWeek)
    }

    func test_backToBackSickPauses_countAllDays() {
        let first = sickPause(days: 3, from: -6)
        let second = PauseEngine.start(.sick, days: 2, now: day(-3), previous: first, calendar: calendar)
        XCTAssertEqual(ramp([-8], pause: second), ReturnRampEngine.Ramp(step: .secondWeek, daysOff: 5, afterIllness: true))
    }

    func test_longBreakAndSickPause_breakFirstWeekWins() {
        let result = ramp([-30], pause: sickPause(days: 5, from: -6))
        XCTAssertEqual(result, ReturnRampEngine.Ramp(step: .firstWeek, daysOff: 30))
    }
}
