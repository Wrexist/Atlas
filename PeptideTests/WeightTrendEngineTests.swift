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

    func test_average_weighsDaysNotReadings() throws {
        let week = try XCTUnwrap(WeeklyCheckInEngine.week(0, before: now, calendar: calendar))
        let points = [weigh(-6, 80), weigh(-1, 79), weigh(0, 79)].map { WeeklyCheckIn.Point(date: $0.date, kg: $0.kg) }
        // Five days at 80 and two at 79, not one reading against two.
        let average = try XCTUnwrap(WeightTrendEngine.average(points, in: week, calendar: calendar))
        XCTAssertEqual(average, 558.0 / 7, accuracy: 0.001)
    }

    func test_average_noWeighInInsideTheWeek_isNil() throws {
        let week = try XCTUnwrap(WeeklyCheckInEngine.week(0, before: now, calendar: calendar))
        let points = [WeeklyCheckIn.Point(date: weigh(-10, 80).date, kg: 80)]
        XCTAssertNil(WeightTrendEngine.average(points, in: week, calendar: calendar))
    }

    func test_weeklyChange_onlyThisWeek_isNil() {
        XCTAssertNil(WeightTrendEngine.weeklyChange([weigh(-3, 81), weigh(-1, 80)], now: now, calendar: calendar))
    }

    func test_weeklyChange_seedsFromFourWeeksBack() throws {
        // Day -20's 85 kg pulls the trend: 85 → 80.50 at day -12 → 79.08
        // at day -2. Carried over each day: 79.894 against 81.143.
        let change = try XCTUnwrap(WeightTrendEngine.weeklyChange(
            [weigh(-20, 85), weigh(-12, 80), weigh(-2, 79)], now: now, calendar: calendar
        ))
        XCTAssertEqual(change, -1.2497, accuracy: 0.001)
    }

    func test_weeklyChange_olderThanFourWeeks_isIgnored() {
        let recent = [weigh(-12, 80), weigh(-2, 79)]
        XCTAssertEqual(
            WeightTrendEngine.weeklyChange([weigh(-40, 90)] + recent, now: now, calendar: calendar),
            WeightTrendEngine.weeklyChange(recent, now: now, calendar: calendar)
        )
    }
}
