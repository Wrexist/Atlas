import Foundation

/// One change to a habit's reminder that Atlas offers on the Habits tab,
/// read from how the user really does the habit. Nothing changes until
/// the user says yes, and nothing is ever pushed.
struct HabitSuggestion: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        /// No reminder yet, done at a steady time: ring at `minute`, a
        /// little before the `usual` tick.
        case remindAt(minute: Int, usual: Int)
        /// No reminder yet, usually done in the hour or so before bed:
        /// ring on `anchor`, with `fallback` for a day without a bedtime.
        case remindBeforeBed(anchor: HabitReminderAnchor, fallback: Int)
        /// A clock reminder far from when the habit is usually done.
        case move(from: Int, to: Int, usual: Int)
        /// No reminder and often left undone: the user picks the time.
        case pickTime

        /// Order on the tab: a time the user already keeps first, then
        /// a reminder that rings at the wrong time, then an open offer.
        var rank: Int {
            switch self {
            case .remindAt, .remindBeforeBed: return 0
            case .move: return 1
            case .pickTime: return 2
            }
        }
    }

    let habit: Habit
    let kind: Kind

    /// Stable per habit and kind, so a dismissal outlives a relaunch.
    var id: String {
        let habitID = habit.id.uuidString
        switch kind {
        case .remindAt: return "remind.\(habitID)"
        case .remindBeforeBed: return "bed.\(habitID)"
        case .move: return "move.\(habitID)"
        case .pickTime: return "nudge.\(habitID)"
        }
    }

    /// The habit with the suggestion taken. Nil for `pickTime`, which
    /// opens the editor instead.
    func applied(now: Date) -> Habit? {
        var updated = habit
        switch kind {
        case .remindAt(let minute, _):
            updated.reminderTime = Habit.reminderTime(hour: minute / 60, minute: minute % 60)
            updated.reminderAnchor = nil
        case .remindBeforeBed(let anchor, let fallback):
            updated.reminderTime = Habit.reminderTime(hour: fallback / 60, minute: fallback % 60)
            updated.reminderAnchor = anchor
        case .move(_, let target, _):
            updated.reminderTime = Habit.reminderTime(hour: target / 60, minute: target % 60)
        case .pickTime:
            return nil
        }
        updated.reminderSetAt = now
        return updated
    }
}

/// Which reminder changes to offer, best first. Only from data: a habit
/// never done, a routine pause, a reminder tied to the day and a
/// suggestion the user set aside all offer nothing.
enum HabitSuggestionEngine {
    /// Due days read for a usual time.
    static let usualDueDays = 14
    /// Days done at a known time, within those, before a time counts.
    static let minimumTimedDays = 5
    /// Due days read for a habit that is often left undone.
    static let forgottenDueDays = 6
    /// A habit this new hasn't had the chance to be forgotten.
    static let forgottenMinimumAgeDays = 7
    /// A usual time this close before bedtime offers "before bed".
    static let bedtimeWindowMinutes = 90
    /// How far back due days are looked for.
    static let lookbackDays = 60
    /// "Not now" sets a suggestion aside this long.
    static let notNowDays = 7
    /// "Don't ask again" sets it aside this long.
    static let neverDays = 365

    static func suggestions(
        habits: [Habit],
        entries: [HabitEntry],
        now: Date,
        calendar: Calendar,
        work: WorkSchedule?,
        pause: RoutinePause?,
        dismissed: [String: Date],
        close: (Date) -> EveningClose? = { _ in nil }
    ) -> [HabitSuggestion] {
        guard !PauseEngine.isActive(pause, now: now) else { return [] }
        let paused = pause?.dayKeys ?? []
        let today = calendar.startOfDay(for: now)
        let bedtime = HabitAnchorEngine.bedtime(evening: today, work: work, calendar: calendar, close: close)
        let found = habits.filter { !$0.archived }.compactMap { habit -> HabitSuggestion? in
            let done = entries.filter { $0.habitId == habit.id && HabitsService.isComplete($0, habit: habit) }
            guard !done.isEmpty else { return nil }
            guard habit.reminderTime != nil else {
                return usualTime(habit, done: done, today: today, paused: paused, bedtime: bedtime, calendar: calendar)
                    ?? forgotten(
                        habit, done: done, now: now,
                        // A day let go with "Not today" wasn't forgotten.
                        paused: paused.union(HabitsService.skippedDayKeys(for: habit, entries: entries, calendar: calendar)),
                        calendar: calendar
                    )
            }
            guard habit.reminderAnchor == nil else { return nil }
            return moved(habit, done: done, now: now, calendar: calendar)
        }
        return found
            .filter { (dismissed[$0.id] ?? .distantPast) <= now }
            .enumerated()
            .sorted { ($0.element.kind.rank, $0.offset) < ($1.element.kind.rank, $1.offset) }
            .map(\.element)
    }

    /// When a suggestion set aside now for `days` comes back.
    static func dismissedUntil(now: Date, days: Int, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: days, to: now) ?? now.addingTimeInterval(TimeInterval(days) * 86_400)
    }

    /// "Before bed" for a habit usually done at `usual`, when that falls
    /// within `bedtimeWindowMinutes` before `bedtime`: the offered offset
    /// nearest to ringing `HabitTimeEngine.leadMinutes` before it.
    static func beforeBedAnchor(usual: Int, bedtime: Int) -> HabitReminderAnchor? {
        let gap = wrapped(bedtime - usual)
        guard gap <= bedtimeWindowMinutes else { return nil }
        let wanted = gap + HabitTimeEngine.leadMinutes
        let offset = HabitReminderAnchor.offsetChoices.min { abs($0 - wanted) < abs($1 - wanted) } ?? 30
        return .beforeBed(minutes: offset)
    }

    /// The habit's last `count` due days before today, newest first,
    /// leaving out paused days and days before it was made.
    static func pastDueDays(_ habit: Habit, count: Int, today: Date, paused: Set<String>, calendar: Calendar) -> [Date] {
        let created = calendar.startOfDay(for: habit.createdAt)
        var days: [Date] = []
        for back in 1...lookbackDays {
            guard days.count < count,
                  let shifted = calendar.date(byAdding: .day, value: -back, to: today)
            else { break }
            let day = calendar.startOfDay(for: shifted)
            guard day >= created else { break }
            if habit.schedule.isDue(on: day, calendar: calendar),
               !paused.contains(DayKey.compact(day, calendar: calendar)) {
                days.append(day)
            }
        }
        return days
    }

    // MARK: - Kinds

    /// No reminder, done at a steady time on enough recent due days.
    private static func usualTime(
        _ habit: Habit,
        done: [HabitEntry],
        today: Date,
        paused: Set<String>,
        bedtime: Int?,
        calendar: Calendar
    ) -> HabitSuggestion? {
        let days = Set(pastDueDays(habit, count: usualDueDays, today: today, paused: paused, calendar: calendar))
        let ticks = done
            .filter { days.contains(calendar.startOfDay(for: $0.date)) }
            .compactMap(\.loggedAt)
        guard ticks.count >= minimumTimedDays,
              let usual = HabitTimeEngine.usualMinute(ticks, calendar: calendar)
        else { return nil }
        let minute = wrapped(usual - HabitTimeEngine.leadMinutes)
        if let bedtime, let anchor = beforeBedAnchor(usual: usual, bedtime: bedtime) {
            return HabitSuggestion(habit: habit, kind: .remindBeforeBed(anchor: anchor, fallback: minute))
        }
        return HabitSuggestion(habit: habit, kind: .remindAt(minute: minute, usual: usual))
    }

    /// A clock reminder further from the usual tick than the learned
    /// time moves on its own (`HabitTimeEngine.silentMinutes`).
    private static func moved(_ habit: Habit, done: [HabitEntry], now: Date, calendar: Calendar) -> HabitSuggestion? {
        guard let planned = habit.reminderMinute(calendar: calendar) else { return nil }
        let ticks = HabitTimeEngine.tickTimes(for: habit, entries: done, now: now, calendar: calendar)
        guard ticks.count >= minimumTimedDays,
              let usual = HabitTimeEngine.usualMinute(ticks, calendar: calendar)
        else { return nil }
        let target = wrapped(usual - HabitTimeEngine.leadMinutes)
        guard LearnedTimeEngine.distance(target, planned) > HabitTimeEngine.silentMinutes else { return nil }
        return HabitSuggestion(habit: habit, kind: .move(from: planned, to: target, usual: usual))
    }

    /// No reminder, a week old or more, and done on fewer than half of
    /// its last due days. A per-week habit is left out: its off days are
    /// not forgotten ones.
    private static func forgotten(
        _ habit: Habit,
        done: [HabitEntry],
        now: Date,
        paused: Set<String>,
        calendar: Calendar
    ) -> HabitSuggestion? {
        guard !habit.schedule.countsStreakInWeeks,
              let weekAgo = calendar.date(byAdding: .day, value: -forgottenMinimumAgeDays, to: now),
              habit.createdAt <= weekAgo
        else { return nil }
        let today = calendar.startOfDay(for: now)
        let days = pastDueDays(habit, count: forgottenDueDays, today: today, paused: paused, calendar: calendar)
        guard days.count == forgottenDueDays else { return nil }
        let doneDays = Set(done.map { calendar.startOfDay(for: $0.date) })
        let kept = days.filter { doneDays.contains($0) }.count
        guard kept * 2 < forgottenDueDays else { return nil }
        return HabitSuggestion(habit: habit, kind: .pickTime)
    }

    private static func wrapped(_ minute: Int) -> Int {
        (minute % dayMinutes + dayMinutes) % dayMinutes
    }

    private static let dayMinutes = 24 * 60
}

/// Suggestions the user set aside, by id, with when each comes back. On
/// this device only: a set-aside suggestion showing again on another
/// device costs one tap.
enum HabitSuggestionDismissals {
    private static let key = "atlas.habitSuggestions.dismissed.v1"

    /// The ones still set aside at `now`.
    static func load(now: Date = Date(), defaults: UserDefaults = .standard) -> [String: Date] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: Date].self, from: data)
        else { return [:] }
        return decoded.filter { $0.value > now }
    }

    /// Sets `id` aside for `days` days and returns what is set aside now.
    @discardableResult
    static func dismiss(
        _ id: String,
        days: Int,
        now: Date = Date(),
        calendar: Calendar = .current,
        defaults: UserDefaults = .standard
    ) -> [String: Date] {
        var current = load(now: now, defaults: defaults)
        current[id] = HabitSuggestionEngine.dismissedUntil(now: now, days: days, calendar: calendar)
        if let data = try? JSONEncoder().encode(current) {
            defaults.set(data, forKey: key)
        }
        return current
    }
}
