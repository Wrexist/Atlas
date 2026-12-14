import XCTest
@testable import Peptide

final class BedtimeReminderEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    /// 2026-12-`day`; the 15th is a Tuesday, the 18th a Friday.
    private func dec(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    /// Monday to Friday 08:00, 15 min commute, an hour's morning, 8 h sleep.
    private func work(bedtime: Int? = 23 * 60, enabled: Bool = true) -> WorkSchedule {
        var schedule = WorkSchedule.starter(updatedAt: dec(1))
        schedule.isEnabled = enabled
        schedule.commuteMinutes = 15
        schedule.bedtimeMinutes = bedtime
        return schedule
    }

    private func close(on day: Int, bedtime: Int, acknowledged: Bool = false) -> EveningClose {
        var close = EveningClose(closedOn: dec(day), routineID: nil, isRestDay: true, boxBatchID: nil, bedtimeMinute: bedtime)
        close.bedtimeAcknowledged = acknowledged
        return close
    }

    private func plan(now: Date, work: WorkSchedule?, closes: [EveningClose] = []) -> BedtimeReminderEngine.Plan? {
        BedtimeReminderEngine.plan(now: now, work: work, calendar: calendar) { evening in
            closes.first { self.calendar.isDate($0.closedOn, inSameDayAs: evening) }
        }
    }

    // MARK: - Without a close

    func test_setBedtimeBeforeWorkday_ringsForAFullNightAndNamesTheWake() {
        // Wake 06:45 (08:00 less commute and morning); 8 h before is 22:45,
        // drawn down to the half hour.
        let result = plan(now: dec(15, 18), work: work())
        XCTAssertEqual(result?.bed, dec(15, 22, 30))
        XCTAssertEqual(result?.fireDate, dec(15, 22))
        XCTAssertEqual(result?.wake, dec(16, 6, 45))
    }

    func test_setBedtimeBeforeDayOff_ringsAtTheUsualBedtimeWithoutAWake() {
        let result = plan(now: dec(18, 18), work: work())
        XCTAssertEqual(result?.bed, dec(18, 23))
        XCTAssertEqual(result?.fireDate, dec(18, 22, 30))
        XCTAssertNil(result?.wake)
    }

    func test_noSetOrLearnedBedtime_ringsNothing() {
        XCTAssertNil(plan(now: dec(15, 18), work: work(bedtime: nil)))
    }

    func test_workSwitchedOff_ringsNothing() {
        XCTAssertNil(plan(now: dec(15, 18), work: work(enabled: false)))
    }

    func test_noWorkSchedule_ringsNothing() {
        XCTAssertNil(plan(now: dec(15, 18), work: nil))
    }

    func test_reminderTimePassed_ringsNothing() {
        XCTAssertNil(plan(now: dec(15, 22, 10), work: work()))
    }

    // MARK: - With a close

    func test_tonightsClose_winsOverThePlannedBedtime() {
        let result = plan(now: dec(15, 20), work: work(), closes: [close(on: 15, bedtime: 23 * 60 + 30)])
        XCTAssertEqual(result?.fireDate, dec(15, 23))
    }

    func test_closeAcknowledged_ringsNothingTonight() {
        let closes = [close(on: 15, bedtime: 23 * 60, acknowledged: true)]
        XCTAssertNil(plan(now: dec(15, 20), work: work(), closes: closes))
    }

    func test_lastNightsCloseAfterMidnight_stillRingsAfterMidnight() {
        let result = plan(now: dec(16, 0, 5), work: nil, closes: [close(on: 15, bedtime: 24 * 60 + 45)])
        XCTAssertEqual(result?.fireDate, dec(16, 0, 15))
    }

    // MARK: - Sleep

    func test_sleepMinutes_bedToWake_countsTheNight() {
        XCTAssertEqual(BedtimeReminderEngine.sleepMinutes(from: dec(15, 22, 30), to: dec(16, 6, 45)), 8 * 60 + 15)
    }

    func test_sleepMinutes_withoutWake_isNil() {
        XCTAssertNil(BedtimeReminderEngine.sleepMinutes(from: dec(15, 22, 30), to: nil))
    }

    func test_sleepMinutes_wakeForAnEveningShift_isNil() {
        XCTAssertNil(BedtimeReminderEngine.sleepMinutes(from: dec(15, 22, 30), to: dec(16, 14)))
    }

    func test_isStaleDelivery_lastNightsReminderAtLunch_isStale() {
        XCTAssertTrue(BedtimeReminderScheduler.isStaleDelivery(deliveredAt: dec(14, 22), now: dec(15, 12)))
        XCTAssertFalse(BedtimeReminderScheduler.isStaleDelivery(deliveredAt: dec(14, 22), now: dec(14, 22, 30)))
    }

    // MARK: - Late shift tonight

    func test_eveningShiftTonight_bedtimeNeverBeforeHomePlusHalfAnHour() {
        var schedule = work()
        // Tuesday 14:00 to 22:00: home 22:15. A full night before
        // Wednesday's 08:00 would ask for bed at 22:30.
        schedule.weekly[3] = WorkSchedule.Shift(start: 14 * 60, end: 22 * 60, breakStart: nil, breakMinutes: 0)
        XCTAssertEqual(BedtimeReminderEngine.plannedBedtime(work: schedule, evening: dec(15), calendar: calendar), 22 * 60 + 45)
    }

    func test_shiftPastMidnightTonight_bedtimeIsAfterMidnight() {
        var schedule = work()
        // Tuesday 16:00 to 00:30: home 00:45, so bed at 01:15.
        schedule.weekly[3] = WorkSchedule.Shift(start: 16 * 60, end: 30, breakStart: nil, breakMinutes: 0)
        XCTAssertEqual(BedtimeReminderEngine.plannedBedtime(work: schedule, evening: dec(15), calendar: calendar), 25 * 60 + 15)
        let ring = plan(now: dec(15, 20), work: schedule)
        XCTAssertEqual(ring?.bed, dec(16, 1, 15))
        XCTAssertEqual(ring?.fireDate, dec(16, 0, 45))
    }

    func test_bedtimeNotPlannedAroundWork_noClamp() {
        var schedule = work()
        schedule.weekly[3] = WorkSchedule.Shift(start: 14 * 60, end: 22 * 60 + 30, breakStart: nil, breakMinutes: 0)
        schedule.adapts.remove(.bedtime)
        XCTAssertNil(BedtimeReminderEngine.plannedBedtime(work: schedule, evening: dec(15), calendar: calendar))
    }
}
