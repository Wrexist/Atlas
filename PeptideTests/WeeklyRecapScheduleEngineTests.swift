import XCTest
@testable import Peptide

final class WeeklyRecapScheduleEngineTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        c.firstWeekday = 2
        return c
    }()

    /// November 2026: the 22nd is a Sunday, the 23rd a Monday.
    private func november(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)) ?? Date()
    }

    func test_role_sunday_isCurrentWeek() {
        XCTAssertEqual(WeeklyRecapScheduleEngine.role(on: november(22), calendar: calendar), .currentWeek)
    }

    func test_role_monday_isLastWeek() {
        XCTAssertEqual(WeeklyRecapScheduleEngine.role(on: november(23, hour: 7), calendar: calendar), .lastWeek)
    }

    func test_role_tuesdayToSaturday_isHidden() {
        for day in 24...28 {
            XCTAssertNil(WeeklyRecapScheduleEngine.role(on: november(day), calendar: calendar), "Nov \(day)")
        }
    }

    func test_dayInLastWeek_fromMonday_isTheSundayBefore() {
        let day = WeeklyRecapScheduleEngine.dayInLastWeek(from: november(23, hour: 9), calendar: calendar)
        XCTAssertEqual(calendar.component(.day, from: day), 22)
    }

    func test_dayInLastWeek_fromMonday_isTheEndOfSunday() {
        let day = WeeklyRecapScheduleEngine.dayInLastWeek(from: november(23, hour: 9), calendar: calendar)
        XCTAssertEqual(day, calendar.startOfDay(for: november(23)).addingTimeInterval(-1))
        XCTAssertGreaterThan(day, november(22, hour: 23))
    }
}
