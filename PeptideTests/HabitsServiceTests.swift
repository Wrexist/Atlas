import XCTest
@testable import Peptide

/// Pins the streak math + heatmap reshape behaviour on
/// `HabitsService`. The service is pure-functional so tests construct
/// fixture habits + entry arrays and assert on the derived values.
@MainActor
final class HabitsServiceTests: XCTestCase {

    private let calendar = Calendar.current

    private func day(_ offset: Int, from base: Date = Date()) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: -offset, to: base) ?? base)
    }

    /// Created long ago by default, so days in a test window are never
    /// before the habit existed.
    private func makeHabit(
        target: Int? = nil,
        schedule: HabitSchedule = .daily,
        createdAt: Date = .distantPast
    ) -> Habit {
        Habit(
            id: UUID(),
            name: "Test",
            iconSymbol: "checkmark.circle.fill",
            tintHex: 0x5BC489,
            schedule: schedule,
            targetValue: target,
            createdAt: createdAt
        )
    }

    // MARK: - Boolean habit streaks

    func test_currentStreak_zero_whenNoEntries() {
        let habit = makeHabit()
        let summary = HabitsService.summary(for: habit, entries: [])
        XCTAssertEqual(summary.currentStreak, 0)
        XCTAssertEqual(summary.bestStreak, 0)
        XCTAssertEqual(summary.totalCompletedDays, 0)
    }

    func test_currentStreak_threeConsecutiveDays_endingToday() {
        let habit = makeHabit()
        let entries = [
            HabitEntry(habitId: habit.id, date: day(0)),
            HabitEntry(habitId: habit.id, date: day(1)),
            HabitEntry(habitId: habit.id, date: day(2)),
        ]
        let summary = HabitsService.summary(for: habit, entries: entries)
        XCTAssertEqual(summary.currentStreak, 3)
    }

    func test_currentStreak_unloggedToday_doesNotBreakStreak() {
        // A user opens the app at 09:00 with yesterday & before logged.
        // Today is not yet logged but shouldn't reset their streak.
        let habit = makeHabit()
        let entries = [
            HabitEntry(habitId: habit.id, date: day(1)),
            HabitEntry(habitId: habit.id, date: day(2)),
            HabitEntry(habitId: habit.id, date: day(3)),
        ]
        let summary = HabitsService.summary(for: habit, entries: entries)
        XCTAssertEqual(summary.currentStreak, 3)
    }

    func test_currentStreak_gapBreaksStreak() {
        let habit = makeHabit()
        let entries = [
            HabitEntry(habitId: habit.id, date: day(0)),
            HabitEntry(habitId: habit.id, date: day(1)),
            // day 2 missing
            HabitEntry(habitId: habit.id, date: day(3)),
        ]
        let summary = HabitsService.summary(for: habit, entries: entries)
        XCTAssertEqual(summary.currentStreak, 2)
    }

    func test_bestStreak_picksTheLongestRun() {
        let habit = makeHabit()
        let entries = [
            HabitEntry(habitId: habit.id, date: day(10)),
            HabitEntry(habitId: habit.id, date: day(9)),
            HabitEntry(habitId: habit.id, date: day(8)),
            HabitEntry(habitId: habit.id, date: day(7)),
            HabitEntry(habitId: habit.id, date: day(6)),
            // gap
            HabitEntry(habitId: habit.id, date: day(2)),
            HabitEntry(habitId: habit.id, date: day(1)),
            HabitEntry(habitId: habit.id, date: day(0)),
        ]
        let summary = HabitsService.summary(for: habit, entries: entries)
        XCTAssertEqual(summary.bestStreak, 5)
        XCTAssertEqual(summary.currentStreak, 3)
    }

    // MARK: - Countable habits

    func test_countableHabit_belowTarget_doesNotCountAsCompleted() {
        let habit = makeHabit(target: 8)
        let entries = [
            HabitEntry(habitId: habit.id, date: day(0), value: 5),
        ]
        let summary = HabitsService.summary(for: habit, entries: entries)
        XCTAssertFalse(summary.isCompletedToday)
        XCTAssertEqual(summary.todayValue, 5)
        XCTAssertEqual(summary.todayProgress, 5.0 / 8.0, accuracy: 0.001)
    }

    func test_countableHabit_atTarget_countsAsCompleted() {
        let habit = makeHabit(target: 8)
        let entries = [
            HabitEntry(habitId: habit.id, date: day(0), value: 8),
        ]
        let summary = HabitsService.summary(for: habit, entries: entries)
        XCTAssertTrue(summary.isCompletedToday)
        XCTAssertEqual(summary.todayProgress, 1.0)
    }

    func test_countableHabit_overTarget_clampsProgressToOne() {
        let habit = makeHabit(target: 8)
        let entries = [
            HabitEntry(habitId: habit.id, date: day(0), value: 15),
        ]
        let summary = HabitsService.summary(for: habit, entries: entries)
        XCTAssertEqual(summary.todayProgress, 1.0)
    }

    // MARK: - Heatmap

    func test_heatmap_returnsDayCountTuples() {
        let habit = makeHabit()
        let entries = [
            HabitEntry(habitId: habit.id, date: day(0)),
            HabitEntry(habitId: habit.id, date: day(5)),
        ]
        let days = HabitsService.heatmap(for: habit, entries: entries, dayCount: 30)
        XCTAssertEqual(days.count, 30)
        // Last entry is today
        XCTAssertTrue(calendar.isDate(days.last!.date, inSameDayAs: Date()))
        // Today is completed
        if case .completed = days.last!.status { } else {
            XCTFail("Expected today to be completed")
        }
    }

    func test_heatmapColumns_padsFirstColumnToSevenRows() {
        let habit = makeHabit()
        let days = HabitsService.heatmap(for: habit, entries: [], dayCount: 30)
        let columns = HabitsService.heatmapColumns(from: days)
        XCTAssertGreaterThan(columns.count, 0)
        for column in columns {
            XCTAssertEqual(column.count, 7, "Every column should be padded to 7 rows")
        }
    }

    // MARK: - bestStreak across rest days (regression — audit H1)

    func test_bestStreak_skipsRestDays_forWeekdaySchedule() {
        // M/W/F schedule, perfect six-completion run across two weeks
        // should report best = 6, not 1 (the old impl required day
        // gaps of exactly 1). October 5, 12 are Mondays.
        let habit = makeHabit(
            schedule: .weekdays(Set([.monday, .wednesday, .friday]))
        )
        let entries = [5, 7, 9, 12, 14, 16].map {
            HabitEntry(habitId: habit.id, date: october($0), value: 1, calendar: mondayFirstUTC)
        }
        let summary = HabitsService.summary(for: habit, entries: entries, on: october(16), calendar: mondayFirstUTC)
        XCTAssertEqual(summary.bestStreak, 6,
                       "bestStreak should walk across rest days for weekday-scheduled habits")
    }

    func test_bestStreak_zero_whenNoCompletions() {
        let habit = makeHabit(schedule: .weekdays(Set([.monday])))
        let summary = HabitsService.summary(for: habit, entries: [])
        XCTAssertEqual(summary.bestStreak, 0)
    }

    // MARK: - Countable habit streak (audit H4)

    func test_countableHabit_streak_onlyCountsTargetHitDays() {
        let habit = makeHabit(target: 8)
        let entries = [
            HabitEntry(habitId: habit.id, date: day(2), value: 8),  // hit
            HabitEntry(habitId: habit.id, date: day(1), value: 5),  // partial
            HabitEntry(habitId: habit.id, date: day(0), value: 8),  // hit
        ]
        let summary = HabitsService.summary(for: habit, entries: entries)
        // Day 1's partial doesn't count as a completion, so the
        // current streak from "today's hit" walks back, finds
        // yesterday wasn't a hit, and stops at 1.
        XCTAssertEqual(summary.currentStreak, 1)
        XCTAssertEqual(summary.totalCompletedDays, 2)
    }

    // MARK: - Duplicate-entry dedup (audit L9)

    func test_totalCompletedDays_dedupesDuplicates() {
        // Simulate a CloudKit race where two devices wrote the
        // same day's completion. The total should count once.
        let habit = makeHabit()
        let entries = [
            HabitEntry(habitId: habit.id, date: day(0), value: 1),
            HabitEntry(habitId: habit.id, date: day(0), value: 1),
        ]
        let summary = HabitsService.summary(for: habit, entries: entries)
        XCTAssertEqual(summary.totalCompletedDays, 1)
    }

    // MARK: - Heatmap dedup (audit L2)

    func test_heatmap_takesMaxValuePerDay_onDuplicateEntries() {
        let habit = makeHabit(target: 8)
        // Two entries for today — one above target, one below.
        let entries = [
            HabitEntry(habitId: habit.id, date: day(0), value: 3),
            HabitEntry(habitId: habit.id, date: day(0), value: 8),
        ]
        let days = HabitsService.heatmap(for: habit, entries: entries, dayCount: 5)
        guard case .completed = days.last!.status else {
            XCTFail("Expected today to be completed via max-value dedup")
            return
        }
    }

    // MARK: - Empty input

    func test_heatmap_emptyEntries_marksAllDaysAsDue() {
        let habit = makeHabit()
        let days = HabitsService.heatmap(for: habit, entries: [], dayCount: 5)
        XCTAssertEqual(days.count, 5)
        for entry in days {
            if case .due = entry.status { } else {
                XCTFail("Expected all days to render .due for an empty entry list, got \(entry.status)")
            }
        }
    }

    // MARK: - Schedule due-date math

    func test_dailySchedule_isAlwaysDue() {
        let schedule: HabitSchedule = .daily
        XCTAssertTrue(schedule.isDue(on: Date()))
        XCTAssertTrue(schedule.isDue(on: Date().addingTimeInterval(60 * 60 * 24 * 7)))
    }

    func test_weekdaySchedule_isDueOnlyOnConfiguredDays() {
        // Pin a Monday for the test (Jan 6 2025 is a Monday).
        let monday = DateComponents(calendar: .current, year: 2025, month: 1, day: 6).date!
        let tuesday = calendar.date(byAdding: .day, value: 1, to: monday)!
        let schedule = HabitSchedule.weekdays(Set([.monday, .wednesday, .friday]))
        XCTAssertTrue(schedule.isDue(on: monday))
        XCTAssertFalse(schedule.isDue(on: tuesday))
    }

    func test_timesPerWeekSchedule_isAlwaysDue() {
        // The weekly count is enforced at the engagement layer, not
        // the per-day due check.
        let schedule = HabitSchedule.timesPerWeek(3)
        XCTAssertTrue(schedule.isDue(on: Date()))
    }

    // MARK: - weeklyProgress (audit Habits L7)

    func test_weeklyProgress_nil_forNonTimesPerWeekSchedules() {
        let daily = makeHabit(schedule: .daily)
        XCTAssertNil(HabitsService.weeklyProgress(for: daily, entries: []))
        let weekdays = makeHabit(schedule: .weekdays(Set([.monday])))
        XCTAssertNil(HabitsService.weeklyProgress(for: weekdays, entries: []))
    }

    func test_weeklyProgress_countsOnlyCompletionsInCurrentWeek() {
        let habit = makeHabit(schedule: .timesPerWeek(3))
        // Wednesday the 21st: the week runs Monday 19 to Sunday 25, so
        // Friday 16 and Sunday 18 belong to the week before.
        let entries = [16, 18, 19, 20].map {
            HabitEntry(habitId: habit.id, date: october($0), value: 1, calendar: mondayFirstUTC)
        }
        let progress = HabitsService.weeklyProgress(
            for: habit, entries: entries, on: october(21), calendar: mondayFirstUTC
        )
        XCTAssertEqual(progress?.count, 2)
        XCTAssertEqual(progress?.target, 3)
    }

    func test_weeklyProgress_capsAtTarget() {
        let habit = makeHabit(schedule: .timesPerWeek(2))
        // Five completions, target is 2 — count clamps so the
        // "X of N" badge can't display "5 of 2".
        let entries = (19...23).map {
            HabitEntry(habitId: habit.id, date: october($0), value: 1, calendar: mondayFirstUTC)
        }
        let progress = HabitsService.weeklyProgress(
            for: habit, entries: entries, on: october(23), calendar: mondayFirstUTC
        )
        XCTAssertEqual(progress?.count, 2)
        XCTAssertEqual(progress?.target, 2)
    }

    // MARK: - completionRate (consistency trend)

    func test_completionRate_nil_whenNoHabits() {
        XCTAssertNil(HabitsService.completionRate(habits: [], entries: [], days: 7))
    }

    func test_completionRate_nil_whenOnlyTimesPerWeekHabits() {
        let habit = makeHabit(schedule: .timesPerWeek(3))
        XCTAssertNil(HabitsService.completionRate(habits: [habit], entries: [], days: 7))
    }

    func test_completionRate_full_whenEveryDueDayCompleted() throws {
        let habit = makeHabit() // daily
        let entries = (0..<7).map { HabitEntry(habitId: habit.id, date: day($0), value: 1) }
        let rate = HabitsService.completionRate(habits: [habit], entries: entries, days: 7)
        XCTAssertEqual(try XCTUnwrap(rate), 1.0, accuracy: 0.0001)
    }

    func test_completionRate_half_whenHalfOfDueDaysCompleted() throws {
        let habit = makeHabit() // daily, 6-day window → 6 due-days
        let entries = [0, 2, 4].map { HabitEntry(habitId: habit.id, date: day($0), value: 1) }
        let rate = HabitsService.completionRate(habits: [habit], entries: entries, days: 6)
        XCTAssertEqual(try XCTUnwrap(rate), 0.5, accuracy: 0.0001)
    }

    func test_completionRate_countable_requiresTarget() throws {
        let habit = makeHabit(target: 8) // daily countable
        let entries = [
            HabitEntry(habitId: habit.id, date: day(0), value: 8), // hit target
            HabitEntry(habitId: habit.id, date: day(1), value: 3), // partial — not counted
        ]
        let rate = HabitsService.completionRate(habits: [habit], entries: entries, days: 2)
        XCTAssertEqual(try XCTUnwrap(rate), 0.5, accuracy: 0.0001)
    }

    func test_completionRate_excludesTimesPerWeekHabitFromDenominator() throws {
        let daily = makeHabit()
        let weekly = makeHabit(schedule: .timesPerWeek(3))
        // Daily completed every day; the weekly habit (never completed)
        // must not drag the rate down since it's excluded.
        let entries = (0..<5).map { HabitEntry(habitId: daily.id, date: day($0), value: 1) }
        let rate = HabitsService.completionRate(habits: [daily, weekly], entries: entries, days: 5)
        XCTAssertEqual(try XCTUnwrap(rate), 1.0, accuracy: 0.0001)
    }

    func test_completionRate_pausedDays_excludedFromDenominator() throws {
        let habit = makeHabit() // daily
        let entries = [0, 1].map { HabitEntry(habitId: habit.id, date: day($0), value: 1) }
        let paused: Set<String> = Set([2, 3].map { StreakFreezeService.dayKey(for: day($0)) })
        let rate = HabitsService.completionRate(habits: [habit], entries: entries, days: 4, pausedDayKeys: paused)
        XCTAssertEqual(try XCTUnwrap(rate), 1.0, accuracy: 0.0001)
    }

    func test_completionRate_frozenDay_excludedFromDenominator() throws {
        let habit = makeHabit() // daily
        let entries = [0, 2].map { HabitEntry(habitId: habit.id, date: day($0), value: 1) }
        let frozen: Set<String> = [StreakFreezeService.dayKey(for: day(1))]
        let rate = HabitsService.completionRate(habits: [habit], entries: entries, days: 3, frozenDayKeys: frozen)
        XCTAssertEqual(try XCTUnwrap(rate), 1.0, accuracy: 0.0001)
    }

    /// A morning with nothing logged yet: today's due habit isn't a miss,
    /// so the rate reflects only the finished days.
    func test_completionRate_pendingTodayNotYetDone_isNotCountedAsMissed() throws {
        let habit = makeHabit() // daily
        let entries = [1, 2, 3].map { HabitEntry(habitId: habit.id, date: day($0), value: 1) }
        let rate = HabitsService.completionRate(habits: [habit], entries: entries, days: 4, pendingDay: Date())
        XCTAssertEqual(try XCTUnwrap(rate), 1.0, accuracy: 0.0001)
    }

    /// Once today's habit is done it counts like any other day.
    func test_completionRate_pendingTodayDone_counts() throws {
        let habit = makeHabit() // daily
        let entries = [HabitEntry(habitId: habit.id, date: day(0), value: 1)]
        let rate = HabitsService.completionRate(habits: [habit], entries: entries, days: 2, pendingDay: Date())
        XCTAssertEqual(try XCTUnwrap(rate), 0.5, accuracy: 0.0001)
    }

    func test_summary_targetLoweredBelowTodaysCount_capsTodayValueAtTarget() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let today = utc.date(from: DateComponents(year: 2025, month: 10, day: 20, hour: 9))!
        let habit = makeHabit(target: 5)
        let entries = HabitsService.restampingTargets(
            [HabitEntry(habitId: habit.id, date: today, value: 7, target: 8, calendar: utc)],
            habitId: habit.id, from: 8, to: 5, on: today, calendar: utc
        )

        let summary = HabitsService.summary(for: habit, entries: entries, on: today, calendar: utc)

        XCTAssertEqual(summary.todayValue, 5)
        XCTAssertEqual(summary.todayTarget, 5)
        XCTAssertTrue(summary.isCompletedToday)
    }

    // MARK: - Streak freeze

    func test_currentStreak_frozenDayBridgesMissedDueDay() {
        let habit = makeHabit() // daily
        let entries = [
            HabitEntry(habitId: habit.id, date: day(0)),
            HabitEntry(habitId: habit.id, date: day(1)),
            // day 2 missed
            HabitEntry(habitId: habit.id, date: day(3)),
        ]
        // Without a freeze, the day-2 gap breaks the chain at 2.
        XCTAssertEqual(HabitsService.summary(for: habit, entries: entries).currentStreak, 2)

        // Freezing day 2 shields the gap → 4 (days 0, 1, [frozen 2], 3).
        let frozen: Set<String> = [StreakFreezeService.dayKey(for: day(2))]
        let shielded = HabitsService.summary(for: habit, entries: entries, frozenDayKeys: frozen)
        XCTAssertEqual(shielded.currentStreak, 4)
    }

    func test_currentStreak_frozenYesterdayAfterStalledHabit_isZero() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let today = utc.date(from: DateComponents(year: 2025, month: 10, day: 20))!
        let ago: (Int) -> Date = { utc.date(byAdding: .day, value: -$0, to: today)! }
        let habit = makeHabit()
        let frozen: Set<String> = [StreakFreezeService.dayKey(for: ago(1), calendar: utc)]

        let stalled = HabitsService.summary(
            for: habit, entries: [HabitEntry(habitId: habit.id, date: ago(3), calendar: utc)],
            frozenDayKeys: frozen, on: today, calendar: utc
        )
        XCTAssertEqual(stalled.currentStreak, 0, "A freeze spent elsewhere must not start a run")

        let doneToday = HabitsService.summary(
            for: habit, entries: [HabitEntry(habitId: habit.id, date: today, calendar: utc)],
            frozenDayKeys: frozen, on: today, calendar: utc
        )
        XCTAssertEqual(doneToday.currentStreak, 1)
    }

    func test_bestStreak_frozenDayBridgesMissedDueDay() {
        let habit = makeHabit()
        let entries = [
            HabitEntry(habitId: habit.id, date: day(0)),
            HabitEntry(habitId: habit.id, date: day(1)),
            HabitEntry(habitId: habit.id, date: day(3)),
        ]
        XCTAssertEqual(HabitsService.summary(for: habit, entries: entries).bestStreak, 2)

        let frozen: Set<String> = [StreakFreezeService.dayKey(for: day(2))]
        XCTAssertEqual(
            HabitsService.summary(for: habit, entries: entries, frozenDayKeys: frozen).bestStreak,
            4
        )
    }

    // MARK: - Times-per-week streaks

    private var mondayFirstUTC: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    /// A day in October 2026; the 5th, 12th and 19th are Mondays.
    private func october(_ day: Int) -> Date {
        mondayFirstUTC.date(from: DateComponents(year: 2026, month: 10, day: day))!
    }

    private func weeklySummary(_ habit: Habit, doneOn days: [Int], on today: Int) -> HabitsService.Summary {
        let entries = days.map { HabitEntry(habitId: habit.id, date: october($0), value: 1, calendar: mondayFirstUTC) }
        return HabitsService.summary(for: habit, entries: entries, on: october(today), calendar: mondayFirstUTC)
    }

    func test_timesPerWeek_monWedFri_streakCountsWeeks() {
        let habit = makeHabit(schedule: .timesPerWeek(3))
        let summary = weeklySummary(habit, doneOn: [5, 7, 9, 12, 14, 16, 19, 21, 23], on: 23)
        XCTAssertEqual(summary.currentStreak, 3)
        XCTAssertEqual(summary.bestStreak, 3)
    }

    func test_timesPerWeek_weekInProgress_doesNotBreakStreak() {
        let habit = makeHabit(schedule: .timesPerWeek(3))
        let summary = weeklySummary(habit, doneOn: [5, 7, 9, 12, 14, 16, 19], on: 21)
        XCTAssertEqual(summary.currentStreak, 2)
    }

    func test_timesPerWeek_missedWeek_breaksStreak() {
        let habit = makeHabit(schedule: .timesPerWeek(3))
        let summary = weeklySummary(habit, doneOn: [5, 7, 9, 12, 19, 21, 23], on: 23)
        XCTAssertEqual(summary.currentStreak, 1)
        XCTAssertEqual(summary.bestStreak, 1)
    }

    func test_timesPerWeek_targetMet_notCountedAsDueToday() {
        let habit = makeHabit(schedule: .timesPerWeek(3))
        XCTAssertFalse(weeklySummary(habit, doneOn: [19, 20, 21], on: 22).isDueToday)
        XCTAssertTrue(weeklySummary(habit, doneOn: [19, 20, 21], on: 21).isDueToday,
                      "The day that met the target still counts as due and done")
        XCTAssertTrue(weeklySummary(habit, doneOn: [19, 20], on: 22).isDueToday)
    }

    func test_bestStreak_thousandDailyEntries_isLinearAndCorrect() {
        let habit = makeHabit()
        let entries = (0..<1000).map { HabitEntry(habitId: habit.id, date: day($0), value: 1) }
        let start = Date()
        let summary = HabitsService.summary(for: habit, entries: entries)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
        XCTAssertEqual(summary.bestStreak, 1000)
    }

    // MARK: - Schedule label (C244)

    func test_mediumName_tuesdayAndThursday_areDistinct() {
        var english = Calendar(identifier: .gregorian)
        english.locale = Locale(identifier: "en_US")
        english.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(HabitWeekday.tuesday.mediumName(calendar: english), "Tue")
        XCTAssertEqual(HabitWeekday.thursday.mediumName(calendar: english), "Thu")
    }

    func test_displayName_tuesdayThursday_listsDistinguishableDays() {
        let label = HabitSchedule.weekdays([.thursday, .tuesday]).displayName
        let parts = label.components(separatedBy: ", ")
        guard parts.count == 2 else { return XCTFail("expected 2 parts, got \(parts.count): \(label)") }
        XCTAssertNotEqual(parts[0], parts[1], "Tue/Thu must not both read 'T'")
    }

    // MARK: - Other habits' entries

    func test_weeklyProgress_ignoresOtherHabitsEntries() {
        let gym = makeHabit(schedule: .timesPerWeek(3))
        let other = makeHabit()
        let entries = [19, 20, 21].map { HabitEntry(habitId: other.id, date: october($0), value: 1, calendar: mondayFirstUTC) }
            + [HabitEntry(habitId: gym.id, date: october(19), value: 1, calendar: mondayFirstUTC)]
        let progress = HabitsService.weeklyProgress(
            for: gym, entries: entries, on: october(21), calendar: mondayFirstUTC
        )
        XCTAssertEqual(progress?.count, 1)
        XCTAssertEqual(progress?.target, 3)
    }

    // MARK: - Days before the habit existed

    func test_completionRate_ignoresDaysBeforeCreation() throws {
        let habit = makeHabit(createdAt: october(17))
        let entries = (17...21).map { HabitEntry(habitId: habit.id, date: october($0), value: 1, calendar: mondayFirstUTC) }
        let rate = HabitsService.completionRate(
            habits: [habit], entries: entries, days: 30, endingOn: october(21), calendar: mondayFirstUTC
        )
        XCTAssertEqual(try XCTUnwrap(rate), 1.0, accuracy: 0.0001)
    }

    func test_completionRate_windowBeforeCreation_isNil() {
        let habit = makeHabit(createdAt: october(17))
        XCTAssertNil(HabitsService.completionRate(
            habits: [habit], entries: [], days: 7, endingOn: october(16), calendar: mondayFirstUTC
        ))
    }

    func test_heatmap_daysBeforeCreation_areNotDue() {
        let habit = makeHabit(createdAt: october(19))
        let days = HabitsService.heatmap(
            for: habit, entries: [], endDate: october(21), dayCount: 5, calendar: mondayFirstUTC
        )
        XCTAssertEqual(days.map { $0.status }, [.notDue, .notDue, .due, .due, .due])
    }

    func test_weeklyProgress_browsedMondayBeforeLaterTicks_countsNone() {
        let habit = makeHabit(schedule: .timesPerWeek(3))
        let entries = [20, 21, 22].map { HabitEntry(habitId: habit.id, date: october($0), calendar: mondayFirstUTC) }

        let progress = HabitsService.weeklyProgress(for: habit, entries: entries, on: october(19), calendar: mondayFirstUTC)
        let monday = HabitsService.summary(for: habit, entries: entries, on: october(19), calendar: mondayFirstUTC)

        XCTAssertEqual(progress?.count, 0)
        XCTAssertTrue(monday.isDueToday, "Monday still had all three check-ins to do")
    }

    func test_heatmap_timesPerWeekOffDays_areNotDue() {
        let habit = makeHabit(schedule: .timesPerWeek(3))
        let entries = [HabitEntry(habitId: habit.id, date: october(20), calendar: mondayFirstUTC)]

        let days = HabitsService.heatmap(
            for: habit, entries: entries, endDate: october(21), dayCount: 2, calendar: mondayFirstUTC
        )

        XCTAssertEqual(days.map { $0.status }, [.completed, .notDue])
    }

    func test_heatmap_pausedDueDay_isNotDue() {
        let habit = makeHabit()
        let paused: Set<String> = [StreakFreezeService.dayKey(for: october(20), calendar: mondayFirstUTC)]

        let days = HabitsService.heatmap(
            for: habit, entries: [], pausedDayKeys: paused, endDate: october(21), dayCount: 2, calendar: mondayFirstUTC
        )

        XCTAssertEqual(days.map { $0.status }, [.notDue, .due])
    }

    func test_heatmap_frozenMissedDueDay_isFrozen() {
        let habit = makeHabit()
        let frozen: Set<String> = [StreakFreezeService.dayKey(for: october(20), calendar: mondayFirstUTC)]

        let days = HabitsService.heatmap(
            for: habit, entries: [], frozenDayKeys: frozen, endDate: october(21), dayCount: 2, calendar: mondayFirstUTC
        )

        XCTAssertEqual(days.map { $0.status }, [.frozen, .due])
    }

    // MARK: - Perfect week

    func test_isPerfectWeek_oneDayOldHabitDoneToday_isFalse() {
        let habit = makeHabit(createdAt: october(21))
        let entries = [HabitEntry(habitId: habit.id, date: october(21), value: 1, calendar: mondayFirstUTC)]
        XCTAssertFalse(HabitsService.isPerfectWeek(
            habits: [habit], entries: entries, endingOn: october(21), calendar: mondayFirstUTC
        ))
    }

    func test_isPerfectWeek_weekOldHabitDoneEveryDay_isTrue() {
        let habit = makeHabit(createdAt: october(15))
        let entries = (15...21).map { HabitEntry(habitId: habit.id, date: october($0), value: 1, calendar: mondayFirstUTC) }
        XCTAssertTrue(HabitsService.isPerfectWeek(
            habits: [habit], entries: entries, endingOn: october(21), calendar: mondayFirstUTC
        ))
    }

    func test_isPerfectWeek_weekOldHabitMissedOneDay_isFalse() {
        let habit = makeHabit(createdAt: october(15))
        let entries = [15, 16, 17, 19, 20, 21].map { HabitEntry(habitId: habit.id, date: october($0), value: 1, calendar: mondayFirstUTC) }
        XCTAssertFalse(HabitsService.isPerfectWeek(
            habits: [habit], entries: entries, endingOn: october(21), calendar: mondayFirstUTC
        ))
    }

    // MARK: - Streak at risk

    private func streakAtRisk(_ habit: Habit, doneOn days: [Int], on today: Int) -> Bool {
        let entries = days.map { HabitEntry(habitId: habit.id, date: october($0), value: 1, calendar: mondayFirstUTC) }
        return !HabitsService.streakAtRiskHabits(
            habits: [habit], entries: entries, frozenDayKeys: [], on: october(today), calendar: mondayFirstUTC
        ).isEmpty
    }

    func test_streakAtRisk_dailyStreakMissedYesterday_isTrue() {
        XCTAssertTrue(streakAtRisk(makeHabit(), doneOn: [15, 16, 17], on: 19))
    }

    func test_streakAtRisk_yesterdayFrozen_isFalse() {
        let habit = makeHabit()
        let entries = [15, 16, 17].map { HabitEntry(habitId: habit.id, date: october($0), value: 1, calendar: mondayFirstUTC) }
        let frozen: Set<String> = [StreakFreezeService.dayKey(for: october(18), calendar: mondayFirstUTC)]
        XCTAssertTrue(HabitsService.streakAtRiskHabits(
            habits: [habit], entries: entries, frozenDayKeys: frozen, on: october(19), calendar: mondayFirstUTC
        ).isEmpty)
    }

    func test_streakAtRisk_lastTwoDueDaysMissed_isFalse() {
        XCTAssertFalse(streakAtRisk(makeHabit(), doneOn: [14, 15, 16], on: 19))
    }

    func test_streakAtRisk_ignoresTimesPerWeekRestDay() {
        let habit = makeHabit(schedule: .timesPerWeek(3))
        XCTAssertFalse(streakAtRisk(habit, doneOn: [5, 7, 9, 12, 14, 16], on: 20))
    }

    func test_streakAtRiskHabits_twoHabitsOneMissedYesterday_namesOnlyTheMissedOne() {
        let missed = makeHabit()
        let kept = makeHabit()
        let entries = [15, 16, 17].map { HabitEntry(habitId: missed.id, date: october($0), value: 1, calendar: mondayFirstUTC) }
            + [15, 16, 17, 18].map { HabitEntry(habitId: kept.id, date: october($0), value: 1, calendar: mondayFirstUTC) }
        let atRisk = HabitsService.streakAtRiskHabits(
            habits: [missed, kept], entries: entries, frozenDayKeys: [], on: october(19), calendar: mondayFirstUTC
        )
        XCTAssertEqual(atRisk.map(\.id), [missed.id])
    }
}
