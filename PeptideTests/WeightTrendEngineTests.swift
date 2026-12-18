import XCTest
@testable import Peptide

final class WeightTrendEngineTests: XCTestCase {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// Sunday Jan 11 2026, noon UTC. This week is Mon Jan 5 – Sun Jan 11.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 11, hour: 12))!
    }

    private func weigh(_ offset: Int, _ kg: Double) -> WeightEntry {
        let start = calendar.startOfDay(for: now)
        return WeightEntry(date: calendar.date(byAdding: .hour, value: offset * 24 + 8, to: start)!, kg: kg)
    }

    func test_points_consecutiveDays_moveQuarterOfTheGap() {
        let points = WeightTrendEngine.points([weigh(-2, 80), weigh(-1, 82)], since: weigh(-10, 0).date, calendar: calendar)
        XCTAssertEqual(points.map(\.kg).last ?? 0, 80.5, accuracy: 0.001)
    }

    func test_points_twoDayGap_smoothsAsTwoDays() {
        let points = WeightTrendEngine.points([weigh(-3, 80), weigh(-1, 82)], since: weigh(-10, 0).date, calendar: calendar)
        // 1 - 0.75² = 0.4375 of the 2 kg gap.
        XCTAssertEqual(points.map(\.kg).last ?? 0, 80.875, accuracy: 0.001)
    }

    func test_weeklyChange_onlyThisWeek_isNil() {
        XCTAssertNil(WeightTrendEngine.weeklyChange([weigh(-3, 81), weigh(-1, 80)], now: now, calendar: calendar))
    }

    func test_weeklyChange_seedsFromFourWeeksBack() throws {
        // Day -20's 85 kg pulls the trend: 85 → 80.50 at day -12 → 79.08 at day -2.
        let change = try XCTUnwrap(WeightTrendEngine.weeklyChange(
            [weigh(-20, 85), weigh(-12, 80), weigh(-2, 79)], now: now, calendar: calendar
        ))
        XCTAssertEqual(change, -1.416, accuracy: 0.001)
    }

    func test_weeklyChange_olderThanFourWeeks_isIgnored() {
        let recent = [weigh(-12, 80), weigh(-2, 79)]
        XCTAssertEqual(
            WeightTrendEngine.weeklyChange([weigh(-40, 90)] + recent, now: now, calendar: calendar),
            WeightTrendEngine.weeklyChange(recent, now: now, calendar: calendar)
        )
    }
}
