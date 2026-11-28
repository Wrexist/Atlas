import XCTest
@testable import Peptide

/// The background refresh that rolls the widgets and the Watch over to the
/// new day must ask to run just after the coming midnight, in the user's
/// time zone, not 24 hours from whenever the app was last opened.
final class DayRolloverRefreshTests: XCTestCase {
    private let stockholm: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return cal
    }()

    private func date(day: Int, hour: Int, minute: Int = 0) throws -> Date {
        try XCTUnwrap(stockholm.date(from: DateComponents(year: 2025, month: 10, day: day, hour: hour, minute: minute)))
    }

    func test_earliestBegin_openedInTheEvening_isFiveMinutesPastTheComingMidnight() throws {
        let begin = DayRolloverRefresh.earliestBegin(after: try date(day: 13, hour: 21, minute: 40), calendar: stockholm)
        XCTAssertEqual(begin, try date(day: 14, hour: 0, minute: 5))
    }

    func test_earliestBegin_openedJustAfterMidnight_waitsForTheNextMidnight() throws {
        let begin = DayRolloverRefresh.earliestBegin(after: try date(day: 14, hour: 0, minute: 2), calendar: stockholm)
        XCTAssertEqual(begin, try date(day: 15, hour: 0, minute: 5))
    }
}
