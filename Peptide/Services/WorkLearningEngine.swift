import Foundation

/// What four weeks of sleep, meals and workouts say about the user's day
/// around work: how much they sleep when nothing wakes them, how long
/// they take from waking to leaving, and when they eat and train on a
/// workday. The work hours plan on it, so a bedtime and a moved
/// reminder follow the user instead of a guess. Pure, so each finding
/// is pinned by a test.
enum WorkLearningEngine {
    static let windowDays = 28
    /// Fewest nights before a day off for a sleep need of its own.
    static let minimumFreeNights = 3
    /// Fewest nights in all to fall back on.
    static let minimumNights = 5
    static let minimumMornings = 3
    /// Fewest workdays a meal was logged on before its time counts.
    static let minimumMealDays = 4
    static let minimumWorkouts = 3

    static let sleepRange = 360...600
    static let morningRange = 15...180
    /// A wake this long before leaving or longer isn't a work morning.
    private static let longestMorning = 240
    private static let shortestMorning = 10

    static func learn(
        schedule: WorkSchedule,
        nights: [SleepScoreEngine.Night],
        meals: [(date: Date, category: MealCategory)],
        workouts: [Date],
        now: Date,
        calendar: Calendar
    ) -> WorkSchedule.Learned {
        let since = calendar.date(byAdding: .day, value: -windowDays, to: calendar.startOfDay(for: now)) ?? now
        let recent = nights.filter { $0.end >= since && $0.end <= now }
        var times = mealTimes(schedule: schedule, meals: meals.filter { $0.date >= since && $0.date <= now }, calendar: calendar)
        if let workout = workoutTime(schedule: schedule, starts: workouts.filter { $0 >= since && $0 <= now }, calendar: calendar) {
            times[DailyReminderKind.workout.rawValue] = workout
        }
        return WorkSchedule.Learned(
            sleepMinutes: sleepNeed(schedule: schedule, nights: recent, calendar: calendar),
            morningMinutes: morning(schedule: schedule, nights: recent, calendar: calendar),
            workdayTimes: times,
            nights: recent.count,
            learnedAt: now
        )
    }

    // MARK: - Sleep

    /// Sleep on nights before a day off, when the user wakes on their
    /// own; all nights when there are too few of those.
    static func sleepNeed(schedule: WorkSchedule, nights: [SleepScoreEngine.Night], calendar: Calendar) -> Int? {
        let free = nights.filter { isFreeMorning(wakeDay(of: $0, calendar: calendar), schedule: schedule, calendar: calendar) }
        let picked = free.count >= minimumFreeNights ? free : nights
        guard picked.count >= minimumFreeNights, picked == free || picked.count >= minimumNights,
              let middle = median(picked.map { Int($0.asleep / 60) })
        else { return nil }
        return clamp(rounded(middle, to: 15), to: sleepRange)
    }

    /// Waking to leaving on workday mornings.
    static func morning(schedule: WorkSchedule, nights: [SleepScoreEngine.Night], calendar: Calendar) -> Int? {
        let gaps = nights.compactMap { night -> Int? in
            let day = wakeDay(of: night, calendar: calendar)
            guard let shift = schedule.shift(on: day, calendar: calendar) else { return nil }
            let gap = shift.start - schedule.commuteMinutes - minuteOfDay(night.end, calendar: calendar)
            return (shortestMorning...longestMorning).contains(gap) ? gap : nil
        }
        guard gaps.count >= minimumMornings, let middle = median(gaps) else { return nil }
        return clamp(rounded(middle, to: 5), to: morningRange)
    }

    /// No shift on the wake day and none from the night before running
    /// into it.
    private static func isFreeMorning(_ day: Date, schedule: WorkSchedule, calendar: Calendar) -> Bool {
        guard schedule.shift(on: day, calendar: calendar) == nil else { return false }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        return !(schedule.shift(on: yesterday, calendar: calendar)?.isOvernight ?? false)
    }

    private static func wakeDay(of night: SleepScoreEngine.Night, calendar: Calendar) -> Date {
        calendar.startOfDay(for: night.end)
    }

    // MARK: - Workday times

    /// The usual minute of each meal on workdays: each day's first log
    /// of it, the middle of those.
    static func mealTimes(
        schedule: WorkSchedule,
        meals: [(date: Date, category: MealCategory)],
        calendar: Calendar
    ) -> [String: Int] {
        var result: [String: Int] = [:]
        for kind in DailyReminderKind.allCases {
            guard let category = kind.mealCategory else { continue }
            let dates = meals.filter { $0.category == category }.map { $0.date }
            let byDay = Dictionary(grouping: dates) { calendar.startOfDay(for: $0) }
            let firstPerDay: [Date] = byDay
                .filter { schedule.shift(on: $0.key, calendar: calendar) != nil }
                .compactMap { $0.value.min() }
            guard firstPerDay.count >= minimumMealDays,
                  let middle = median(firstPerDay.map { minuteOfDay($0, calendar: calendar) })
            else { continue }
            result[kind.rawValue] = rounded(middle, to: 5)
        }
        return result
    }

    /// When workouts on workdays usually start.
    static func workoutTime(schedule: WorkSchedule, starts: [Date], calendar: Calendar) -> Int? {
        let onWorkdays = starts.filter { schedule.shift(on: calendar.startOfDay(for: $0), calendar: calendar) != nil }
        guard onWorkdays.count >= minimumWorkouts,
              let middle = median(onWorkdays.map { minuteOfDay($0, calendar: calendar) })
        else { return nil }
        return rounded(middle, to: 15)
    }

    // MARK: - Maths

    static func median(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    private static func rounded(_ value: Int, to step: Int) -> Int {
        Int((Double(value) / Double(step)).rounded()) * step
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
