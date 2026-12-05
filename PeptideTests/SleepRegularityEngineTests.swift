import XCTest
@testable import Peptide

final class SleepRegularityEngineTests: XCTestCase {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2025-10-10 00:00 UTC.
    private let dayZero = Date(timeIntervalSince1970: 1_760_054_400)

    /// A night from `bed` hours on `day − 1` (24 = midnight) to `wake` hours on `day`.
    private func night(day: Int, bed: Double = 23, wake: Double = 7) -> SleepScoreEngine.Night {
        let start = dayZero.addingTimeInterval(Double(day - 1) * 86_400 + bed * 3600)
        let end = dayZero.addingTimeInterval(Double(day) * 86_400 + wake * 3600)
        let asleep = end.timeIntervalSince(start)
        return SleepScoreEngine.Night(start: start, end: end, deep: 0, core: asleep, rem: 0, unspecified: 0, awake: 0)
    }

    func test_index_identicalNights_isPerfect() {
        let nights = (1...8).map { night(day: $0) }

        XCTAssertEqual(SleepRegularityEngine.index(nights: nights, calendar: utc), 100)
    }

    func test_index_alternatingSchedule_scoresLowerThanSteady() throws {
        let steady = (1...8).map { night(day: $0) }
        let shifting = (1...8).map { $0.isMultiple(of: 2) ? night(day: $0, bed: 27, wake: 11) : night(day: $0) }

        let steadyIndex = try XCTUnwrap(SleepRegularityEngine.index(nights: steady, calendar: utc))
        let shiftingIndex = try XCTUnwrap(SleepRegularityEngine.index(nights: shifting, calendar: utc))

        XCTAssertLessThan(shiftingIndex, steadyIndex)
        // Four of the eight asleep hours move each day: 2 × 4 h of 24 h disagree.
        XCTAssertEqual(shiftingIndex, 33)
    }

    func test_index_missingNight_isSkippedNotCountedAsAwake() {
        let nights = (1...9).filter { $0 != 5 }.map { night(day: $0) }

        XCTAssertEqual(SleepRegularityEngine.index(nights: nights, calendar: utc), 100)
    }

    func test_index_tooFewDayPairs_isNil() {
        let nights = (1...4).map { night(day: $0) }

        XCTAssertNil(SleepRegularityEngine.index(nights: nights, calendar: utc))
    }

    func test_index_wakeAtShiftingTimes_scoresBelowUnbrokenNights() throws {
        let unbroken = (1...8).map { night(day: $0) }
        // Awake for an hour, at 01:00 on even nights and 04:00 on odd ones.
        let interrupted = (1...8).map { day -> SleepScoreEngine.Night in
            var broken = night(day: day)
            let wake = dayZero.addingTimeInterval(Double(day) * 86_400 + (day.isMultiple(of: 2) ? 1 : 4) * 3600)
            broken.awakeSpans = [DateInterval(start: wake, duration: 3600)]
            return broken
        }

        let unbrokenIndex = try XCTUnwrap(SleepRegularityEngine.index(nights: unbroken, calendar: utc))
        let brokenIndex = try XCTUnwrap(SleepRegularityEngine.index(nights: interrupted, calendar: utc))

        XCTAssertEqual(unbrokenIndex, 100)
        // Two hours of each 24 disagree: 200 × 22/24 − 100.
        XCTAssertEqual(brokenIndex, 83)
    }

    func test_index_sameClockTimesAcrossTheAutumnClockChange_isPerfect() throws {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        // 23:00 to 07:00 local every night, 21 to 31 Oct 2025; clocks go back on the 26th.
        let nights = try (21...31).map { wakeDay -> SleepScoreEngine.Night in
            let start = try XCTUnwrap(stockholm.date(from: DateComponents(year: 2025, month: 10, day: wakeDay - 1, hour: 23)))
            let end = try XCTUnwrap(stockholm.date(from: DateComponents(year: 2025, month: 10, day: wakeDay, hour: 7)))
            let asleep = end.timeIntervalSince(start)
            return SleepScoreEngine.Night(start: start, end: end, deep: 0, core: asleep, rem: 0, unspecified: 0, awake: 0)
        }

        XCTAssertEqual(SleepRegularityEngine.index(nights: nights, calendar: stockholm), 100)
    }
}

final class DaylightEngineTests: XCTestCase {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private let dayZero = Date(timeIntervalSince1970: 1_760_054_400)

    private func day(_ index: Int) -> Date { dayZero.addingTimeInterval(Double(index) * 86_400) }

    func test_summary_todayAndAverageOfThePriorWeek() throws {
        let daily = (0...8).map { (date: day($0), value: Double($0 * 10)) }

        let summary = try XCTUnwrap(DaylightEngine.summary(daily: daily, now: day(8).addingTimeInterval(15 * 3600), calendar: utc))

        XCTAssertEqual(summary.today, 80)
        // Days 1…7: 10…70, mean 40. Day 0 falls outside the week.
        XCTAssertEqual(try XCTUnwrap(summary.weekAverage), 40, accuracy: 0.0001)
    }

    func test_summary_nothingYetToday_isZeroNotMissing() throws {
        let daily = [(date: day(3), value: 45.0)]

        let summary = try XCTUnwrap(DaylightEngine.summary(daily: daily, now: day(4).addingTimeInterval(8 * 3600), calendar: utc))

        XCTAssertEqual(summary.today, 0)
        XCTAssertEqual(summary.weekAverage, 45)
    }

    func test_summary_noReadings_isNil() {
        XCTAssertNil(DaylightEngine.summary(daily: [], now: day(1), calendar: utc))
    }
}
