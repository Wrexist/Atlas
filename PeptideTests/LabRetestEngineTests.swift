import XCTest
@testable import Peptide

final class LabRetestEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    func test_noLabValues_isNil() {
        XCTAssertNil(LabRetestEngine.due(history: [], sex: .male, calendar: calendar))
    }

    func test_allInRange_isDueSixMonthsAfterLatestDraw() {
        let history = [
            LabValue(date: date(2026, 3, 1), panel: .tsh, value: 2),
            LabValue(date: date(2026, 6, 10), panel: .tsh, value: 1.8),
        ]

        let due = LabRetestEngine.due(history: history, sex: .male, calendar: calendar)

        XCTAssertEqual(due?.date, date(2026, 12, 10))
        XCTAssertEqual(due?.lastDraw, date(2026, 6, 10))
        XCTAssertEqual(due?.outOfRange, [])
    }

    func test_latestValueOutOfRange_isDueThreeMonthsAfterItsDraw() {
        // Vitamin D low in May; ferritin was low before but is fine now.
        let history = [
            LabValue(date: date(2026, 2, 1), panel: .ferritin, value: 1),
            LabValue(date: date(2026, 5, 20), panel: .ferritin, value: 120),
            LabValue(date: date(2026, 5, 20), panel: .vitaminD, value: 5),
            LabValue(date: date(2026, 7, 1), panel: .tsh, value: 2),
        ]

        let due = LabRetestEngine.due(history: history, sex: .male, calendar: calendar)

        XCTAssertEqual(due?.date, date(2026, 8, 20))
        XCTAssertEqual(due?.outOfRange, [.vitaminD])
    }

    func test_reminder_isAWeekBeforeDueAtTen() {
        let due = LabRetestEngine.Due(date: date(2026, 12, 10), lastDraw: date(2026, 6, 10), outOfRange: [])

        XCTAssertEqual(LabRetestEngine.reminderDate(for: due, now: date(2026, 11, 1), calendar: calendar),
                       date(2026, 12, 3, hour: 10))
    }

    func test_reminder_pastItsDay_isNil() {
        let due = LabRetestEngine.Due(date: date(2026, 12, 10), lastDraw: date(2026, 6, 10), outOfRange: [])

        XCTAssertNil(LabRetestEngine.reminderDate(for: due, now: date(2026, 12, 4), calendar: calendar))
    }
}
