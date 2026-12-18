import XCTest
@testable import Peptide

final class CloseDayReminderEngineTests: XCTestCase {

    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 15) -> Date {
        stockholm.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func placement(
        now: Date,
        isClosed: Bool = false,
        bedtimeRing: Date? = nil,
        cappedMinute: Int = CloseDayReminderEngine.minute
    ) -> CloseDayReminderEngine.Placement? {
        CloseDayReminderEngine.placement(
            now: now, isClosed: isClosed, bedtimeRing: bedtimeRing, cappedMinute: cappedMinute, calendar: stockholm
        )
    }

    func test_openDayNoBedtime_ringsAtTwentyOneThirty() {
        XCTAssertEqual(placement(now: at(18)), .own(at(21, 30)))
    }

    // MARK: - Late shift

    private func shift(endingAt minute: Int) -> [WorkScheduleEngine.Block] {
        [WorkScheduleEngine.Block(start: minute - 8 * 60, end: minute, pause: nil)]
    }

    func test_minute_eveningOff_isTwentyOneThirty() {
        XCTAssertEqual(CloseDayReminderEngine.minute(after: []), 21 * 60 + 30)
    }

    /// Home at 22:00: the Now card offers the close at 22:30, the ring
    /// follows half an hour later instead of ringing at work.
    func test_lateShift_ringsHalfAnHourAfterTheNowCardsClose() {
        let minute = CloseDayReminderEngine.minute(after: shift(endingAt: 22 * 60))
        XCTAssertEqual(minute, 23 * 60)
        XCTAssertEqual(
            CloseDayReminderEngine.placement(
                now: at(18), isClosed: false, bedtimeRing: nil, cappedMinute: minute, closeMinute: minute, calendar: stockholm
            ),
            .own(at(23))
        )
    }

    func test_shiftEndingNearMidnight_ringsNothingThatEvening() {
        let minute = CloseDayReminderEngine.minute(after: shift(endingAt: 23 * 60 + 40))
        XCTAssertNil(CloseDayReminderEngine.placement(
            now: at(18), isClosed: false, bedtimeRing: nil, cappedMinute: minute, closeMinute: minute, calendar: stockholm
        ))
    }

    func test_closedDay_ringsNothing() {
        XCTAssertNil(placement(now: at(18), isClosed: true))
    }

    func test_afterTwentyOneThirty_ringsNothing() {
        XCTAssertNil(placement(now: at(21, 45)))
    }

    func test_windDownBeforeTwentyTwoThirty_carriesTheClose() {
        XCTAssertEqual(placement(now: at(18), bedtimeRing: at(22)), .bedtime)
        XCTAssertEqual(placement(now: at(18), bedtimeRing: at(20, 30)), .bedtime)
    }

    func test_lateWindDown_closeRingsOnItsOwn() {
        XCTAssertEqual(placement(now: at(18), bedtimeRing: at(23)), .own(at(21, 30)))
    }

    func test_windDownAfterMidnight_closeRingsOnItsOwn() {
        XCTAssertEqual(placement(now: at(18), bedtimeRing: at(0, 30, day: 16)), .own(at(21, 30)))
    }

    // MARK: - Counted under the daily cap

    func test_closeJoiningTheWindDown_isNotAMomentOfItsOwn() {
        XCTAssertFalse(CloseDayReminderEngine.ringsAlone(
            closeMinute: CloseDayReminderEngine.minute, bedtimeRing: at(22), now: at(18), calendar: stockholm
        ))
    }

    func test_closeWithLateOrNoWindDown_isAMomentOfItsOwn() {
        XCTAssertTrue(CloseDayReminderEngine.ringsAlone(
            closeMinute: CloseDayReminderEngine.minute, bedtimeRing: at(23), now: at(18), calendar: stockholm
        ))
        XCTAssertTrue(CloseDayReminderEngine.ringsAlone(
            closeMinute: CloseDayReminderEngine.minute, bedtimeRing: nil, now: at(18), calendar: stockholm
        ))
    }

    func test_capMovesToEveningMoment_ringsThere() {
        XCTAssertEqual(placement(now: at(12), cappedMinute: 19 * 60), .own(at(19)))
    }

    func test_capMovesBeforeEvening_ringsAtItsOwnTimeRatherThanNever() {
        XCTAssertEqual(placement(now: at(9), cappedMinute: 12 * 60 + 30), .own(at(21, 30)))
    }

    func test_capMovesWithALateWindDownAhead_ridesOnTheWindDown() {
        XCTAssertEqual(placement(now: at(18), bedtimeRing: at(23), cappedMinute: 20 * 60), .bedtime)
    }

    func test_closeTimePassed_isNotAMomentOfItsOwn() {
        XCTAssertFalse(CloseDayReminderEngine.ringsAlone(
            closeMinute: CloseDayReminderEngine.minute, bedtimeRing: nil, now: at(21, 45), calendar: stockholm
        ))
    }

    /// Planned when the app leaves the foreground, so a score in it would
    /// go stale before it rings.
    func test_body_namesNoScore() {
        XCTAssertEqual(CloseDayReminderEngine.body, "Close the day in 30 seconds.")
    }
}
