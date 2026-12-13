import XCTest
@testable import Peptide

final class LaterReminderEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private typealias Engine = LaterReminderEngine
    private typealias Shift = WorkSchedule.Shift

    /// 2026-10-`day` at the given time; the 19th is a Monday.
    private func october(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute)) ?? Date()
    }

    private func shift(_ start: Int, _ end: Int) -> Shift {
        Shift(start: start * 60, end: end * 60, breakStart: nil, breakMinutes: 0)
    }

    /// Monday to Friday on `shift`, switched on.
    private func weekdays(_ shift: Shift, commute: Int = 0, buffer: Int = 15) -> WorkSchedule {
        var schedule = WorkSchedule(
            isEnabled: true,
            weekly: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, shift) }),
            extraShifts: [:],
            daysOff: [],
            commuteMinutes: commute,
            updatedAt: october(1)
        )
        schedule.bufferMinutes = buffer
        return schedule
    }

    private func oneShot(at date: Date) -> ReminderTriggerEngine.Trigger {
        ReminderTriggerEngine.Trigger(
            key: "w\(calendar.component(.weekday, from: date))",
            components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date),
            repeats: false,
            nextFireDate: date
        )
    }

    private func weekly(at date: Date) -> ReminderTriggerEngine.Trigger {
        ReminderTriggerEngine.Trigger(
            key: "w\(calendar.component(.weekday, from: date))",
            components: calendar.dateComponents([.weekday, .hour, .minute], from: date),
            repeats: true,
            nextFireDate: date
        )
    }

    // MARK: - In 1 h

    func test_inAnHour_ringsAnHourLater() {
        let now = october(19, 12, 10)
        XCTAssertEqual(Engine.fireDate(for: .inAnHour, now: now, schedule: weekdays(shift(8, 17)), calendar: calendar), october(19, 13, 10))
    }

    // MARK: - After work

    func test_afterWork_atWork_homeAfterCommuteAndBuffer() {
        let schedule = weekdays(shift(8, 17), commute: 30, buffer: 15)
        XCTAssertEqual(Engine.afterWork(from: october(19, 12), schedule: schedule, calendar: calendar), october(19, 17, 45))
    }

    func test_afterWork_beforeTheShiftStarts_stillThatShiftsEnd() {
        let schedule = weekdays(shift(8, 17), commute: 30, buffer: 15)
        XCTAssertEqual(Engine.afterWork(from: october(19, 6, 30), schedule: schedule, calendar: calendar), october(19, 17, 45))
    }

    func test_afterWork_zeroBuffer_homeRightAfterCommute() {
        let schedule = weekdays(shift(8, 17), commute: 15, buffer: 0)
        XCTAssertEqual(Engine.afterWork(from: october(19, 12), schedule: schedule, calendar: calendar), october(19, 17, 15))
    }

    func test_afterWork_shiftAlreadyOver_isNil_andFallsBackToAnHour() {
        let schedule = weekdays(shift(8, 17), commute: 30)
        let now = october(19, 19)
        XCTAssertNil(Engine.afterWork(from: now, schedule: schedule, calendar: calendar))
        XCTAssertEqual(Engine.fireDate(for: .afterWork, now: now, schedule: schedule, calendar: calendar), october(19, 20))
    }

    func test_afterWork_weekendDayOff_isNil() {
        XCTAssertNil(Engine.afterWork(from: october(24, 12), schedule: weekdays(shift(8, 17)), calendar: calendar))
    }

    func test_afterWork_singleDayOff_isNil() {
        var schedule = weekdays(shift(8, 17))
        schedule.daysOff = [DayKey.dashed(october(20), calendar: calendar)]
        XCTAssertNil(Engine.afterWork(from: october(20, 12), schedule: schedule, calendar: calendar))
    }

    func test_afterWork_scheduleSwitchedOff_isNil() {
        var schedule = weekdays(shift(8, 17))
        schedule.isEnabled = false
        XCTAssertNil(Engine.afterWork(from: october(19, 12), schedule: schedule, calendar: calendar))
        XCTAssertNil(Engine.afterWork(from: october(19, 12), schedule: nil, calendar: calendar))
    }

    func test_afterWork_morningAfterANightShift_homeThatMorning() {
        // Monday night 22-06 runs into Tuesday morning.
        let schedule = weekdays(shift(22, 6), commute: 30, buffer: 15)
        XCTAssertEqual(Engine.afterWork(from: october(20, 5), schedule: schedule, calendar: calendar), october(20, 6, 45))
    }

    func test_afterWork_nightShiftEndingTomorrow_isNil() {
        // Monday evening before Monday's 22-06 shift: home is Tuesday.
        let schedule = weekdays(shift(22, 6), commute: 30)
        XCTAssertNil(Engine.afterWork(from: october(19, 20), schedule: schedule, calendar: calendar))
        XCTAssertNil(Engine.afterWork(from: october(19, 23), schedule: schedule, calendar: calendar))
    }

    // MARK: - Offering it

    func test_offersAfterWork_oneShotOnAWorkday_beforeTheEnd() {
        let schedule = weekdays(shift(8, 17))
        XCTAssertTrue(Engine.offersAfterWork(for: oneShot(at: october(19, 12)), schedule: schedule, calendar: calendar))
        XCTAssertFalse(Engine.offersAfterWork(for: oneShot(at: october(19, 18)), schedule: schedule, calendar: calendar))
        XCTAssertFalse(Engine.offersAfterWork(for: oneShot(at: october(24, 12)), schedule: schedule, calendar: calendar))
    }

    func test_offersAfterWork_weeklyRepeatOnAWorkday_offers() {
        XCTAssertTrue(Engine.offersAfterWork(for: weekly(at: october(19, 12)), schedule: weekdays(shift(8, 17)), calendar: calendar))
    }

    func test_offersAfterWork_weeklyRepeatWhoseNextDayIsOff_doesNotOffer() {
        var schedule = weekdays(shift(8, 17))
        schedule.daysOff = [DayKey.dashed(october(19), calendar: calendar)]
        XCTAssertFalse(Engine.offersAfterWork(for: weekly(at: october(19, 12)), schedule: schedule, calendar: calendar))
    }

    func test_offersAfterWork_weeklyRepeatOnAUsualDayOff_doesNotOfferForAnExtraShift() {
        // An extra Saturday shift is not every Saturday.
        var schedule = weekdays(shift(8, 17))
        schedule.extraShifts = [DayKey.dashed(october(24), calendar: calendar): shift(8, 17)]
        XCTAssertFalse(Engine.offersAfterWork(for: weekly(at: october(24, 12)), schedule: schedule, calendar: calendar))
        XCTAssertTrue(Engine.offersAfterWork(for: oneShot(at: october(24, 12)), schedule: schedule, calendar: calendar))
    }

    func test_offersAfterWork_everyDayRepeat_neverOffers() {
        let everyDay = ReminderTriggerEngine.Trigger(
            key: "everyday", components: DateComponents(hour: 12, minute: 0), repeats: true, nextFireDate: october(19, 12)
        )
        XCTAssertFalse(Engine.offersAfterWork(for: everyDay, schedule: weekdays(shift(8, 17)), calendar: calendar))
    }

    // MARK: - Identifiers

    func test_requestID_isStable_whenPutOffAgain() {
        let first = Engine.requestID(puttingOff: "daily-lunch-w2")
        XCTAssertTrue(Engine.isPutOff(first))
        XCTAssertTrue(first.hasPrefix(NotificationService.snoozeIDPrefix))
        XCTAssertEqual(Engine.requestID(puttingOff: first), first)
        XCTAssertEqual(Engine.originalID(of: first), "daily-lunch-w2")
        XCTAssertFalse(Engine.isPutOff("daily-lunch-w2"))
    }
}
