import XCTest
@testable import Peptide

/// Profile's "Days logged" counts a day once, whatever was logged on it.
final class LoggedDaysEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    func test_count_countsEachDayOnce() {
        let dates = [date(2, 7), date(2, 21), date(3, 12), date(5, 0), date(5, 23)]
        XCTAssertEqual(LoggedDaysEngine.count(dates, calendar: calendar), 3)
    }

    func test_count_noDates_isZero() {
        XCTAssertEqual(LoggedDaysEngine.count([], calendar: calendar), 0)
    }

    /// A supplement check-off is stored as a day key, not a date; a day
    /// with both a check-off and a meal still counts once.
    func test_count_dayKeysJoinTheDates() {
        let dates = [date(2, 12)]
        let keys = ["2026-11-02", "2026-11-04", "2026-11-04"]
        XCTAssertEqual(LoggedDaysEngine.count(dates, dayKeys: keys, calendar: calendar), 2)
    }
}
