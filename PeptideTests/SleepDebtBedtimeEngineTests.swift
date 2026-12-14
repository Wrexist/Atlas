import XCTest
@testable import Peptide

final class SleepDebtBedtimeEngineTests: XCTestCase {

    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    /// 20:00 on `day` of December 2026 in Stockholm.
    private func evening(_ day: Int, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 20))!
    }

    /// A night of 2026 that went to bed at 23:00 the evening before `day`
    /// and slept `hours`, all asleep.
    private func night(endingOn day: Int, month: Int = 12, hours: Double, calendar: Calendar) -> SleepScoreEngine.Night {
        let start = calendar.date(from: DateComponents(year: 2026, month: month, day: day - 1, hour: 23))!
        return SleepScoreEngine.Night(
            start: start,
            end: start.addingTimeInterval(hours * 3600),
            deep: 0, core: 0, rem: 0,
            unspecified: hours * 3600,
            awake: 0
        )
    }

    private func week(_ hours: [Double], endingOn last: Int, month: Int = 12) -> [SleepScoreEngine.Night] {
        hours.enumerated().map { index, value in
            night(endingOn: last - hours.count + 1 + index, month: month, hours: value, calendar: stockholm)
        }
    }

    // MARK: - Debt

    func test_fewerThanFiveRecentNights_noDebt() {
        let nights = week([5, 5, 5, 5], endingOn: 11)
        XCTAssertNil(SleepDebtBedtimeEngine.debt(nights: nights, targetHours: 8, now: evening(11, calendar: stockholm), calendar: stockholm))
    }

    func test_nightsOlderThanAWeek_areLeftOut() {
        let old = week([4, 4, 4, 4, 4], endingOn: 28, month: 11)
        let recent = week([8, 8, 8, 8, 8], endingOn: 11)
        let debt = SleepDebtBedtimeEngine.debt(nights: old + recent, targetHours: 8, now: evening(11, calendar: stockholm), calendar: stockholm)
        XCTAssertEqual(debt, 0)
    }

    func test_shortWeek_sumsEachNightsShortfall() {
        let nights = week([7, 6, 9, 7.5, 7, 8, 7], endingOn: 11)
        let debt = SleepDebtBedtimeEngine.debt(nights: nights, targetHours: 8, now: evening(11, calendar: stockholm), calendar: stockholm)
        XCTAssertEqual(debt ?? 0, 5.5 * 3600, accuracy: 1)
    }

    func test_springForwardNight_countsTheHourLost() {
        // 28 March 2027 the clocks go 02:00 -> 03:00 in Stockholm, so
        // 23:00 to 07:00 on the wall is seven hours asleep.
        let calendar = stockholm
        var nights: [SleepScoreEngine.Night] = []
        for day in 23...28 {
            let start = calendar.date(from: DateComponents(year: 2027, month: 3, day: day - 1, hour: 23))!
            let end = calendar.date(from: DateComponents(year: 2027, month: 3, day: day, hour: 7))!
            let asleep = end.timeIntervalSince(start)
            nights.append(SleepScoreEngine.Night(start: start, end: end, deep: 0, core: 0, rem: 0, unspecified: asleep, awake: 0))
        }
        let now = calendar.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 21))!
        let debt = SleepDebtBedtimeEngine.debt(nights: nights, targetHours: 8, now: now, calendar: calendar)
        XCTAssertEqual(debt ?? 0, 3600, accuracy: 1)
        XCTAssertEqual(
            SleepDebtBedtimeEngine.adjusted(bedtime: 23 * 60, debt: debt, tonight: []),
            SleepDebtBedtimeEngine.Adjustment(bedtime: 22 * 60 + 45, minutesEarlier: 15, debt: 3600)
        )
    }

    // MARK: - Bedtime

    func test_noData_keepsBedtime() {
        XCTAssertNil(SleepDebtBedtimeEngine.adjusted(bedtime: 23 * 60, debt: nil, tonight: []))
    }

    func test_littleDebt_keepsBedtime() {
        XCTAssertNil(SleepDebtBedtimeEngine.adjusted(bedtime: 23 * 60, debt: 50 * 60, tonight: []))
    }

    func test_someDebt_movesAQuarterHourPerHourOwed() {
        let adjustment = SleepDebtBedtimeEngine.adjusted(bedtime: 23 * 60, debt: 90 * 60, tonight: [])
        XCTAssertEqual(adjustment?.bedtime, 22 * 60 + 45)
        XCTAssertEqual(adjustment?.minutesEarlier, 15)
    }

    func test_bigDebt_isCappedAtHalfAnHour() {
        let adjustment = SleepDebtBedtimeEngine.adjusted(bedtime: 23 * 60, debt: 10 * 3600, tonight: [])
        XCTAssertEqual(adjustment?.bedtime, 22 * 60 + 30)
        XCTAssertEqual(adjustment?.minutesEarlier, SleepDebtBedtimeEngine.maxEarlier)
    }

    func test_earlyShiftBedtime_movesFromThePlannedTime() {
        // A 05:00 start already planned bed at 20:30.
        let adjustment = SleepDebtBedtimeEngine.adjusted(bedtime: 20 * 60 + 30, debt: 4 * 3600, tonight: [])
        XCTAssertEqual(adjustment?.bedtime, 20 * 60)
    }

    func test_bedtimeAfterMidnight_staysOnTonightsClock() {
        let adjustment = SleepDebtBedtimeEngine.adjusted(bedtime: 24 * 60 + 30, debt: 3600, tonight: [])
        XCTAssertEqual(adjustment?.bedtime, 24 * 60 + 15)
    }

    func test_eveningShift_neverMovesBedWithinHalfAnHourOfHome() {
        // Home at 22:10 from a shift ending 21:40 with a half-hour commute:
        // bed no earlier than 22:40, up to the quarter hour.
        let tonight = [WorkScheduleEngine.Block(start: 13 * 60, end: 22 * 60 + 10, pause: nil)]
        let adjustment = SleepDebtBedtimeEngine.adjusted(bedtime: 23 * 60, debt: 5 * 3600, tonight: tonight)
        XCTAssertEqual(adjustment?.bedtime, 22 * 60 + 45)
        XCTAssertEqual(adjustment?.minutesEarlier, 15)
    }

    func test_homeRightAtBedtime_keepsBedtime() {
        let tonight = [WorkScheduleEngine.Block(start: 14 * 60, end: 22 * 60 + 50, pause: nil)]
        XCTAssertNil(SleepDebtBedtimeEngine.adjusted(bedtime: 23 * 60, debt: 5 * 3600, tonight: tonight))
    }

    func test_homeAt2240_keepsBedtime() {
        let tonight = [WorkScheduleEngine.Block(start: 13 * 60 + 30, end: 22 * 60 + 40, pause: nil)]
        XCTAssertNil(SleepDebtBedtimeEngine.adjusted(bedtime: 23 * 60, debt: 5 * 3600, tonight: tonight))
    }

    func test_overnightShiftTonight_keepsBedtime() {
        // 21:00 to 07:00 tomorrow: at work at the usual bedtime.
        let tonight = [WorkScheduleEngine.Block(start: 21 * 60, end: 31 * 60, pause: nil)]
        XCTAssertNil(SleepDebtBedtimeEngine.adjusted(bedtime: 23 * 60, debt: 5 * 3600, tonight: tonight))
    }

    func test_nightShiftEndingThisMorning_stillMovesBedtime() {
        let tonight = [WorkScheduleEngine.Block(start: -3 * 60, end: 7 * 60, pause: nil)]
        XCTAssertEqual(SleepDebtBedtimeEngine.adjusted(bedtime: 23 * 60, debt: 5 * 3600, tonight: tonight)?.bedtime, 22 * 60 + 30)
    }
}
