import XCTest
@testable import Peptide

/// "Not today", the 2-minute version and the evening's open habits: a
/// day let go is neutral for its habit, as a paused day is, and the short
/// version counts as done.
final class HabitForgivingTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        c.firstWeekday = 2
        return c
    }()

    /// Wednesday 2026-10-21 at noon.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 21, hour: 12)) ?? Date()
    }

    private func day(_ back: Int) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: -back, to: now) ?? now)
    }

    private func makeHabit(
        name: String = "Stretch",
        schedule: HabitSchedule = .daily,
        target: Int? = nil,
        reminderTime: Date? = nil
    ) -> Habit {
        Habit(
            name: name, iconSymbol: "figure.cooldown", tintHex: 0x5BC489,
            schedule: schedule, targetValue: target, reminderTime: reminderTime,
            createdAt: .distantPast
        )
    }

    private func done(_ habit: Habit, _ back: Int, short: Bool? = nil) -> HabitEntry {
        let value = habit.targetValue ?? 1
        return HabitEntry(habitId: habit.id, date: day(back), value: value, target: value, short: short, calendar: calendar)
    }

    private func skipped(_ habit: Habit, _ back: Int) -> HabitEntry {
        HabitEntry(habitId: habit.id, date: day(back), value: 0, skipped: true, calendar: calendar)
    }

    private func summary(_ habit: Habit, _ entries: [HabitEntry]) -> HabitsService.Summary {
        HabitsService.summary(for: habit, entries: entries, on: now, calendar: calendar)
    }

    // MARK: - Streak

    func test_skippedDay_keepsStreak() {
        let habit = makeHabit()
        let entries = [done(habit, 3), done(habit, 2), skipped(habit, 1), done(habit, 0)]

        let result = summary(habit, entries)

        XCTAssertEqual(result.currentStreak, 3)
        XCTAssertEqual(result.bestStreak, 3)
        XCTAssertEqual(result.totalCompletedDays, 3)
    }

    func test_unskippedMissedDay_stillBreaksStreak() {
        let habit = makeHabit()
        let entries = [done(habit, 3), done(habit, 2), done(habit, 0)]

        XCTAssertEqual(summary(habit, entries).currentStreak, 1)
    }

    func test_skippedToday_isHandledAndNotDue() {
        let habit = makeHabit()
        let result = summary(habit, [done(habit, 1), skipped(habit, 0)])

        XCTAssertTrue(result.isSkippedToday)
        XCTAssertFalse(result.isDueToday)
        XCTAssertFalse(result.isCompletedToday)
        XCTAssertEqual(result.currentStreak, 1)
    }

    func test_skippedYesterday_isNotAtRisk() {
        let habit = makeHabit()
        let entries = [done(habit, 4), done(habit, 3), done(habit, 2), skipped(habit, 1)]

        let atRisk = HabitsService.streakAtRiskHabits(
            habits: [habit], entries: entries, frozenDayKeys: [], on: now, calendar: calendar
        )

        XCTAssertTrue(atRisk.isEmpty)
    }

    func test_missedYesterday_isBackOnTrackOnlyWithoutSkip() {
        let habit = makeHabit()

        XCTAssertTrue(summary(habit, [done(habit, 2)]).missedYesterday)
        XCTAssertFalse(summary(habit, [done(habit, 2), skipped(habit, 1)]).missedYesterday)
        XCTAssertFalse(summary(habit, [done(habit, 1)]).missedYesterday)
    }

    // MARK: - One skip a week

    func test_secondSkipWithinSevenDays_isRefused() {
        let habit = makeHabit()
        let entries = [skipped(habit, 3)]

        XCTAssertFalse(HabitSkipEngine.canSkip(habit, entries: entries, on: now, calendar: calendar))
    }

    func test_skipSevenDaysAgo_freesTodaysSkip() {
        let habit = makeHabit()

        XCTAssertFalse(HabitSkipEngine.canSkip(habit, entries: [skipped(habit, 6)], on: now, calendar: calendar))
        XCTAssertTrue(HabitSkipEngine.canSkip(habit, entries: [skipped(habit, 7)], on: now, calendar: calendar))
    }

    func test_doneOrWeeklyOrRestDay_cannotBeSkipped() {
        let daily = makeHabit()
        let weekly = makeHabit(schedule: .timesPerWeek(3))
        let weekend = makeHabit(schedule: .weekdays([.saturday, .sunday]))

        XCTAssertFalse(HabitSkipEngine.canSkip(daily, entries: [done(daily, 0)], on: now, calendar: calendar))
        XCTAssertFalse(HabitSkipEngine.canSkip(weekly, entries: [], on: now, calendar: calendar))
        XCTAssertFalse(HabitSkipEngine.canSkip(weekend, entries: [], on: now, calendar: calendar))
    }

    // MARK: - Consistency

    func test_skippedDay_leftOutOfCompletionRate() {
        let habit = makeHabit()
        let entries = (0..<7).map { $0 == 3 ? skipped(habit, 3) : done(habit, $0) }

        let rate = HabitsService.completionRate(
            habits: [habit], entries: entries, days: 7, endingOn: now, calendar: calendar
        )

        XCTAssertEqual(rate, 1.0)
    }

    func test_skippedDay_keepsPerfectWeek() {
        let habit = makeHabit()
        let entries = (0..<7).map { $0 == 2 ? skipped(habit, 2) : done(habit, $0) }

        XCTAssertTrue(HabitsService.isPerfectWeek(habits: [habit], entries: entries, endingOn: now, calendar: calendar))
    }

    func test_skippedDay_isOffInHeatmap() {
        let habit = makeHabit()
        let days = HabitsService.heatmap(
            for: habit, entries: [skipped(habit, 1)], endDate: day(1), dayCount: 1, calendar: calendar
        )

        XCTAssertEqual(days.map { $0.status }, [.notDue])
    }

    // MARK: - 2-minute version

    func test_shortVersion_countsAsDone() {
        let water = makeHabit(name: "Water", target: 8)
        let entries = [done(water, 1), done(water, 0, short: true)]

        let result = summary(water, entries)

        XCTAssertTrue(result.isCompletedToday)
        XCTAssertTrue(result.isShortToday)
        XCTAssertEqual(result.currentStreak, 2)
    }

    func test_shortVersion_hasItsOwnHeatmapMark() {
        let habit = makeHabit()
        let days = HabitsService.heatmap(
            for: habit, entries: [done(habit, 1), done(habit, 0, short: true)],
            endDate: now, dayCount: 2, calendar: calendar
        )

        XCTAssertEqual(days.map { $0.status }, [.completed, .short])
    }

    // MARK: - Reminders

    func test_reminder_notRungOnSkippedDay() {
        let reminderAt = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: now) ?? now
        let habit = makeHabit(reminderTime: reminderAt)
        let morning = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: now) ?? now

        let planned = HabitReminderEngine.plan(
            habits: [habit], entries: [skipped(habit, 0)], now: morning, calendar: calendar
        )
        let dates = planned.map(\.trigger).fireDates(after: morning, days: 3, calendar: calendar)

        XCTAssertFalse(dates.contains { calendar.isDate($0, inSameDayAs: now) })
        XCTAssertFalse(dates.isEmpty, "Only today's ring goes; tomorrow still rings")
        XCTAssertTrue(HabitReminderEngine.isDone(habit, on: now, entries: [skipped(habit, 0)], calendar: calendar))
    }

    // MARK: - Close the day

    func test_closeDay_listsUndoneDueHabitsOnly() {
        let doneHabit = makeHabit(name: "Done")
        let open = makeHabit(name: "Open")
        let letGo = makeHabit(name: "Let go")
        let weekly = makeHabit(name: "Weekly", schedule: .timesPerWeek(3))
        let restDay = makeHabit(name: "Weekend", schedule: .weekdays([.saturday, .sunday]))
        let entries = [done(doneHabit, 0), skipped(letGo, 0)]

        let listed = HabitSkipEngine.openAtClose(
            habits: [doneHabit, open, letGo, weekly, restDay], entries: entries, on: now, calendar: calendar
        )

        XCTAssertEqual(listed.map(\.name), ["Open"])
    }

    func test_closeDay_pausedDay_listsNothing() {
        let open = makeHabit()
        let key = StreakFreezeService.dayKey(for: now, calendar: calendar)

        let listed = HabitSkipEngine.openAtClose(
            habits: [open], entries: [], pausedDayKeys: [key], on: now, calendar: calendar
        )

        XCTAssertTrue(listed.isEmpty)
    }

    func test_closeDay_listsAtMostFour() {
        let habits = (0..<6).map { makeHabit(name: "Habit \($0)") }

        let listed = HabitSkipEngine.openAtClose(habits: habits, entries: [], on: now, calendar: calendar)

        XCTAssertEqual(listed.count, HabitSkipEngine.closeDayLimit)
    }

    // MARK: - Older data

    func test_entryFromOlderBuild_decodesWithoutNewFields() throws {
        let json = """
        {"id":"\(UUID().uuidString)","habitId":"\(UUID().uuidString)","date":0,"value":1}
        """
        let entry = try JSONDecoder().decode(HabitEntry.self, from: Data(json.utf8))

        XCTAssertNil(entry.skipped)
        XCTAssertNil(entry.short)
        XCTAssertFalse(entry.isSkipped)
    }
}
