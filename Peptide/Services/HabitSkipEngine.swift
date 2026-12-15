import Foundation

/// "Not today" and the evening's open habits. One skip per habit in any
/// seven days in a row, so letting a day go stays a relief valve and
/// never becomes the habit itself.
enum HabitSkipEngine {

    /// The rolling window one skip covers: the day itself and the six
    /// before it.
    static let windowDays = 7

    /// Most habits the close of the day asks about.
    static let closeDayLimit = 4

    /// True when `habit` can be let go on `day`: it's due by its own
    /// schedule, isn't done, and no other day in the window was skipped.
    /// A times-per-week habit is never owed on a given day, so it has
    /// nothing to let go.
    static func canSkip(_ habit: Habit, entries: [HabitEntry], on day: Date, calendar: Calendar = .current) -> Bool {
        guard !habit.schedule.countsStreakInWeeks,
              habit.schedule.isDue(on: day, calendar: calendar),
              !isDone(habit, entries: entries, on: day, calendar: calendar)
        else { return false }
        return !skippedInWindow(habit, entries: entries, endingOn: day, calendar: calendar)
    }

    /// True when a day in the window ending on `day` was already let go,
    /// `day` itself included.
    static func skippedInWindow(_ habit: Habit, entries: [HabitEntry], endingOn day: Date, calendar: Calendar = .current) -> Bool {
        let end = calendar.startOfDay(for: day)
        guard let start = calendar.date(byAdding: .day, value: -(windowDays - 1), to: end) else { return false }
        return entries.contains { entry in
            guard entry.habitId == habit.id, entry.isSkipped else { return false }
            let entryDay = calendar.startOfDay(for: entry.date)
            return entryDay >= start && entryDay <= end
        }
    }

    /// The habits still open at the close of `day`: due that day, not
    /// done, not let go and not paused, in list order, at most
    /// `closeDayLimit`. Weekly habits stay out, as `canSkip` explains.
    static func openAtClose(
        habits: [Habit],
        entries: [HabitEntry],
        pausedDayKeys: Set<String> = [],
        on day: Date,
        calendar: Calendar = .current
    ) -> [Habit] {
        guard !pausedDayKeys.contains(StreakFreezeService.dayKey(for: day, calendar: calendar)) else { return [] }
        let open = habits.filter { habit in
            guard !habit.archived, !habit.schedule.countsStreakInWeeks,
                  calendar.startOfDay(for: habit.createdAt) <= calendar.startOfDay(for: day)
            else { return false }
            let summary = HabitsService.summary(for: habit, entries: entries, on: day, calendar: calendar)
            return summary.isDueToday && !summary.isCompletedToday
        }
        return Array(open.prefix(closeDayLimit))
    }

    private static func isDone(_ habit: Habit, entries: [HabitEntry], on day: Date, calendar: Calendar) -> Bool {
        entries.contains {
            $0.habitId == habit.id && calendar.isDate($0.date, inSameDayAs: day) && HabitsService.isComplete($0, habit: habit)
        }
    }
}
