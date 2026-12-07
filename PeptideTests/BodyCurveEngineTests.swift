import XCTest
@testable import Peptide

/// Waist and body fat as a curve on the Biology tab.
@MainActor
final class BodyCurveEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func reading(_ day: Int, _ value: Double, month: Int = 1, hour: Int = 9) -> BodyCurveEngine.Reading {
        BodyCurveEngine.Reading(date: date(2027, month, day, hour: hour), value: value)
    }

    private func plan(startingOn day: Int) -> ProgramPlan {
        ProgramPlan(start: date(2027, 1, day, hour: 0), lengthDays: 84, updatedAt: date(2026, 12, 1), calendar: calendar)
    }

    private func curve(
        _ readings: [BodyCurveEngine.Reading],
        biomarker: Biomarker = .waist,
        unit: MeasurementUnit = .metric,
        plan: ProgramPlan? = nil
    ) -> BodyCurveEngine.Curve? {
        BodyCurveEngine.curve(for: biomarker, readings: readings, unit: unit, plan: plan, calendar: calendar)
    }

    // MARK: - Showing

    func test_noReadings_hidesCurve() {
        XCTAssertNil(curve([]))
    }

    func test_twoDays_hidesCurve() {
        XCTAssertNil(curve([reading(1, 90), reading(5, 89)]))
    }

    func test_threeReadingsOnTwoDays_hidesCurve() {
        XCTAssertNil(curve([reading(1, 90), reading(1, 89, hour: 20), reading(5, 88)]))
    }

    func test_threeDays_showsCurve() {
        XCTAssertEqual(curve([reading(1, 90), reading(5, 89), reading(9, 88)])?.points.count, 3)
    }

    // MARK: - Same day

    func test_sameDay_keepsLatestReading() {
        let result = curve([reading(1, 90), reading(5, 87, hour: 21), reading(5, 89, hour: 7), reading(9, 88)])
        XCTAssertEqual(result?.points.map(\.value), [90, 87, 88])
    }

    func test_unsortedInput_comesOutOldestFirst() {
        let result = curve([reading(9, 88), reading(1, 90), reading(5, 89)])
        XCTAssertEqual(result?.points.map(\.value), [90, 89, 88])
    }

    func test_lateEveningAndEarlyMorning_staySeparateLocalDays() {
        let daily = BodyCurveEngine.latestPerDay(
            [reading(1, 90, hour: 23), reading(2, 89, hour: 0)],
            calendar: calendar
        )
        XCTAssertEqual(daily.count, 2)
    }

    // MARK: - Units

    func test_imperial_convertsWaistToInches() throws {
        let result = try XCTUnwrap(curve([reading(1, 101.6), reading(5, 96.52), reading(9, 91.44)], unit: .imperial))
        XCTAssertEqual(result.latest.value, 36, accuracy: 0.001)
        XCTAssertEqual(result.change, -4, accuracy: 0.001)
    }

    func test_imperial_leavesBodyFatInPercent() throws {
        let result = try XCTUnwrap(curve([reading(1, 20), reading(5, 19), reading(9, 18)], biomarker: .bodyFat, unit: .imperial))
        XCTAssertEqual(result.latest.value, 18, accuracy: 0.001)
        XCTAssertEqual(result.change, -2, accuracy: 0.001)
    }

    // MARK: - Baseline

    func test_noPlan_comparesWithFirstReading() throws {
        let result = try XCTUnwrap(curve([reading(1, 90), reading(5, 89), reading(9, 87)]))
        XCTAssertEqual(result.baseline, .firstReading)
        XCTAssertEqual(result.change, -3, accuracy: 0.001)
        XCTAssertNil(result.dayOne)
    }

    func test_readingOnDayOne_comparesWithDayOne() throws {
        let result = try XCTUnwrap(curve([reading(1, 92), reading(10, 90), reading(15, 89), reading(20, 87)], plan: plan(startingOn: 10)))
        XCTAssertEqual(result.baseline, .dayOne)
        XCTAssertEqual(result.change, -3, accuracy: 0.001)
        XCTAssertEqual(result.dayOne, date(2027, 1, 10, hour: 0))
    }

    func test_eveningBeforeDayOne_countsAsDayOne() throws {
        let result = try XCTUnwrap(curve([reading(1, 92), reading(9, 90, hour: 19), reading(20, 87)], plan: plan(startingOn: 10)))
        XCTAssertEqual(result.baseline, .dayOne)
        XCTAssertEqual(result.change, -3, accuracy: 0.001)
    }

    func test_morningBeforeDayOne_doesNotCountAsDayOne() throws {
        let result = try XCTUnwrap(curve([reading(1, 92), reading(9, 90, hour: 8), reading(20, 87)], plan: plan(startingOn: 10)))
        XCTAssertEqual(result.baseline, .firstReading)
        XCTAssertEqual(result.change, -5, accuracy: 0.001)
    }

    func test_noReadingNearDayOne_fallsBackToFirstReading() throws {
        let result = try XCTUnwrap(curve([reading(1, 92), reading(20, 89), reading(25, 87)], plan: plan(startingOn: 10)))
        XCTAssertEqual(result.baseline, .firstReading)
        XCTAssertEqual(result.change, -5, accuracy: 0.001)
    }

    func test_dayOneIsLatestReading_fallsBackToFirstReading() throws {
        let result = try XCTUnwrap(curve([reading(1, 92), reading(5, 91), reading(10, 90)], plan: plan(startingOn: 10)))
        XCTAssertEqual(result.baseline, .firstReading)
        XCTAssertEqual(result.change, -2, accuracy: 0.001)
    }

    func test_dayOneAfterReadings_isNotMarked() throws {
        let result = try XCTUnwrap(curve([reading(1, 92), reading(5, 91), reading(9, 90)], plan: plan(startingOn: 20)))
        XCTAssertNil(result.dayOne)
        XCTAssertEqual(result.baseline, .firstReading)
    }

    func test_dayOneAcrossMonthBoundary_findsEveningBefore() throws {
        let result = try XCTUnwrap(curve(
            [reading(20, 93), reading(31, 91, hour: 18), reading(15, 88, month: 2)],
            plan: plan(startingOn: 32)
        ))
        XCTAssertEqual(result.baseline, .dayOne)
        XCTAssertEqual(result.change, -3, accuracy: 0.001)
    }

    // MARK: - Trend

    func test_trend_onStraightLine_matchesReadings() throws {
        let result = try XCTUnwrap(curve([reading(1, 90), reading(2, 89), reading(3, 88)]))
        XCTAssertEqual(result.trend.count, 2)
        XCTAssertEqual(result.trend[0].value, 90, accuracy: 0.001)
        XCTAssertEqual(result.trend[1].value, 88, accuracy: 0.001)
    }

    func test_trend_endsAtFirstAndLastReading() throws {
        let result = try XCTUnwrap(curve([reading(1, 90), reading(4, 91), reading(9, 87)]))
        XCTAssertEqual(result.trend.map(\.date), [date(2027, 1, 1), date(2027, 1, 9)])
    }

    func test_trend_acrossSpringForward_staysFinite() throws {
        let result = try XCTUnwrap(curve([reading(27, 90, month: 3), reading(28, 89, month: 3), reading(29, 88, month: 3)]))
        XCTAssertTrue(result.trend.allSatisfy { $0.value.isFinite })
        XCTAssertEqual(result.points.count, 3)
    }

    // MARK: - Read window

    func test_readingsStart_withoutPlan_isAYearBack() {
        let start = BodyCurveEngine.readingsStart(plan: nil, now: date(2027, 6, 1, hour: 15), calendar: calendar)
        XCTAssertEqual(start, date(2026, 6, 1, hour: 0))
    }

    func test_readingsStart_withRecentPlan_isAYearBack() {
        let start = BodyCurveEngine.readingsStart(plan: plan(startingOn: 10), now: date(2027, 6, 1), calendar: calendar)
        XCTAssertEqual(start, date(2026, 6, 1, hour: 0))
    }

    func test_readingsStart_withOldPlan_reachesTheEveningBeforeDayOne() {
        let start = BodyCurveEngine.readingsStart(plan: plan(startingOn: 10), now: date(2028, 6, 1), calendar: calendar)
        XCTAssertEqual(start, date(2027, 1, 9, hour: 0))
    }

    func test_trendLine_withOnePoint_isEmpty() {
        XCTAssertTrue(BodyCurveEngine.trendLine([BodyCurveEngine.Point(date: date(2027, 1, 1), value: 90)]).isEmpty)
    }
}
