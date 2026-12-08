import XCTest
@testable import Peptide

/// The day-28 look-back: when the Now card offers it, and what the sheet's
/// four weeks add up to.
final class MilestoneReviewEngineTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 8, _ minute: Int = 0, in calendar: Calendar? = nil) -> Date {
        (calendar ?? self.calendar).date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? Date()
    }

    private func plan(_ year: Int = 2027, _ month: Int = 1, _ day: Int = 1) -> ProgramPlan {
        ProgramPlan(start: date(year, month, day, 0), lengthDays: 84, updatedAt: date(2026, 12, 1), calendar: calendar)
    }

    private func due(_ plan: ProgramPlan?, at now: Date, done: Set<String> = [], snoozedOn: String? = nil, calendar: Calendar? = nil) -> Int? {
        MilestoneReviewEngine.due(plan: plan, now: now, done: done, snoozedOn: snoozedOn, calendar: calendar ?? self.calendar)
    }

    // MARK: - When it's offered

    func test_noStartDay_offersNothing() {
        XCTAssertNil(due(nil, at: date(2027, 1, 28)))
    }

    func test_day27_offersNothing() {
        XCTAssertNil(due(plan(), at: date(2027, 1, 27, 23, 59)))
    }

    func test_day28_offersDay28() {
        XCTAssertEqual(due(plan(), at: date(2027, 1, 28, 0, 1)), 28)
    }

    func test_day31_stillOffersDay28() {
        XCTAssertEqual(due(plan(), at: date(2027, 1, 31, 23, 59)), 28)
    }

    func test_day32_offersNothing() {
        XCTAssertNil(due(plan(), at: date(2027, 2, 1, 0, 1)))
    }

    func test_done_neverOffersAgain() {
        let period = plan()
        let done: Set<String> = [MilestoneReviewEngine.key(period, day: 28)]
        XCTAssertNil(due(period, at: date(2027, 1, 28), done: done))
        XCTAssertNil(due(period, at: date(2027, 1, 30), done: done))
    }

    func test_doneForAnEarlierStartDay_offersTheNewPeriodsReview() {
        let done: Set<String> = [MilestoneReviewEngine.key(plan(2026, 9, 1), day: 28)]
        XCTAssertEqual(due(plan(), at: date(2027, 1, 28), done: done), 28)
    }

    func test_notNow_hidesForTheRestOfTheDayOnly() {
        XCTAssertNil(due(plan(), at: date(2027, 1, 28, 20), snoozedOn: "2027-01-28"))
        XCTAssertEqual(due(plan(), at: date(2027, 1, 29), snoozedOn: "2027-01-28"), 28)
    }

    func test_dayCount_acrossSpringDaylightSaving_staysOnCalendarDays() {
        // Stockholm moves to summer time early on 28 March 2027.
        let march = plan(2027, 3, 1)
        XCTAssertNil(due(march, at: date(2027, 3, 27, 23, 30)))
        XCTAssertEqual(due(march, at: date(2027, 3, 28, 0, 30)), 28)
        XCTAssertEqual(due(march, at: date(2027, 3, 28, 23, 30)), 28)
        XCTAssertEqual(MilestoneReviewEngine.dayNumber(of: date(2027, 3, 31, 23, 30), in: march, calendar: calendar), 31)
    }

    func test_dayCount_afterTravellingWest_followsTheLocalDate() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        XCTAssertEqual(due(plan(), at: date(2027, 1, 28, 7, in: newYork), calendar: newYork), 28)
        XCTAssertNil(due(plan(), at: date(2027, 1, 27, 22, in: newYork), calendar: newYork))
    }

    // MARK: - The four weeks

    private func session(day: Int, _ exerciseID: String, kg: Double, finished: Bool = true) -> WorkoutSession {
        let start = date(2027, 1, day, 17)
        return WorkoutSession(
            startedAt: start,
            finishedAt: finished ? start.addingTimeInterval(3_600) : nil,
            exercises: [WorkoutExerciseEntry(exerciseID: exerciseID, index: 0, sets: [
                SetEntry(index: 1, weightKg: kg, reps: 1, completed: true),
            ])]
        )
    }

    private func summary(
        metDayKeys: Set<String> = [],
        pausedDayKeys: Set<String> = [],
        sessions: [WorkoutSession] = [],
        weights: [WeightEntry] = [],
        proteinTargetG: Int? = nil,
        proteinG: (Date) -> Int = { _ in 0 }
    ) -> MilestoneReviewEngine.Summary {
        MilestoneReviewEngine.summary(
            day: 28,
            plan: plan(),
            now: date(2027, 1, 28, 20),
            metDayKeys: metDayKeys,
            pausedDayKeys: pausedDayKeys,
            sessions: sessions,
            weights: weights,
            proteinTargetG: proteinTargetG,
            proteinG: proteinG,
            calendar: calendar
        )
    }

    func test_minimumDays_countOnlyDaysOneThrough28() {
        let result = summary(metDayKeys: ["20261231", "20270101", "20270115", "20270128", "20270129"])
        XCTAssertEqual(result.minimumDaysMet, 3)
        XCTAssertEqual(result.weeks, 4)
    }

    func test_pausedDays_leaveTheVerdictInsteadOfCountingAsMissed() {
        let met = Set((1...15).map { String(format: "202701%02d", $0) })
        let paused: Set<String> = ["20270120", "20270121", "20270122", "20270123", "20270124", "20270125", "20270126", "20270110"]
        let result = summary(metDayKeys: met, pausedDayKeys: paused)
        XCTAssertEqual(result.pausedDays, 7, "a paused day the minimum was met on counts as met, not paused")
        XCTAssertEqual(result.verdict, .steady)
        XCTAssertEqual(summary(metDayKeys: met).verdict, .partly)
    }

    func test_workouts_countFinishedSessionsInThePeriodOnly() {
        let sessions = [
            session(day: 2, "Squat", kg: 100),
            session(day: 9, "Squat", kg: 102),
            session(day: 10, "Squat", kg: 102, finished: false),
        ]
        var before = session(day: 1, "Squat", kg: 90)
        before.startedAt = date(2026, 12, 30, 17)
        XCTAssertEqual(summary(sessions: sessions + [before]).workouts, 2)
    }

    func test_weightChange_needsTwoWeighIns() throws {
        let dayOne = WeightEntry(date: date(2027, 1, 1, 8), kg: 90)
        XCTAssertNil(summary(weights: [dayOne]).weightChangeKg)
        let change = try XCTUnwrap(summary(weights: [dayOne, WeightEntry(date: date(2027, 1, 20, 8), kg: 88.5)]).weightChangeKg)
        XCTAssertEqual(change, -1.5, accuracy: 0.001)
    }

    func test_lifts_mostTrainedThreeFromTheFirstWeek_ignoringLaterWorkouts() throws {
        let sessions = [
            session(day: 1, "Squat", kg: 100), session(day: 8, "Squat", kg: 102),
            session(day: 15, "Squat", kg: 104), session(day: 22, "Squat", kg: 106),
            // Day 29 comes after the review's evening.
            session(day: 29, "Squat", kg: 200),
            session(day: 1, "Bench", kg: 80), session(day: 10, "Bench", kg: 82), session(day: 20, "Bench", kg: 84),
            session(day: 2, "Press", kg: 50), session(day: 9, "Press", kg: 51), session(day: 16, "Press", kg: 52),
            // First done in week 2, so it isn't since day 1.
            session(day: 10, "Row", kg: 70), session(day: 15, "Row", kg: 72), session(day: 20, "Row", kg: 74),
            // Too few workouts for a curve.
            session(day: 3, "Deadlift", kg: 140), session(day: 17, "Deadlift", kg: 150),
        ]
        let lifts = summary(sessions: sessions).lifts
        XCTAssertEqual(lifts.map(\.exerciseID), ["Squat", "Bench", "Press"])
        let squat = try XCTUnwrap(lifts.first)
        XCTAssertEqual(squat.changeKg, 6, accuracy: 0.001)
        XCTAssertEqual(squat.latestKg, 106, accuracy: 0.001)
    }

    func test_proteinDays_nilWithoutATarget() {
        XCTAssertNil(summary(proteinG: { _ in 200 }).proteinDaysOnTarget)
    }

    func test_proteinDays_countDaysAtOrAboveTarget() {
        let calendar = self.calendar
        let result = summary(proteinTargetG: 150) { day in
            calendar.component(.day, from: day).isMultiple(of: 2) ? 150 : 120
        }
        XCTAssertEqual(result.proteinDaysOnTarget, 14)
    }

    func test_verdict_thresholds() {
        XCTAssertEqual(MilestoneReviewEngine.verdict(met: 20, of: 28), .steady)
        XCTAssertEqual(MilestoneReviewEngine.verdict(met: 19, of: 28), .partly)
        XCTAssertEqual(MilestoneReviewEngine.verdict(met: 12, of: 28), .partly)
        XCTAssertEqual(MilestoneReviewEngine.verdict(met: 11, of: 28), .thin)
        XCTAssertEqual(MilestoneReviewEngine.verdict(met: 0, of: 0), .thin)
    }
}
