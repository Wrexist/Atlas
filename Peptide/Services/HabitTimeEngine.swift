import Foundation

/// When the user usually ticks each habit off, so its reminder rings a
/// little before instead of at a time that no longer fits. Learns like
/// the meal times (`WorkLearningEngine`): the last four weeks, workdays
/// and days off apart, a few days of each before a time counts, and only
/// while "Learn from you" is on in the work hours. Only a small move is
/// taken, silently, through `LearnedTimeEngine`'s rule; habits have no
/// question to answer, so a bigger gap keeps the user's own time. Ticks
/// from before the user last picked the time teach nothing, so a time
/// set by hand holds until the habit has been done a few days since.
enum HabitTimeEngine {
    /// The reminder rings this long before the usual tick.
    static let leadMinutes = 15
    /// The furthest a learned time moves the user's own without asking.
    static let silentMinutes = 30
    /// A tick this close to the usual time counts as the usual.
    static let steadyMinutes = IgnoredReminderEngine.steadyMinutes

    /// Where a habit's reminder starts from on each kind of day, before
    /// work, other reminders and doses move it.
    struct Starts: Equatable, Sendable {
        let workday: Int
        let dayOff: Int

        func minute(workday isWorkday: Bool) -> Int {
            isWorkday ? workday : dayOff
        }
    }

    /// The reminder minute on workdays and days off: the user's own,
    /// `planned`, unless learning is on and a usual tick time a little
    /// later or earlier than it was found.
    static func starts(
        for habit: Habit,
        planned: Int,
        entries: [HabitEntry],
        schedule: WorkSchedule?,
        now: Date,
        calendar: Calendar
    ) -> Starts {
        guard let schedule, schedule.isEnabled, schedule.learns else {
            return Starts(workday: planned, dayOff: planned)
        }
        let ticks = tickTimes(for: habit, entries: entries, now: now, calendar: calendar)
        func start(workday: Bool) -> Int {
            let day = ticks.filter { WorkLearningEngine.isWorkday($0, schedule: schedule, calendar: calendar) == workday }
            guard let usual = usualMinute(day, calendar: calendar) else { return planned }
            return learnedStart(usual: usual, planned: planned, key: LearnedTimeEngine.key(habit: habit.id, workday: workday), schedule: schedule)
        }
        return Starts(workday: start(workday: true), dayOff: start(workday: false))
    }

    /// The ring for a usual tick at `usual`. A tick within the lead after
    /// the user's own time means that reminder already works, so it
    /// stays. Otherwise the ring goes `leadMinutes` before the usual tick,
    /// held within `silentMinutes` of the user's own time: ticks that
    /// follow a moved ring then settle there instead of pulling it a
    /// little earlier each time and snapping back past the limit.
    static func learnedStart(usual: Int, planned: Int, key: String, schedule: WorkSchedule) -> Int {
        let offset = signedOffset(from: planned, to: usual)
        if (0...leadMinutes).contains(offset) { return planned }
        let decision = LearnedTimeEngine.decision(
            learned: usual, planned: planned, key: key, schedule: schedule, ask: silentMinutes + leadMinutes + 1
        )
        guard decision == .use else { return planned }
        let shift = min(max(offset - leadMinutes, -silentMinutes), silentMinutes)
        return (planned + shift + dayMinutes) % dayMinutes
    }

    /// Minutes from `planned` to `usual`, the short way round midnight:
    /// negative when the habit is usually done earlier.
    private static func signedOffset(from planned: Int, to usual: Int) -> Int {
        let gap = ((usual - planned) % dayMinutes + dayMinutes) % dayMinutes
        return gap > dayMinutes / 2 ? gap - dayMinutes : gap
    }

    /// When the habit was done in the learning window, since the user
    /// last picked its time.
    static func tickTimes(for habit: Habit, entries: [HabitEntry], now: Date, calendar: Calendar) -> [Date] {
        let windowStart = calendar.date(
            byAdding: .day, value: -WorkLearningEngine.windowDays, to: calendar.startOfDay(for: now)
        ) ?? now
        let since = max(windowStart, habit.reminderSetAt ?? .distantPast)
        return entries
            .filter { $0.habitId == habit.id && HabitsService.isComplete($0, habit: habit) }
            .compactMap(\.loggedAt)
            .filter { $0 >= since && $0 <= now }
    }

    /// The middle of each day's tick, once there are enough days and
    /// most of them sit close to it; nil while too few or too scattered.
    static func usualMinute(_ ticks: [Date], calendar: Calendar) -> Int? {
        let firstPerDay = Dictionary(grouping: ticks) { calendar.startOfDay(for: $0) }.values.compactMap { $0.min() }
        let minutes = firstPerDay.map { calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0) }
        guard minutes.count >= WorkLearningEngine.minimumMealDays,
              let middle = circularMedian(minutes)
        else { return nil }
        let steady = minutes.filter { LearnedTimeEngine.distance($0, middle) <= steadyMinutes }.count
        guard steady * 4 >= minutes.count * 3 else { return nil }
        return Int((Double(middle) / 5).rounded()) * 5 % dayMinutes
    }

    /// The median the short way round midnight: every tick unwrapped
    /// next to the one closest to all the others, so 23:55 and 00:05
    /// meet at midnight instead of noon.
    private static func circularMedian(_ minutes: [Int]) -> Int? {
        let spread = { (anchor: Int) in minutes.reduce(0) { $0 + LearnedTimeEngine.distance($1, anchor) } }
        guard let anchor = minutes.min(by: { spread($0) < spread($1) }),
              let middle = WorkLearningEngine.median(minutes.map { anchor + signedOffset(from: anchor, to: $0) })
        else { return nil }
        return (middle % dayMinutes + dayMinutes) % dayMinutes
    }

    private static let dayMinutes = 24 * 60
}
