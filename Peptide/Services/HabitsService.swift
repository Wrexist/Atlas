import Foundation

/// Pure computation over (habits, entries) — current streak, best
/// streak, lifetime completion count, due-today, and the heatmap
/// matrix for a given date range. All static so the call sites read
/// like math, not like an instance dance. Persistence + mutation
/// lives on `DataStore`; this file only derives.
///
/// Calendar / DST handling: every comparison normalises to
/// `startOfDay(for:)` in the current calendar so a late-night tap and
/// an early-morning tap of the same calendar day count once, and a
/// DST transition doesn't visually skip a column in the heatmap.
enum HabitsService {

    // MARK: - Per-habit summary

    struct Summary: Equatable, Sendable {
        let habitId: UUID
        let currentStreak: Int
        let bestStreak: Int
        let totalCompletedDays: Int
        let isDueToday: Bool
        let isCompletedToday: Bool
        let todayValue: Int
        /// The count today is judged against: the target stamped on
        /// today's entry, else the habit's current one.
        let todayTarget: Int
        /// Goal completion percentage for the current day, in 0...1.
        /// Boolean habits return 0 or 1; countable habits return
        /// `todayValue / targetValue` clamped to 1.
        let todayProgress: Double
        /// Let go with "Not today": handled, so it isn't due, and the
        /// streak runs through it.
        let isSkippedToday: Bool
        /// Done today as the 2-minute version.
        let isShortToday: Bool
        /// The day before was due and missed, without a skip, pause or
        /// freeze. Weekly habits never miss a single day.
        let missedYesterday: Bool
    }

    static func summary(
        for habit: Habit,
        entries: [HabitEntry],
        frozenDayKeys: Set<String> = [],
        pausedDayKeys: Set<String> = [],
        on date: Date = Date(),
        allowsMissingDay: Bool = true,
        calendar: Calendar = .current
    ) -> Summary {
        let habitEntries = entries
            .filter { $0.habitId == habit.id && $0.value > 0 }
            .sorted { $0.date < $1.date }

        let today = calendar.startOfDay(for: date)
        // Take the MAX value when multiple same-day entries exist
        // (CloudKit-race duplicate rows) — `heatmap` already does
        // this; the summary path used to take `first`, which could
        // under-report today's progress and flip isCompletedToday
        // false even after a later entry hit target (PR #131 Codex
        // P2).
        let todayEntry = habitEntries
            .filter { calendar.isDate($0.date, inSameDayAs: today) }
            .max { $0.value < $1.value }
        let target = todayEntry.map { entryTarget($0, habit: habit) } ?? habit.targetValue ?? 1
        // Capped like a tap is: lowering the goal mid-day re-stamps the
        // day's target but keeps its count, which would read "7/5".
        let todayValue = min(todayEntry?.value ?? 0, target)
        let isCompletedToday = todayValue >= target
        let progress = min(1.0, Double(todayValue) / Double(target))
        let completed = completedDays(habit: habit, entries: habitEntries, calendar: calendar)
        // A skipped day is neutral for this habit only, as a paused one is.
        let skipped = skippedDayKeys(for: habit, entries: entries, calendar: calendar)
        let excused = pausedDayKeys.union(skipped)
        let isSkippedToday = !isCompletedToday && skipped.contains(StreakFreezeService.dayKey(for: today, calendar: calendar))

        let streaks: (current: Int, best: Int)
        let isDueToday: Bool
        if case .timesPerWeek(let weeklyTarget) = habit.schedule {
            streaks = weeklyStreaks(
                target: weeklyTarget,
                completedDays: completed,
                pausedDayKeys: excused,
                on: today,
                allowsMissingWeek: allowsMissingDay,
                calendar: calendar
            )
            // Once the week's target is met the habit stops asking for
            // more, so it no longer holds the daily ring open. A day it
            // was ticked still counts as due-and-done.
            let doneThisWeek = completedCount(in: today, completedDays: completed, calendar: calendar)
            isDueToday = !isSkippedToday && (isCompletedToday || doneThisWeek < weeklyTarget)
        } else {
            let current = currentStreak(
                for: habit,
                completedDays: completed,
                frozenDayKeys: frozenDayKeys,
                pausedDayKeys: excused,
                on: today,
                allowsMissingDay: allowsMissingDay,
                calendar: calendar
            )
            // A freeze after the last completion extends the live run
            // but not the completion-to-completion walk.
            let best = bestStreak(
                for: habit, completedDays: completed, frozenDayKeys: frozenDayKeys,
                pausedDayKeys: excused, calendar: calendar
            )
            streaks = (current, max(best, current))
            isDueToday = !isSkippedToday && habit.schedule.isDue(on: today, calendar: calendar)
        }

        return Summary(
            habitId: habit.id,
            currentStreak: streaks.current,
            bestStreak: streaks.best,
            totalCompletedDays: completed.count,
            isDueToday: isDueToday,
            isCompletedToday: isCompletedToday,
            todayValue: todayValue,
            todayTarget: target,
            todayProgress: progress,
            isSkippedToday: isSkippedToday,
            isShortToday: isCompletedToday && todayEntry?.isShort == true,
            missedYesterday: missedDayBefore(
                today, habit: habit, completedDays: completed,
                frozenDayKeys: frozenDayKeys, excusedDayKeys: excused, calendar: calendar
            )
        )
    }

    /// True when the day before `today` was due and missed with nothing
    /// covering it.
    private static func missedDayBefore(
        _ today: Date,
        habit: Habit,
        completedDays: Set<Date>,
        frozenDayKeys: Set<String>,
        excusedDayKeys: Set<String>,
        calendar: Calendar
    ) -> Bool {
        guard !habit.schedule.countsStreakInWeeks,
              let previous = calendar.date(byAdding: .day, value: -1, to: today)
        else { return false }
        let yesterday = calendar.startOfDay(for: previous)
        guard yesterday >= calendar.startOfDay(for: habit.createdAt),
              habit.schedule.isDue(on: yesterday, calendar: calendar),
              !completedDays.contains(yesterday)
        else { return false }
        let key = StreakFreezeService.dayKey(for: yesterday, calendar: calendar)
        return !frozenDayKeys.contains(key) && !excusedDayKeys.contains(key)
    }

    /// The days this habit was let go with "Not today", as day keys. A
    /// sync duplicate logged done that day still wins: the streak walks
    /// check completions first.
    static func skippedDayKeys(for habit: Habit, entries: [HabitEntry], calendar: Calendar = .current) -> Set<String> {
        Set(
            entries
                .filter { $0.habitId == habit.id && $0.isSkipped && $0.value <= 0 }
                .map { StreakFreezeService.dayKey(for: $0.date, calendar: calendar) }
        )
    }

    // MARK: - Completion

    /// The target an entry is judged against: the one in force when it
    /// was logged, else the habit's current one for older entries.
    static func entryTarget(_ entry: HabitEntry, habit: Habit) -> Int {
        entry.target ?? habit.targetValue ?? 1
    }

    static func isComplete(_ entry: HabitEntry, habit: Habit) -> Bool {
        entry.value >= entryTarget(entry, habit: habit)
    }

    /// How many days back a habit can still be ticked, so one forgotten
    /// tick before midnight doesn't cost the streak.
    static let backfillDays = 7

    /// True for today and the `backfillDays` days before it.
    static func canLog(on day: Date, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let today = calendar.startOfDay(for: now)
        guard let earliest = calendar.date(byAdding: .day, value: -backfillDays, to: today) else { return false }
        let shown = calendar.startOfDay(for: day)
        return shown >= earliest && shown <= today
    }

    /// Entries after a habit's target moves from `old` to `new`: past days
    /// logged without a stamp keep the verdict they had under `old`, and
    /// today is judged against `new`, since it's still being logged.
    static func restampingTargets(
        _ entries: [HabitEntry],
        habitId: UUID,
        from old: Int?,
        to new: Int?,
        on date: Date = Date(),
        calendar: Calendar = .current
    ) -> [HabitEntry] {
        let today = calendar.startOfDay(for: date)
        return entries.map { entry in
            guard entry.habitId == habitId else { return entry }
            var copy = entry
            if calendar.startOfDay(for: entry.date) >= today {
                copy.target = new ?? 1
            } else if copy.target == nil {
                copy.target = old ?? 1
            }
            return copy
        }
    }

    // MARK: - Streak at risk

    /// The habits whose day-counted streak (2 or more) ran into yesterday,
    /// where yesterday was a due day that was missed and isn't frozen yet,
    /// so logging or freezing yesterday would keep the streak alive. Weekly
    /// habits are out: every day reads as due for them and their week
    /// streak ignores freezes.
    static func streakAtRiskHabits(
        habits: [Habit],
        entries: [HabitEntry],
        frozenDayKeys: Set<String>,
        pausedDayKeys: Set<String> = [],
        on date: Date = Date(),
        calendar: Calendar = .current
    ) -> [Habit] {
        let today = calendar.startOfDay(for: date)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
              let dayBefore = calendar.date(byAdding: .day, value: -2, to: today)
        else { return [] }
        let yesterdayKey = StreakFreezeService.dayKey(for: yesterday, calendar: calendar)
        if frozenDayKeys.contains(yesterdayKey) || pausedDayKeys.contains(yesterdayKey) { return [] }

        return habits.filter { habit in
            guard !habit.schedule.countsStreakInWeeks,
                  habit.schedule.isDue(on: yesterday, calendar: calendar)
            else { return false }
            let doneYesterday = entries.contains {
                $0.habitId == habit.id
                    && calendar.isDate($0.date, inSameDayAs: yesterday)
                    && isComplete($0, habit: habit)
            }
            if doneYesterday { return false }
            // Let go on purpose: nothing to save.
            if skippedDayKeys(for: habit, entries: entries, calendar: calendar).contains(yesterdayKey) { return false }
            // The streak as it stood at the end of the day before
            // yesterday. That day is finished, so a miss on it breaks the
            // run and a freeze on yesterday alone couldn't save it.
            let priorStreak = summary(
                for: habit,
                entries: entries,
                frozenDayKeys: frozenDayKeys,
                pausedDayKeys: pausedDayKeys,
                on: dayBefore,
                allowsMissingDay: false,
                calendar: calendar
            ).currentStreak
            return priorStreak >= 2
        }
    }

    // MARK: - Heatmap matrix

    /// Per-day status used to colour the heatmap grid. `notDue`
    /// renders as a dimmed cell, `due` (not yet completed) as a slot,
    /// `partial` as a 50% opacity tile, and `completed` as a full
    /// tile.
    enum HeatmapStatus: Sendable, Equatable {
        case notDue
        case due
        /// A missed due day a streak freeze covered, so the streak runs
        /// through it.
        case frozen
        case partial(Double)   // 0…1 fraction toward target
        case completed
        /// Done as the 2-minute version: counts as completed.
        case short
    }

    /// Returns an ordered list of (date, status) tuples covering the
    /// `dayCount` days ending on `endDate` (inclusive). Caller renders
    /// these in a 7-row × N-column grid; the helper at the bottom of
    /// this file does the column-wise reshape.
    static func heatmap(
        for habit: Habit,
        entries: [HabitEntry],
        frozenDayKeys: Set<String> = [],
        pausedDayKeys: Set<String> = [],
        endDate: Date = Date(),
        dayCount: Int,
        calendar: Calendar = .current
    ) -> [(date: Date, status: HeatmapStatus)] {
        let end = calendar.startOfDay(for: endDate)
        let entriesById = Dictionary(
            grouping: entries.filter { $0.habitId == habit.id && $0.value > 0 },
            by: { calendar.startOfDay(for: $0.date) }
        )
        let created = calendar.startOfDay(for: habit.createdAt)
        let excused = pausedDayKeys.union(skippedDayKeys(for: habit, entries: entries, calendar: calendar))

        return (0..<dayCount).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: end) else { return nil }
            // A day before the habit existed can't have been missed.
            let isDue = day >= created && habit.schedule.isDue(on: day, calendar: calendar)
            // Take the max value per day so a CloudKit race that
            // produces two entries for one day doesn't silently
            // undercount the higher one (audit L2).
            let entry = entriesById[day]?.max { $0.value < $1.value }
            let value = entry?.value ?? 0
            let target = entry.map { entryTarget($0, habit: habit) } ?? 1
            let dayKey = StreakFreezeService.dayKey(for: day, calendar: calendar)
            let status: HeatmapStatus
            if value >= target {
                status = entry?.isShort == true ? .short : .completed
            } else if value > 0 {
                status = .partial(min(1.0, Double(value) / Double(target)))
            } else if !isDue || habit.schedule.countsStreakInWeeks || excused.contains(dayKey) {
                // A times-per-week habit is never owed on a given day, and
                // a routine pause or a "Not today" owes nothing, so an
                // un-ticked day is an off day, not a missed one.
                status = .notDue
            } else if frozenDayKeys.contains(dayKey) {
                status = .frozen
            } else {
                status = .due
            }
            return (day, status)
        }
    }

    /// Reshape a linear day list into a 7-row × N-column matrix
    /// suitable for a `LazyHGrid` render. Index 0 of each column is
    /// the day-of-week of the column's first cell so the visual reads
    /// Mon..Sun from top to bottom (or Sun..Sat, depending on
    /// `firstWeekday`).
    static func heatmapColumns(
        from days: [(date: Date, status: HeatmapStatus)],
        calendar: Calendar = .current
    ) -> [[HeatmapStatus?]] {
        guard let first = days.first?.date else { return [] }
        let firstWeekdayIndex = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7

        var columns: [[HeatmapStatus?]] = []
        var currentColumn: [HeatmapStatus?] = Array(repeating: nil, count: firstWeekdayIndex)
        for day in days {
            currentColumn.append(day.status)
            if currentColumn.count == 7 {
                columns.append(currentColumn)
                currentColumn = []
            }
        }
        if !currentColumn.isEmpty {
            while currentColumn.count < 7 { currentColumn.append(nil) }
            columns.append(currentColumn)
        }
        return columns
    }

    // MARK: - Streak math

    /// Daily and weekday schedules count due days in a row.
    private static func currentStreak(
        for habit: Habit,
        completedDays: Set<Date>,
        frozenDayKeys: Set<String>,
        pausedDayKeys: Set<String>,
        on today: Date,
        allowsMissingDay: Bool,
        calendar: Calendar
    ) -> Int {
        guard !completedDays.isEmpty else { return 0 }

        var streak = 0
        // Frozen days count only once the walk reaches a completion before
        // them, as in `StreakFreezeService.bridgedRun`: a freeze spent for
        // another streak must not give a stalled habit a run of its own.
        var pendingFrozen = 0
        var cursor = today
        let created = calendar.startOfDay(for: habit.createdAt)
        // Walk back day-by-day. A non-due day (rest day in a weekday
        // schedule) counts toward the streak only when there's no
        // completion on it — same logic as Streaks.app: gaps on non-
        // due days don't break the chain.
        // Absolute iteration cap so a `.weekdays(Set())` (empty set,
        // every day is "not due") or a clock-confused device can't
        // spin forever. The original streak > 3650 guard never
        // tripped in that pathological case because streak never
        // incremented (audit L1).
        for _ in 0..<3650 {
            let isDue = habit.schedule.isDue(on: cursor, calendar: calendar)
            if completedDays.contains(cursor) {
                streak += pendingFrozen + 1
                pendingFrozen = 0
            } else if isDue {
                // A freeze from before the habit existed can't cover a day
                // it was never due, so it can't stretch this habit's run.
                if cursor >= created, !frozenDayKeys.isEmpty, frozenDayKeys.contains(StreakFreezeService.dayKey(for: cursor, calendar: calendar)) {
                    // A used streak-freeze shields this missed due day — it
                    // counts as covered, matching the dose-streak behavior.
                    pendingFrozen += 1
                } else if pausedDayKeys.contains(StreakFreezeService.dayKey(for: cursor, calendar: calendar)) {
                    // A paused day is neutral, like a day it isn't due.
                } else if !allowsMissingDay || !calendar.isDate(cursor, inSameDayAs: today) {
                    // Today is allowed to be missing without breaking — a
                    // user opening the app at 09:00 hasn't necessarily
                    // logged their daily habit yet. A finished past day
                    // gets no such grace.
                    break
                }
            }
            // else: not due and not completed → silently skip
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = calendar.startOfDay(for: prev)
        }
        return streak
    }

    /// One pass over the completed days in order: a run continues to the
    /// next completion when every due day in between was frozen. Non-due
    /// rest days don't break the chain, so a perfect Mon → Wed → Fri on a
    /// M/W/F habit returns 3, not 1.
    private static func bestStreak(
        for habit: Habit,
        completedDays: Set<Date>,
        frozenDayKeys: Set<String>,
        pausedDayKeys: Set<String>,
        calendar: Calendar
    ) -> Int {
        let ordered = completedDays.sorted()
        guard var previous = ordered.first else { return 0 }
        var best = 1
        var run = 1
        for day in ordered.dropFirst() {
            let covered = coveredGap(
                after: previous, before: day,
                schedule: habit.schedule, frozenDayKeys: frozenDayKeys,
                pausedDayKeys: pausedDayKeys, calendar: calendar
            )
            run = covered.map { run + $0 + 1 } ?? 1
            best = max(best, run)
            previous = day
        }
        return best
    }

    /// The number of frozen due days strictly between two completions, or
    /// nil when a due day in the gap was missed without a freeze. A paused
    /// day is passed over like one that isn't due.
    private static func coveredGap(
        after start: Date,
        before end: Date,
        schedule: HabitSchedule,
        frozenDayKeys: Set<String>,
        pausedDayKeys: Set<String>,
        calendar: Calendar
    ) -> Int? {
        var frozen = 0
        var cursor = start
        // Bounded so a corrupted date or an empty weekday set can't spin.
        for _ in 0..<3650 {
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { return nil }
            cursor = calendar.startOfDay(for: next)
            if cursor >= end { return frozen }
            guard schedule.isDue(on: cursor, calendar: calendar) else { continue }
            let key = StreakFreezeService.dayKey(for: cursor, calendar: calendar)
            if pausedDayKeys.contains(key), !frozenDayKeys.contains(key) { continue }
            guard frozenDayKeys.contains(key) else { return nil }
            frozen += 1
        }
        return nil
    }

    /// `.timesPerWeek` habits count weeks in a row that reached the target.
    /// The week in progress adds once it's met and, when
    /// `allowsMissingWeek`, doesn't break the streak before then.
    /// Met weeks in a row. A week a pause left too few days to meet
    /// the target in is neutral: it neither counts nor breaks the run.
    static func weeklyStreaks(
        target: Int,
        completedDays: Set<Date>,
        pausedDayKeys: Set<String> = [],
        on today: Date,
        allowsMissingWeek: Bool,
        calendar: Calendar
    ) -> (current: Int, best: Int) {
        var countsByWeek: [Date: Int] = [:]
        for day in completedDays {
            guard let week = calendar.dateInterval(of: .weekOfYear, for: day)?.start else { continue }
            countsByWeek[week, default: 0] += 1
        }
        let metWeeks = Set(countsByWeek.filter { $0.value >= max(target, 1) }.keys)
        let neutralWeeks = pausedWeeks(pausedDayKeys, target: target, calendar: calendar).subtracting(metWeeks)
        let next = { (week: Date) in nextCounted(after: week, skipping: neutralWeeks, calendar: calendar) }
        let previous = { (week: Date) in previousCounted(before: week, skipping: neutralWeeks, calendar: calendar) }

        var best = 0
        var run = 0
        var last: Date?
        for week in metWeeks.sorted() {
            let followsLast = last.flatMap(next) == week
            run = followsLast ? run + 1 : 1
            best = max(best, run)
            last = week
        }

        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start else { return (0, best) }
        var current = 0
        var cursor: Date? = thisWeek
        if !metWeeks.contains(thisWeek) {
            guard allowsMissingWeek || neutralWeeks.contains(thisWeek) else { return (0, best) }
            cursor = previous(thisWeek)
        }
        while let week = cursor, metWeeks.contains(week) {
            current += 1
            cursor = previous(week)
        }
        return (current, best)
    }

    /// Weeks whose paused days leave fewer than `target` days to log on.
    private static func pausedWeeks(_ keys: Set<String>, target: Int, calendar: Calendar) -> Set<Date> {
        var pausedByWeek: [Date: Int] = [:]
        for key in keys {
            guard let day = DayKey.date(compact: key, calendar: calendar),
                  let week = calendar.dateInterval(of: .weekOfYear, for: day)?.start else { continue }
            pausedByWeek[week, default: 0] += 1
        }
        return Set(pausedByWeek.filter { 7 - $0.value < max(target, 1) }.keys)
    }

    private static func nextCounted(after week: Date, skipping neutral: Set<Date>, calendar: Calendar) -> Date? {
        var cursor = weekStart(after: week, calendar: calendar)
        while let week = cursor, neutral.contains(week) { cursor = weekStart(after: week, calendar: calendar) }
        return cursor
    }

    private static func previousCounted(before week: Date, skipping neutral: Set<Date>, calendar: Calendar) -> Date? {
        var cursor = weekStart(before: week, calendar: calendar)
        while let week = cursor, neutral.contains(week) { cursor = weekStart(before: week, calendar: calendar) }
        return cursor
    }

    private static func weekStart(after week: Date, calendar: Calendar) -> Date? {
        calendar.date(byAdding: .weekOfYear, value: 1, to: week)
            .flatMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start }
    }

    private static func weekStart(before week: Date, calendar: Calendar) -> Date? {
        calendar.date(byAdding: .weekOfYear, value: -1, to: week)
            .flatMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start }
    }

    /// Completions in `date`'s week up to and including `date`: a browsed
    /// past day reads the week as it stood then, not with later ticks.
    private static func completedCount(in date: Date, completedDays: Set<Date>, calendar: Calendar) -> Int {
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: date) else { return 0 }
        let day = calendar.startOfDay(for: date)
        return completedDays.filter { $0 >= interval.start && $0 <= day }.count
    }

    /// De-duplicated set of calendar days on which the habit hit
    /// target. Keyed by `startOfDay(for:)` so two entries for the
    /// same day (CloudKit race) don't double-count. The previous
    /// implementation used entry-id as the dedup key, which the
    /// audit's L9 flagged as wrong — `.count` would over-report on
    /// any duplicate row.
    private static func completedDays(
        habit: Habit,
        entries: [HabitEntry],
        calendar: Calendar
    ) -> Set<Date> {
        Set(
            entries
                .filter { $0.habitId == habit.id && isComplete($0, habit: habit) }
                .map { calendar.startOfDay(for: $0.date) }
        )
    }

    /// "X of N this week" engagement gate for `.timesPerWeek` habits.
    /// Daily and `.weekdays` schedules don't have a weekly count — those
    /// callers should keep using the per-day summary (audit Habits L7).
    /// Window is the current ISO week (firstWeekday of `calendar`).
    static func weeklyProgress(
        for habit: Habit,
        entries: [HabitEntry],
        on date: Date = Date(),
        calendar: Calendar = .current
    ) -> (count: Int, target: Int)? {
        guard case .timesPerWeek(let target) = habit.schedule else { return nil }
        let count = completedCount(
            in: date,
            completedDays: completedDays(habit: habit, entries: entries, calendar: calendar),
            calendar: calendar
        )
        return (count: min(count, target), target: max(target, 0))
    }

    // MARK: - Consistency

    /// Overall completion rate across `habits` over the trailing `days`
    /// window ending on `endDate`: (completed due-days) / (total due-days),
    /// where a due-day is one (habit, day) pair the schedule marked due on
    /// or after the habit's creation day, and
    /// "completed" means the day's max entry reached the target it was logged against.
    /// `.timesPerWeek` habits are excluded — their `isDue` is true every
    /// day, so per-day completion would misrepresent a weekly cadence.
    /// Returns nil when the window had no due-days (avoids a 0/0 reading);
    /// the progress surface treats nil as "not enough data yet".
    ///
    /// `pendingDay` is a day still in progress: its due habits count once
    /// done but aren't missed yet, so a morning doesn't drag the rate down.
    /// Streak-freeze and routine-pause days are treated the same way, so
    /// the rate forgives the days the streak does.
    static func completionRate(
        habits: [Habit],
        entries: [HabitEntry],
        days: Int,
        endingOn endDate: Date = Date(),
        pendingDay: Date? = nil,
        frozenDayKeys: Set<String> = [],
        pausedDayKeys: Set<String> = [],
        calendar: Calendar = .current
    ) -> Double? {
        guard days > 0 else { return nil }
        let scheduled = habits.filter {
            if case .timesPerWeek = $0.schedule { return false }
            return true
        }
        guard !scheduled.isEmpty else { return nil }

        // Pre-index the best entry per (habit, day) so the window scan
        // doesn't re-filter the entries array for every cell.
        var bestEntry: [ConsistencyKey: HabitEntry] = [:]
        var skipped: Set<ConsistencyKey> = []
        for entry in entries {
            let key = ConsistencyKey(habitId: entry.habitId, day: calendar.startOfDay(for: entry.date))
            if entry.isSkipped { skipped.insert(key) }
            if entry.value > (bestEntry[key]?.value ?? 0) { bestEntry[key] = entry }
        }

        let end = calendar.startOfDay(for: endDate)
        var due = 0
        var done = 0
        for offset in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: end) else { continue }
            let dayKey = StreakFreezeService.dayKey(for: day, calendar: calendar)
            let isExcused = (pendingDay.map { calendar.isDate(day, inSameDayAs: $0) } ?? false)
                || frozenDayKeys.contains(dayKey)
                || pausedDayKeys.contains(dayKey)
            for habit in scheduled where habit.schedule.isDue(on: day, calendar: calendar) {
                let key = ConsistencyKey(habitId: habit.id, day: day)
                let isDone = bestEntry[key].map { isComplete($0, habit: habit) } ?? false
                // A "Not today" leaves the day out for that habit alone.
                if (isExcused || skipped.contains(key)) && !isDone { continue }
                // Days before the habit existed aren't misses; a backfilled
                // completion on one still counts, matching the heatmap.
                if day < calendar.startOfDay(for: habit.createdAt) && !isDone { continue }
                due += 1
                if isDone { done += 1 }
            }
        }
        guard due > 0 else { return nil }
        return Double(done) / Double(due)
    }

    /// True when every habit that existed for the whole trailing 7-day
    /// window ending on `endDate` was completed on each of its due days.
    /// Habits created inside the window are left out, so a habit made and
    /// ticked today can't stand in for a full week.
    static func isPerfectWeek(
        habits: [Habit],
        entries: [HabitEntry],
        endingOn endDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        let end = calendar.startOfDay(for: endDate)
        guard let windowStart = calendar.date(byAdding: .day, value: -6, to: end) else { return false }
        let fullWeekHabits = habits.filter { calendar.startOfDay(for: $0.createdAt) <= windowStart }
        guard let rate = completionRate(
            habits: fullWeekHabits,
            entries: entries,
            days: 7,
            endingOn: end,
            calendar: calendar
        ) else { return false }
        return rate >= 1.0
    }

    private struct ConsistencyKey: Hashable {
        let habitId: UUID
        let day: Date
    }
}
