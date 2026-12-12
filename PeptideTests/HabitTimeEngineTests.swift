import XCTest
@testable import Peptide

final class HabitTimeEngineTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        c.firstWeekday = 2
        return c
    }()

    /// Monday 2026-12-14, early.
    private var now: Date { december(14, 6) }

    /// Workdays (Mon to Fri, 08:00 to 17:00) in the four weeks before `now`.
    private let workdays = [1, 2, 3, 4, 7, 8]
    /// Weekend days in the same weeks.
    private let daysOff = [5, 6, 12, 13]

    private func december(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    private func work(learns: Bool = true) -> WorkSchedule {
        var schedule = WorkSchedule.starter(updatedAt: december(1, 0))
        schedule.isEnabled = true
        schedule.learns = learns
        return schedule
    }

    private func habit(at hour: Int, _ minute: Int = 0, setAt: Date? = nil) -> Habit {
        Habit(
            name: "Read",
            iconSymbol: "book.fill",
            tintHex: 0x00FF00,
            reminderTime: Habit.reminderTime(hour: hour, minute: minute),
            reminderSetAt: setAt
        )
    }

    private func ticks(_ habit: Habit, on days: [Int], at hour: Int, _ minute: Int = 0) -> [HabitEntry] {
        days.map { day in
            HabitEntry(habitId: habit.id, date: december(day, 0), loggedAt: december(day, hour, minute), calendar: calendar)
        }
    }

    private func starts(_ habit: Habit, _ entries: [HabitEntry], schedule: WorkSchedule? = nil) -> HabitTimeEngine.Starts {
        HabitTimeEngine.starts(
            for: habit, planned: habit.reminderMinute(calendar: calendar) ?? 0,
            entries: entries, schedule: schedule ?? work(), now: now, calendar: calendar
        )
    }

    func test_usualMinute_ticksEitherSideOfMidnight_learnsMidnight() {
        let ticks = [december(1, 23, 55), december(2, 23, 55), december(4, 0, 5), december(5, 0, 5)]
        XCTAssertEqual(HabitTimeEngine.usualMinute(ticks, calendar: calendar), 0)
    }

    func test_tooFewTicks_keepsOwnTime() {
        let read = habit(at: 20)
        let result = starts(read, ticks(read, on: [5, 6, 12], at: 19, 45))
        XCTAssertEqual(result, HabitTimeEngine.Starts(workday: 20 * 60, dayOff: 20 * 60))
    }

    func test_steadyEarlierTicks_ringFifteenMinutesBefore() {
        let read = habit(at: 20)
        let result = starts(read, ticks(read, on: daysOff, at: 19, 45))
        XCTAssertEqual(result.dayOff, 19 * 60 + 30)
        XCTAssertEqual(result.workday, 20 * 60)
    }

    func test_scatteredTicks_keepOwnTime() {
        let read = habit(at: 20)
        let entries = ticks(read, on: [5], at: 8) + ticks(read, on: [6], at: 13)
            + ticks(read, on: [12], at: 19, 45) + ticks(read, on: [13], at: 22, 30)
        XCTAssertEqual(starts(read, entries).dayOff, 20 * 60)
    }

    func test_usualTimeFarFromOwn_keepsOwnTime() {
        let read = habit(at: 20)
        XCTAssertEqual(starts(read, ticks(read, on: daysOff, at: 7)).dayOff, 20 * 60)
    }

    func test_workdaysAndDaysOff_learnTheirOwnTimes() {
        let read = habit(at: 18)
        let entries = ticks(read, on: workdays, at: 18, 25) + ticks(read, on: daysOff, at: 17, 50)
        XCTAssertEqual(starts(read, entries), HabitTimeEngine.Starts(workday: 18 * 60 + 10, dayOff: 17 * 60 + 35))
    }

    func test_ticksJustAfterOwnTime_keepOwnTime() {
        let read = habit(at: 20)
        XCTAssertEqual(starts(read, ticks(read, on: daysOff, at: 20, 5)).dayOff, 20 * 60)
    }

    func test_ticksFollowingMovedRing_settleAtSilentLimit() {
        let read = habit(at: 20)
        // Rung at 19:30 and ticked just after: the ring holds there
        // instead of creeping earlier and snapping back to 20:00.
        XCTAssertEqual(starts(read, ticks(read, on: daysOff, at: 19, 33)).dayOff, 19 * 60 + 30)
    }

    func test_usualTimeAcrossMidnight_movesTheShortWay() {
        let read = habit(at: 23, 50)
        XCTAssertEqual(starts(read, ticks(read, on: daysOff, at: 0, 20)).dayOff, 0 * 60 + 5)
    }

    func test_timeSetByHandAfterTicks_keepsOwnTime() {
        let read = habit(at: 20, setAt: december(10, 12))
        XCTAssertEqual(starts(read, ticks(read, on: daysOff, at: 19, 45)).dayOff, 20 * 60)
    }

    func test_ticksAfterTimeSetByHand_count() {
        let read = habit(at: 20, setAt: december(1, 0))
        XCTAssertEqual(starts(read, ticks(read, on: daysOff, at: 19, 45)).dayOff, 19 * 60 + 30)
    }

    func test_learningOff_keepsOwnTime() {
        let read = habit(at: 20)
        XCTAssertEqual(starts(read, ticks(read, on: daysOff, at: 19, 45), schedule: work(learns: false)).dayOff, 20 * 60)
    }

    func test_keptTime_keepsOwnTime() {
        let read = habit(at: 20)
        var schedule = work()
        schedule.ignoredTimes = [LearnedTimeEngine.key(habit: read.id, workday: false)]
        XCTAssertEqual(starts(read, ticks(read, on: daysOff, at: 19, 45), schedule: schedule).dayOff, 20 * 60)
    }

    func test_plan_ringsAtLearnedTimeOnEachKindOfDay() {
        let read = habit(at: 18)
        let entries = ticks(read, on: workdays, at: 18, 25) + ticks(read, on: daysOff, at: 17, 50)
        let planned = HabitReminderEngine.plan(habits: [read], entries: entries, now: now, calendar: calendar, work: work())
        let byKey = Dictionary(planned.map { ($0.trigger.key, $0.trigger.components) }, uniquingKeysWith: { first, _ in first })
        // Calendar weekdays: 2 is Monday, 7 Saturday.
        XCTAssertEqual(byKey["w2"]?.hour, 18)
        XCTAssertEqual(byKey["w2"]?.minute, 10)
        XCTAssertEqual(byKey["w7"]?.hour, 17)
        XCTAssertEqual(byKey["w7"]?.minute, 35)
    }

    func test_plan_withoutTicks_ringsAtOwnTimeEveryDay() {
        let planned = HabitReminderEngine.plan(habits: [habit(at: 18)], entries: [], now: now, calendar: calendar, work: work())
        XCTAssertEqual(planned.count, 1)
        XCTAssertEqual(planned.first?.trigger.key, "everyday")
        XCTAssertEqual(planned.first?.fireDate, december(14, 18))
    }
}
