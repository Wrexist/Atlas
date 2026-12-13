import Foundation

/// What four weeks of sleep, meals and workouts say about the user's day
/// around work: how much they sleep when nothing wakes them, how long
/// they take from waking to leaving, and when they weigh in, eat and
/// train, on workdays and on days off apart. The work hours plan on it,
/// so a bedtime and a reminder follow the user instead of a guess.
/// Pure, so each finding is pinned by a test.
enum WorkLearningEngine {
    static let windowDays = 28
    /// Fewest nights before a day off for a sleep need of its own.
    static let minimumFreeNights = 3
    /// Fewest nights in all to fall back on.
    static let minimumNights = 5
    static let minimumMornings = 3
    /// Fewest days of one kind a meal or weigh-in was logged on before
    /// its time counts.
    static let minimumMealDays = 4
    /// Fewest workouts on one kind of day before their time counts: the
    /// Now card plans the day's workout on it.
    static let minimumWorkouts = 5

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
        weighIns: [Date] = [],
        now: Date,
        calendar: Calendar
    ) -> WorkSchedule.Learned {
        let since = calendar.date(byAdding: .day, value: -windowDays, to: calendar.startOfDay(for: now)) ?? now
        let window = since...now
        let recent = nights.filter { window.contains($0.end) }
        let recentMeals = meals.filter { window.contains($0.date) }
        let recentWorkouts = workouts.filter { window.contains($0) }
        let recentWeighIns = weighIns.filter { window.contains($0) }
        var progress: [String: Int] = [:]
        /// Counts a finding still missing, once there is anything to count.
        func track(_ key: String, _ count: Int, found: Bool) {
            if !found, count > 0 { progress[key] = count }
        }
        func times(workday: Bool) -> [String: Int] {
            let onDay: (Date) -> Bool = { isWorkday($0, schedule: schedule, calendar: calendar) == workday }
            let dayMeals = recentMeals.filter { onDay($0.date) }
            let dayWorkouts = recentWorkouts.filter(onDay)
            let dayWeighIns = recentWeighIns.filter(onDay)
            var times = mealTimes(meals: dayMeals, calendar: calendar)
            times[DailyReminderKind.workout.rawValue] = workoutTime(starts: dayWorkouts, calendar: calendar)
            times[DailyReminderKind.weighIn.rawValue] = firstOfDayTime(dayWeighIns, calendar: calendar)
            for kind in DailyReminderKind.allCases {
                let count = switch kind {
                case .workout: dayWorkouts.count
                case .weighIn: dayCount(dayWeighIns, calendar: calendar)
                case .breakfast, .lunch, .dinner: dayCount(dayMeals.filter { $0.category == kind.mealCategory }.map(\.date), calendar: calendar)
                }
                track(ProgressKey.time(kind, workday: workday), count, found: times[kind.rawValue] != nil)
            }
            return times
        }
        let beforeWork = recent.filter { isWorkday($0.end, schedule: schedule, calendar: calendar) }
        let beforeOff = recent.filter { !isWorkday($0.end, schedule: schedule, calendar: calendar) }
        let sleepFound = sleepNeed(schedule: schedule, nights: recent, calendar: calendar)
        let morningFound = morning(schedule: schedule, nights: recent, calendar: calendar)
        let workBedtimeFound = bedtime(nights: beforeWork, calendar: calendar)
        let offBedtimeFound = bedtime(nights: beforeOff, calendar: calendar)
        track(ProgressKey.sleep, recent.count, found: sleepFound != nil)
        track(ProgressKey.morning, morningGaps(schedule: schedule, nights: recent, calendar: calendar).count, found: morningFound != nil)
        track(ProgressKey.workBedtime, bedtimeStarts(beforeWork, calendar: calendar).count, found: workBedtimeFound != nil)
        track(ProgressKey.offBedtime, bedtimeStarts(beforeOff, calendar: calendar).count, found: offBedtimeFound != nil)
        let workdayTimes = times(workday: true)
        let dayOffTimes = times(workday: false)
        return WorkSchedule.Learned(
            sleepMinutes: sleepFound,
            morningMinutes: morningFound,
            workdayTimes: workdayTimes,
            dayOffTimes: dayOffTimes,
            workBedtime: workBedtimeFound,
            offBedtime: offBedtimeFound,
            progress: progress,
            nights: recent.count,
            learnedAt: now
        )
    }

    /// Keys of `WorkSchedule.Learned.progress`.
    enum ProgressKey {
        static let sleep = "sleep"
        static let morning = "morning"
        static let workBedtime = "workBedtime"
        static let offBedtime = "offBedtime"

        static func time(_ kind: DailyReminderKind, workday: Bool) -> String {
            (workday ? "workday." : "off.") + kind.rawValue
        }
    }

    /// How many a finding needs before it counts: nights for sleep,
    /// mornings, workouts, or days for a meal or weigh-in.
    static func needed(for key: String) -> Int {
        if key == ProgressKey.sleep { return minimumNights }
        if key == ProgressKey.morning { return minimumMornings }
        if [ProgressKey.workBedtime, ProgressKey.offBedtime].contains(key) { return minimumFreeNights }
        let workouts = [true, false].map { ProgressKey.time(.workout, workday: $0) }
        return workouts.contains(key) ? minimumWorkouts : minimumMealDays
    }

    /// Whether work takes up part of the day containing `date`: its own
    /// shift, or last night's running into it. The same test the
    /// reminders use to pick a workday time.
    static func isWorkday(_ date: Date, schedule: WorkSchedule, calendar: Calendar) -> Bool {
        !WorkScheduleEngine.blocks(on: calendar.startOfDay(for: date), schedule: schedule, calendar: calendar).isEmpty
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

    /// When sleep usually starts, on the evening's clock: 00:30 reads
    /// as 1470. Sleep that starts in daytime, after a night shift, is no
    /// bedtime and is left out.
    static func bedtime(nights: [SleepScoreEngine.Night], calendar: Calendar) -> Int? {
        let starts = bedtimeStarts(nights, calendar: calendar)
        guard starts.count >= minimumFreeNights, let middle = median(starts) else { return nil }
        return rounded(middle, to: 15)
    }

    private static func bedtimeStarts(_ nights: [SleepScoreEngine.Night], calendar: Calendar) -> [Int] {
        nights.compactMap { night -> Int? in
            let minute = minuteOfDay(night.start, calendar: calendar)
            let evening = minute < 12 * 60 ? minute + 24 * 60 : minute
            return bedtimeRange.contains(evening) ? evening : nil
        }
    }

    /// 19:00 to 05:00 on the evening's clock.
    static let bedtimeRange = (19 * 60)...(29 * 60)

    /// Waking to leaving on workday mornings.
    static func morning(schedule: WorkSchedule, nights: [SleepScoreEngine.Night], calendar: Calendar) -> Int? {
        let gaps = morningGaps(schedule: schedule, nights: nights, calendar: calendar)
        guard gaps.count >= minimumMornings, let middle = median(gaps) else { return nil }
        return clamp(rounded(middle, to: 5), to: morningRange)
    }

    private static func morningGaps(schedule: WorkSchedule, nights: [SleepScoreEngine.Night], calendar: Calendar) -> [Int] {
        nights.compactMap { night -> Int? in
            let day = wakeDay(of: night, calendar: calendar)
            guard let shift = schedule.shift(on: day, calendar: calendar) else { return nil }
            let gap = shift.start - schedule.commuteMinutes - minuteOfDay(night.end, calendar: calendar)
            return (shortestMorning...longestMorning).contains(gap) ? gap : nil
        }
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

    // MARK: - Usual times

    /// The usual minute of each meal on the days given: each day's first
    /// log of it, the middle of those.
    static func mealTimes(meals: [(date: Date, category: MealCategory)], calendar: Calendar) -> [String: Int] {
        var result: [String: Int] = [:]
        for kind in DailyReminderKind.allCases {
            guard let category = kind.mealCategory else { continue }
            result[kind.rawValue] = firstOfDayTime(meals.filter { $0.category == category }.map(\.date), calendar: calendar)
        }
        return result
    }

    /// When workouts usually start.
    static func workoutTime(starts: [Date], calendar: Calendar) -> Int? {
        guard starts.count >= minimumWorkouts,
              let middle = median(starts.map { minuteOfDay($0, calendar: calendar) })
        else { return nil }
        return rounded(middle, to: 15)
    }

    /// The middle of each day's earliest time, once there are enough
    /// days: the usual first meal of a slot, or the first weigh-in.
    private static func dayCount(_ dates: [Date], calendar: Calendar) -> Int {
        Set(dates.map { calendar.startOfDay(for: $0) }).count
    }

    private static func firstOfDayTime(_ dates: [Date], calendar: Calendar) -> Int? {
        let firstPerDay = Dictionary(grouping: dates) { calendar.startOfDay(for: $0) }.values.compactMap { $0.min() }
        guard firstPerDay.count >= minimumMealDays,
              let middle = median(firstPerDay.map { minuteOfDay($0, calendar: calendar) })
        else { return nil }
        return rounded(middle, to: 5)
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
