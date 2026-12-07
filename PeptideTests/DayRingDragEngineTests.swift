import XCTest
@testable import Peptide

final class DayRingDragEngineTests: XCTestCase {

    private typealias Shift = WorkSchedule.Shift
    private typealias Drag = DayRingDragEngine

    private func minutes(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

    private func day(_ today: Shift?, yesterday: Shift? = nil) -> DayRingEngine.Day {
        DayRingEngine.day(today: today, yesterday: yesterday, commute: 0, bedtime: minutes(23), sleep: minutes(8), morning: 60)
    }

    func test_minute_quarterTurn_isSixInTheMorning() {
        XCTAssertEqual(Drag.minute(turns: 0.25, step: 15), minutes(6))
    }

    func test_minute_snapsToStep() {
        // 7:08 rounds to 7:15 in quarters and to 7:00 in half hours.
        let turns = Double(minutes(7, 8)) / 1440
        XCTAssertEqual(Drag.minute(turns: turns, step: 15), minutes(7, 15))
        XCTAssertEqual(Drag.minute(turns: turns, step: 30), minutes(7))
    }

    func test_minute_justBeforeMidnight_wrapsToMidnight() {
        XCTAssertEqual(Drag.minute(turns: 0.999, step: 15), 0)
    }

    func test_minute_negativeTurns_readAsTheSameClock() {
        XCTAssertEqual(Drag.minute(turns: -0.25, step: 15), minutes(18))
    }

    func test_handles_dayShift_offersAllFour() {
        let handles = Drag.handles(in: day(Shift(start: minutes(8), end: minutes(17), breakStart: nil, breakMinutes: 30)))
        XCTAssertEqual(handles[.workStart], minutes(8))
        XCTAssertEqual(handles[.workEnd], minutes(17))
        XCTAssertEqual(handles[.bedtime], minutes(23))
        XCTAssertNotNil(handles[.wake])
    }

    func test_handles_dayOff_offersOnlySleep() {
        XCTAssertEqual(Set(Drag.handles(in: day(nil)).keys), [.bedtime, .wake])
    }

    func test_handles_afterNightShift_hidesSleep() {
        let night = Shift(start: minutes(22), end: minutes(6), breakStart: nil, breakMinutes: 30)
        XCTAssertNil(Drag.handles(in: day(nil, yesterday: night))[.bedtime])
    }

    func test_handles_nightShift_hidesWork() {
        let night = Shift(start: minutes(22), end: minutes(6), breakStart: nil, breakMinutes: 30)
        XCTAssertNil(Drag.handles(in: day(night))[.workEnd])
    }

    func test_bedtime_afterMidnight_isStoredPastMidnight() {
        XCTAssertEqual(Drag.bedtime(at: minutes(0, 30)), minutes(24, 30))
    }

    func test_bedtime_outsideRange_isClamped() {
        XCTAssertEqual(Drag.bedtime(at: minutes(19)), minutes(21))
        XCTAssertEqual(Drag.bedtime(at: minutes(3)), minutes(24, 30))
    }

    func test_sleep_wakeAcrossMidnight_measuresTheNight() {
        XCTAssertEqual(Drag.sleep(wakingAt: minutes(6, 30), bedtime: minutes(23)), minutes(7, 30))
    }

    func test_sleep_outsideRange_isClamped() {
        XCTAssertEqual(Drag.sleep(wakingAt: minutes(4), bedtime: minutes(23)), WorkSchedule.sleepChoices.first)
        XCTAssertEqual(Drag.sleep(wakingAt: minutes(11), bedtime: minutes(23)), WorkSchedule.sleepChoices.last)
    }

    func test_moving_start_keepsAnHourOfWork() {
        let shift = Shift(start: minutes(8), end: minutes(17), breakStart: minutes(12), breakMinutes: 30)
        XCTAssertEqual(Drag.moving(shift, .workStart, to: minutes(16, 45)).start, minutes(16))
    }

    func test_moving_endToMidnight_staysInTheDay() {
        let shift = Shift(start: minutes(14), end: minutes(22), breakStart: minutes(18), breakMinutes: 30)
        let moved = Drag.moving(shift, .workEnd, to: 0)
        XCTAssertFalse(moved.isOvernight)
        XCTAssertEqual(moved.end, minutes(23, 45))
    }

    func test_moving_breakOutsideShift_movesToTheMiddle() {
        let shift = Shift(start: minutes(8), end: minutes(17), breakStart: minutes(12), breakMinutes: 30)
        let moved = Drag.moving(shift, .workEnd, to: minutes(11))
        XCTAssertEqual(moved.breakStart, minutes(9, 15))
    }

    func test_moving_breakStillInside_staysPut() {
        let shift = Shift(start: minutes(8), end: minutes(17), breakStart: minutes(12), breakMinutes: 30)
        XCTAssertEqual(Drag.moving(shift, .workStart, to: minutes(7)).breakStart, minutes(12))
    }
}
