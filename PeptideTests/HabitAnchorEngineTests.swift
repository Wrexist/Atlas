import XCTest
@testable import Peptide

final class HabitAnchorEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    /// 2026-12-`day`; the 15th is a Tuesday, the 18th a Friday.
    private func dec(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    /// Monday to Friday 08:00 to 17:00, 15 min commute, an hour's
    /// morning, 8 h sleep, in bed by 23:00.
    private func work(bedtime: Int? = 23 * 60) -> WorkSchedule {
        var schedule = WorkSchedule.starter(updatedAt: dec(1))
        schedule.isEnabled = true
        schedule.commuteMinutes = 15
        schedule.bedtimeMinutes = bedtime
        return schedule
    }

    private func close(on day: Int, bedtime: Int) -> EveningClose {
        EveningClose(closedOn: dec(day), routineID: nil, isRestDay: true, boxBatchID: nil, bedtimeMinute: bedtime)
    }

    private func minute(_ anchor: HabitReminderAnchor, on day: Int, work: WorkSchedule?, closes: [EveningClose] = []) -> Int? {
        HabitAnchorEngine.minute(for: anchor, on: dec(day), work: work, calendar: calendar) { evening in
            closes.first { self.calendar.isDate($0.closedOn, inSameDayAs: evening) }
        }
    }

    private func floss(_ anchor: HabitReminderAnchor = .beforeBed(minutes: 30), schedule: HabitSchedule = .daily) -> Habit {
        Habit(
            name: "Floss",
            iconSymbol: "moon.zzz.fill",
            tintHex: 0x6B8AFF,
            schedule: schedule,
            reminderTime: Habit.reminderTime(hour: 20, minute: 0),
            reminderAnchor: anchor
        )
    }

    private func stretch() -> Habit {
        Habit(name: "Stretch", iconSymbol: "figure.cooldown", tintHex: 0x5BC489,
              reminderTime: Habit.reminderTime(hour: 20, minute: 0))
    }

    // MARK: - Before bed

    func test_beforeBed_nightBeforeWorkday_followsTheFullNightBedtime() {
        // Wake 06:45 for Wednesday's shift; 8 h before, down to the half hour.
        XCTAssertEqual(minute(.beforeBed(minutes: 30), on: 15, work: work()), 22 * 60)
    }

    func test_beforeBed_nightBeforeDayOff_followsTheUsualBedtime() {
        XCTAssertEqual(minute(.beforeBed(minutes: 30), on: 18, work: work()), 22 * 60 + 30)
    }

    func test_beforeBed_withoutAKnownBedtime_isUnresolved() {
        XCTAssertNil(minute(.beforeBed(minutes: 30), on: 15, work: work(bedtime: nil)))
        XCTAssertNil(minute(.beforeBed(minutes: 30), on: 15, work: nil))
    }

    func test_beforeBed_tonightsClose_winsOverThePlannedBedtime() {
        XCTAssertEqual(minute(.beforeBed(minutes: 30), on: 15, work: work(), closes: [close(on: 15, bedtime: 23 * 60 + 30)]), 23 * 60)
    }

    func test_beforeBed_afterMidnight_belongsToThatEvening() {
        let date = HabitAnchorEngine.fireDate(
            for: .beforeBed(minutes: 15), on: dec(15), work: work(), calendar: calendar
        ) { _ in self.close(on: 15, bedtime: 24 * 60 + 30) }
        XCTAssertEqual(date, dec(16, 0, 15))
    }

    // MARK: - After waking

    func test_afterWake_workday_followsTheShiftsWake() {
        // 08:00 less 15 min commute and an hour's morning is 06:45.
        XCTAssertEqual(minute(.afterWake(minutes: 15), on: 15, work: work()), 7 * 60)
    }

    func test_afterWake_dayOff_isLastNightsBedtimePlusTheSleepNeeded() {
        // In bed 23:00 Friday, 8 h of sleep.
        XCTAssertEqual(minute(.afterWake(minutes: 15), on: 19, work: work()), 7 * 60 + 15)
    }

    func test_afterWake_withoutAKnownBedtimeOrShift_isUnresolved() {
        XCTAssertNil(minute(.afterWake(minutes: 15), on: 19, work: work(bedtime: nil)))
    }

    // MARK: - After work

    func test_afterWork_addsTheCommuteHome() {
        // 17:00 end, 15 min home, then half an hour.
        XCTAssertEqual(minute(.afterWork(minutes: 30), on: 15, work: work()), 17 * 60 + 45)
    }

    func test_afterWork_dayOff_isUnresolved() {
        XCTAssertNil(minute(.afterWork(minutes: 30), on: 19, work: work()))
    }

    // MARK: - Reminder plan

    func test_anchoredHabit_plansADatedRingForEachDayOfTheWeek() {
        let planned = HabitReminderEngine.plan(habits: [floss()], entries: [], now: dec(15, 12), calendar: calendar, work: work())
        XCTAssertEqual(planned.count, 7)
        XCTAssertTrue(planned.allSatisfy { !$0.trigger.repeats })
        // Before a workday 22:00, before Saturday and Sunday 22:30.
        XCTAssertEqual(planned.map(\.fireDate), [
            dec(15, 22), dec(16, 22), dec(17, 22), dec(18, 22, 30), dec(19, 22, 30), dec(20, 22), dec(21, 22),
        ])
    }

    func test_anchoredHabit_unresolvedDay_ringsAtItsOwnTime() {
        let planned = HabitReminderEngine.plan(habits: [floss()], entries: [], now: dec(15, 12), calendar: calendar, work: nil)
        XCTAssertEqual(planned.count, 7)
        XCTAssertEqual(planned.first?.fireDate, dec(15, 20))
        XCTAssertTrue(planned.allSatisfy { self.calendar.component(.hour, from: $0.fireDate) == 20 })
    }

    func test_anchoredHabit_doneToday_skipsTonight() {
        let habit = floss()
        let done = HabitEntry(habitId: habit.id, date: dec(15, 9), calendar: calendar)
        let planned = HabitReminderEngine.plan(habits: [habit], entries: [done], now: dec(15, 12), calendar: calendar, work: work())
        XCTAssertEqual(planned.first?.fireDate, dec(16, 22))
        XCTAssertEqual(planned.count, 6)
    }

    func test_clockHabitBesideAnAnchoredOne_keepsItsRepeat() {
        let clock = stretch()
        let planned = HabitReminderEngine.plan(habits: [floss(), clock], entries: [], now: dec(15, 12), calendar: calendar, work: work())
        let own = planned.filter { $0.habit.id == clock.id }
        XCTAssertFalse(own.isEmpty)
        XCTAssertTrue(own.allSatisfy(\.trigger.repeats))
        XCTAssertEqual(own.map(\.fireDate).min(), dec(15, 20))
    }

    // MARK: - Bedtime reminder

    func test_beforeBedNearTheBedtimeReminder_ridesOnIt() {
        let habit = floss()
        let ring = dec(15, 22)
        let planned = HabitReminderEngine.plan(
            habits: [habit], entries: [], now: dec(15, 12), calendar: calendar, work: work(), bedtime: ring
        )
        XCTAssertFalse(planned.contains { $0.fireDate == ring })
        XCTAssertEqual(planned.first?.fireDate, dec(16, 22))
        let named = HabitAnchorEngine.bedtimeHabits([habit], entries: [], ring: ring, work: work(), calendar: calendar)
        XCTAssertEqual(named.map(\.id), [habit.id])
    }

    func test_beforeBedAnHourEarly_ringsOnItsOwn() {
        let habit = floss(.beforeBed(minutes: 60))
        let ring = dec(15, 22)
        let planned = HabitReminderEngine.plan(
            habits: [habit], entries: [], now: dec(15, 12), calendar: calendar, work: work(), bedtime: ring
        )
        XCTAssertEqual(planned.first?.fireDate, dec(15, 21, 30))
        XCTAssertTrue(HabitAnchorEngine.bedtimeHabits([habit], entries: [], ring: ring, work: work(), calendar: calendar).isEmpty)
    }

    func test_bedtimeReminder_leavesOutHabitsDoneToday() {
        let habit = floss()
        let done = HabitEntry(habitId: habit.id, date: dec(15, 9), calendar: calendar)
        XCTAssertTrue(HabitAnchorEngine.bedtimeHabits([habit], entries: [done], ring: dec(15, 22), work: work(), calendar: calendar).isEmpty)
    }

    @MainActor
    func test_bedtimeRingJustFired_habitItNamedDoesNotRingAgain() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: BedtimeReminderScheduler.enabledKey)
        defer { defaults.set(saved, forKey: BedtimeReminderScheduler.enabledKey) }
        defaults.set(true, forKey: BedtimeReminderScheduler.enabledKey)
        // The ring went at 22:00; the habit's own 22:10 is still ahead.
        let habit = floss(.beforeBed(minutes: 20))
        let now = dec(15, 22, 5)
        let ring = BedtimeReminderScheduler.plannedRing(work: work(), pause: nil, now: now, calendar: calendar)
        XCTAssertEqual(ring, dec(15, 22))
        let planned = HabitReminderEngine.plan(
            habits: [habit], entries: [], now: now, calendar: calendar, work: work(), bedtime: ring
        )
        XCTAssertFalse(planned.contains { $0.fireDate == dec(15, 22, 10) })
        XCTAssertEqual(planned.first?.fireDate, dec(16, 22, 10))
    }

    func test_beforeBedAfterMidnight_stillRingsJustAfterMidnight() {
        // Bed at 00:30 picked last evening; the ring at 00:15 is still ahead.
        let habit = floss(.beforeBed(minutes: 15))
        let closes = [close(on: 15, bedtime: 24 * 60 + 30)]
        let planned = HabitReminderEngine.plan(
            habits: [habit], entries: [], now: dec(16, 0, 10), calendar: calendar, work: work()
        ) { evening in closes.first { self.calendar.isDate($0.closedOn, inSameDayAs: evening) } }
        XCTAssertEqual(planned.first?.fireDate, dec(16, 0, 15))
        XCTAssertEqual(planned.count, ReminderTriggerEngine.horizonDays)
    }

    func test_bedtimeReminder_leavesOutHabitsHeldByAPause() {
        let named = HabitAnchorEngine.bedtimeHabits(
            [floss()], entries: [], ring: dec(15, 22), work: work(), calendar: calendar, heldUntil: dec(17)
        )
        XCTAssertTrue(named.isEmpty)
    }

    func test_beforeBedTonight_isHalfAnHourBeforeBedWhileAhead() {
        XCTAssertEqual(HabitAnchorEngine.beforeBedTonight(work: work(), now: dec(15, 18), calendar: calendar), dec(15, 22))
        XCTAssertNil(HabitAnchorEngine.beforeBedTonight(work: work(), now: dec(15, 22, 30), calendar: calendar))
        XCTAssertNil(HabitAnchorEngine.beforeBedTonight(work: nil, now: dec(15, 18), calendar: calendar))
    }

    func test_anchor_roundTripsThroughCoding() throws {
        let habit = floss(.afterWork(minutes: 45))
        let decoded = try JSONDecoder().decode(Habit.self, from: JSONEncoder().encode(habit))
        XCTAssertEqual(decoded.reminderAnchor, .afterWork(minutes: 45))
    }
}
