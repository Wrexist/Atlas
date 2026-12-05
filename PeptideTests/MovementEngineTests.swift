import XCTest
@testable import Peptide

final class MovementEngineTests: XCTestCase {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2025-10-10 00:00 UTC.
    private let dayZero = Date(timeIntervalSince1970: 1_760_054_400)

    private func day(_ index: Int, exercise: Double, stand: Double = 10) -> MovementEngine.Day {
        MovementEngine.Day(
            date: dayZero.addingTimeInterval(Double(index) * 86_400),
            exerciseMinutes: exercise,
            exerciseGoal: 30,
            standHours: stand,
            standGoal: 12
        )
    }

    func test_summary_fillsMissingDaysAndCountsGoalsMet() throws {
        let now = dayZero.addingTimeInterval(6 * 86_400 + 15 * 3600)
        let days = [day(0, exercise: 45), day(2, exercise: 30), day(4, exercise: 12), day(6, exercise: 31)]

        let summary = try XCTUnwrap(MovementEngine.summary(days: days, now: now, calendar: utc))

        XCTAssertEqual(summary.week.count, 7)
        XCTAssertEqual(summary.week.first?.date, dayZero)
        XCTAssertEqual(summary.activeDays, 3)
        XCTAssertEqual(summary.today?.exerciseMinutes, 31)
        XCTAssertEqual(summary.daysWithData, 4)
        // Finished days with data only: 45, 30 and 12. Today's 31 is still running.
        XCTAssertEqual(try XCTUnwrap(summary.averageExercise), 29, accuracy: 0.001)
    }

    func test_goal_comesFromTheNewestRealDay() throws {
        let now = dayZero.addingTimeInterval(6 * 86_400 + 3600)
        let longGoal = MovementEngine.Day(date: dayZero.addingTimeInterval(4 * 86_400), exerciseMinutes: 50, exerciseGoal: 60, standHours: 10, standGoal: 12)

        let summary = try XCTUnwrap(MovementEngine.summary(days: [longGoal], now: now, calendar: utc))

        XCTAssertEqual(summary.exerciseGoal, 60)
        XCTAssertFalse(try XCTUnwrap(summary.week.last).hasData)
    }

    func test_average_onlyTodayRecorded_isNil() throws {
        let now = dayZero.addingTimeInterval(6 * 86_400 + 15 * 3600)
        let summary = try XCTUnwrap(MovementEngine.summary(days: [day(6, exercise: 20)], now: now, calendar: utc))

        XCTAssertNil(summary.averageExercise)
    }

    func test_summary_nothingRecorded_isNil() {
        let now = dayZero.addingTimeInterval(6 * 86_400)
        XCTAssertNil(MovementEngine.summary(days: [day(3, exercise: 0, stand: 0)], now: now, calendar: utc))
    }

    func test_summary_noWatchSummaryToday_hasNoToday() throws {
        let now = dayZero.addingTimeInterval(6 * 86_400 + 3600)
        let summary = try XCTUnwrap(MovementEngine.summary(days: [day(5, exercise: 20)], now: now, calendar: utc))

        XCTAssertNil(summary.today)
        XCTAssertEqual(summary.week.last?.exerciseMinutes, 0)
    }
}
