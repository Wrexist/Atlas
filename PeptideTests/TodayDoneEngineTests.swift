import XCTest
@testable import Peptide

final class TodayDoneEngineTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute)) ?? Date()
    }

    /// Meals, training and weight done; water at `waterOz` of the
    /// `waterGoalOz` goal.
    private func checklist(waterOz: Double, waterGoalOz: Double = 100, weighed: Bool = true) -> TodayChecklistEngine.State {
        TodayChecklistEngine.State(
            loggedMeals: [.breakfast, .lunch, .dinner],
            trainedToday: true,
            isTrainingDay: true,
            waterFluidOunces: waterOz,
            weightTodayKg: weighed ? 80 : nil,
            currentMeal: .dinner,
            goals: DailyChecklistGoals(waterFluidOunces: waterGoalOz, meals: [.breakfast, .lunch, .dinner])
        )
    }

    private func done(_ section: TodaySection, _ input: TodayDoneEngine.Input) -> TodayDoneEngine.Done? {
        TodayDoneEngine.done(section, in: input)
    }

    // MARK: - Check-in

    func test_checkIn_loggedToday_isDoneWithEnergyAndMood() {
        let entry = OutcomeEntry(date: date(7, 8), energy: 4, sleepQuality: 3, recovery: 3, mood: 5, focus: 2)
        XCTAssertEqual(done(.wellness, .init(checkIn: entry)), .checkIn(energy: 4, mood: 5))
    }

    func test_checkIn_missing_isNotDone() {
        XCTAssertNil(done(.wellness, .init()))
    }

    // MARK: - Training

    func test_training_sessionFinished_isDone() {
        XCTAssertEqual(done(.movement, .init(sessions: 1, trainingMinutes: 52)), .training(sessions: 1, minutes: 52))
    }

    func test_training_noSession_isNotDoneEvenOnRestDay() {
        XCTAssertNil(done(.movement, .init(sessions: 0, trainingMinutes: 0)))
    }

    func test_training_healthOnlyWorkout_isDone() {
        XCTAssertEqual(
            done(.movement, .init(sessions: 0, trainingMinutes: 0, trainedInHealth: true)),
            .training(sessions: 0, minutes: 0)
        )
    }

    // MARK: - Steps

    func test_steps_goalReached_isDone() {
        XCTAssertEqual(done(.steps, .init(steps: 10_240, stepGoal: 10_000)), .steps(steps: 10_240, goal: 10_000))
    }

    func test_steps_belowGoal_isNotDone() {
        XCTAssertNil(done(.steps, .init(steps: 9_999, stepGoal: 10_000)))
    }

    func test_steps_noGoal_isNotDone() {
        XCTAssertNil(done(.steps, .init(steps: 12_000, stepGoal: 0)))
    }

    func test_steps_noHealthData_isNotDone() {
        XCTAssertNil(done(.steps, .init(steps: nil, stepGoal: 10_000)))
    }

    // MARK: - Checklist

    func test_checklist_everyRowAndSupplementDone_isDone() {
        let input = TodayDoneEngine.Input(checklist: checklist(waterOz: 100), supplementsTaken: 2, supplementsTotal: 2)
        XCTAssertEqual(done(.checklist, input), .checklist(done: 6, total: 6))
    }

    func test_checklist_waterShort_isNotDone() {
        XCTAssertNil(done(.checklist, .init(checklist: checklist(waterOz: 99))))
    }

    func test_checklist_supplementOpen_isNotDone() {
        let input = TodayDoneEngine.Input(checklist: checklist(waterOz: 100), supplementsTaken: 1, supplementsTotal: 2)
        XCTAssertNil(done(.checklist, input))
    }

    func test_checklist_noWaterGoal_isNotDone() {
        XCTAssertNil(done(.checklist, .init(checklist: checklist(waterOz: 50, waterGoalOz: 0))))
    }

    func test_checklist_rowCoveredElsewhere_doesNotHoldItOpen() {
        var state = checklist(waterOz: 100)
        state.trainedToday = false
        state.coveredElsewhere = [.training]
        XCTAssertEqual(done(.checklist, .init(checklist: state)), .checklist(done: 3, total: 3))
    }

    func test_checklist_missing_isNotDone() {
        XCTAssertNil(done(.checklist, .init()))
    }

    // MARK: - Habits

    func test_habits_allDueDone_isDone() {
        XCTAssertEqual(done(.habits, .init(habitsDue: 4, habitsDone: 4)), .habits(done: 4, total: 4))
    }

    func test_habits_oneLeft_isNotDone() {
        XCTAssertNil(done(.habits, .init(habitsDue: 4, habitsDone: 3)))
    }

    func test_habits_noneDue_isNotDone() {
        XCTAssertNil(done(.habits, .init(habitsDue: 0, habitsDone: 0)))
    }

    // MARK: - Sections that never shrink

    func test_doses_neverShrink() {
        let entry = OutcomeEntry(date: date(7, 8), energy: 4, sleepQuality: 3, recovery: 3, mood: 5, focus: 2)
        let everythingDone = TodayDoneEngine.Input(
            checkIn: entry, sessions: 1, trainingMinutes: 40, steps: 12_000, stepGoal: 10_000,
            checklist: checklist(waterOz: 100), habitsDue: 2, habitsDone: 2
        )
        for section in [TodaySection.doses, .atAGlance, .coaching, .overview, .weeklyRecap, .momentum, .explore, .timeline, .healthMonitor] {
            XCTAssertNil(done(section, everythingDone), "\(section) never shrinks")
        }
    }

    // MARK: - Expansion

    func test_expansion_tappedSection_staysOpenForTheDay() {
        var expansion = TodayDoneEngine.Expansion()
        expansion.expand(.checklist, now: date(7, 9), calendar: calendar)
        XCTAssertTrue(expansion.isExpanded(.checklist, now: date(7, 23, 59), calendar: calendar))
        XCTAssertFalse(expansion.isExpanded(.habits, now: date(7, 23, 59), calendar: calendar))
    }

    func test_expansion_afterMidnight_resets() {
        var expansion = TodayDoneEngine.Expansion()
        expansion.expand(.checklist, now: date(7, 23, 50), calendar: calendar)
        XCTAssertFalse(expansion.isExpanded(.checklist, now: date(8, 0, 5), calendar: calendar))
    }

    func test_expansion_expandOnNewDay_dropsYesterdaysSections() {
        var expansion = TodayDoneEngine.Expansion()
        expansion.expand(.checklist, now: date(6, 20), calendar: calendar)
        expansion.expand(.habits, now: date(7, 8), calendar: calendar)
        XCTAssertTrue(expansion.isExpanded(.habits, now: date(7, 9), calendar: calendar))
        XCTAssertFalse(expansion.isExpanded(.checklist, now: date(7, 9), calendar: calendar))
    }

    func test_expansion_monthBoundary_resets() {
        var expansion = TodayDoneEngine.Expansion()
        expansion.expand(.wellness, now: date(30, 22, month: 11), calendar: calendar)
        XCTAssertFalse(expansion.isExpanded(.wellness, now: date(1, 7, month: 12), calendar: calendar))
    }

    func test_expansion_dstChangeDay_holdsAllDay() {
        var expansion = TodayDoneEngine.Expansion()
        expansion.expand(.steps, now: date(25, 1, month: 10), calendar: calendar)
        XCTAssertTrue(expansion.isExpanded(.steps, now: date(25, 23, month: 10), calendar: calendar))
    }

    func test_expansion_fresh_isCollapsed() {
        XCTAssertFalse(TodayDoneEngine.Expansion().isExpanded(.checklist, now: date(7, 12), calendar: calendar))
    }
}
