import Foundation

/// Which meal, weigh-in or workout reminder the user keeps letting pass,
/// and what to offer instead. iOS tells Atlas when a notification is
/// opened or answered, never when it is ignored, so a ring also counts as
/// answered when the thing it asks for was logged within `actionWindow`
/// of it. It only suggests: nothing moves or goes quiet until the user
/// picks it. Doses never take part; only `DailyReminderKind`s do.
enum IgnoredReminderEngine {
    /// How long rings and opens are kept: long enough for a weekly
    /// workout reminder to ring `recentRings` times.
    static let windowDays = 56
    /// The rings one suggestion is judged on.
    static let recentRings = 7
    /// Of those, how many must have gone unanswered.
    static let ignoredNeeded = 6
    /// A log this close to a ring, either side, answers it.
    static let actionWindow: TimeInterval = 90 * 60
    /// How long Keep holds a suggestion back.
    static let keepDays = 30
    /// Fewest skipped days with a later log before a new time is offered.
    static let minimumDays = WorkLearningEngine.minimumMealDays
    /// A day this close to the usual time counts as the usual.
    static let steadyMinutes = 45

    /// A reminder in the plan as it was handed to iOS.
    struct Planned: Codable, Equatable, Sendable {
        let kind: DailyReminderKind
        /// Its next ring.
        let date: Date
        /// Days between rings while it repeats; 0 for a one-shot.
        let step: Int
        /// The time the user set, minutes after midnight.
        let planned: Int
    }

    /// A ring that happened, or one the user opened.
    struct Ring: Codable, Equatable, Sendable {
        let kind: DailyReminderKind
        let date: Date
        /// The time the user set when it rang; nil for an open.
        var planned: Int?
    }

    struct Log: Codable, Equatable, Sendable {
        var rings: [Ring] = []
        var opened: [Ring] = []
        /// The last plan, still to ring.
        var pending: [Planned] = []
        /// `DailyReminderKind.rawValue` to the end of its Keep.
        var keptUntil: [String: Date] = [:]
    }

    struct Suggestion: Equatable, Identifiable, Sendable {
        let kind: DailyReminderKind
        /// The time the user set, minutes after midnight.
        let planned: Int
        /// When the user usually does it instead; nil when that isn't
        /// steady enough to offer.
        let moveTo: Int?

        var id: String { kind.rawValue }
    }

    // MARK: - Recording

    /// The plan just handed to iOS. What the last plan had due by `now`
    /// rang, as nothing removed it in between: every re-plan comes
    /// through here.
    static func replanned(_ log: Log, plan: [Planned], now: Date, calendar: Calendar) -> Log {
        var next = log
        for ring in log.pending.flatMap({ rings(of: $0, through: now, calendar: calendar) }) where !next.rings.contains(ring) {
            next.rings.append(ring)
        }
        next.pending = plan.filter { $0.date > now }
        return pruned(next, now: now, calendar: calendar)
    }

    /// The plan just handed to iOS while nothing is to be learned from
    /// it: learning is off or notifications are denied. What the last
    /// plan had due is dropped, not counted as rung.
    static func replannedUnheard(_ log: Log, plan: [Planned], now: Date, calendar: Calendar) -> Log {
        var next = log
        next.pending = plan.filter { $0.date > now }
        return pruned(next, now: now, calendar: calendar)
    }

    /// Every ring of `planned` from its next one through `now`, within
    /// the window.
    static func rings(of planned: Planned, through now: Date, calendar: Calendar) -> [Ring] {
        guard let since = calendar.date(byAdding: .day, value: -windowDays, to: now) else { return [] }
        var rings: [Ring] = []
        var date = planned.date
        while date <= now {
            if date >= since { rings.append(Ring(kind: planned.kind, date: date, planned: planned.planned)) }
            guard planned.step > 0, let following = calendar.date(byAdding: .day, value: planned.step, to: date) else { break }
            date = following
        }
        return rings
    }

    /// A notification the user opened or answered. Only meal, weigh-in
    /// and workout reminders are kept; a dose, snooze, supplement or habit
    /// is left out.
    static func opened(_ log: Log, requestID: String, deliveredAt: Date, now: Date, calendar: Calendar) -> Log {
        guard let kind = DailyReminderScheduler.kind(forRequestID: requestID) else { return log }
        var next = log
        next.opened.append(Ring(kind: kind, date: deliveredAt))
        return pruned(next, now: now, calendar: calendar)
    }

    /// Holds `kind`'s suggestion back for `keepDays`.
    static func kept(_ log: Log, kind: DailyReminderKind, now: Date, calendar: Calendar) -> Log {
        var next = log
        next.keptUntil[kind.rawValue] = calendar.date(byAdding: .day, value: keepDays, to: now)
        return next
    }

    private static func pruned(_ log: Log, now: Date, calendar: Calendar) -> Log {
        guard let since = calendar.date(byAdding: .day, value: -windowDays, to: now) else { return log }
        var next = log
        next.rings.removeAll { $0.date < since }
        next.opened.removeAll { $0.date < since }
        next.keptUntil = next.keptUntil.filter { $0.value > now }
        return next
    }

    // MARK: - Judging

    /// The first reminder, in `DailyReminderKind` order, worth asking
    /// about. `logs` holds when each kind's thing was logged.
    /// `pausedDayKeys` (`DayKey.compact`) are days a pause covered, after
    /// the fact too: a ring on one says nothing about its time.
    static func suggestion(
        settings: DailyReminderSettings,
        log: Log,
        logs: [DailyReminderKind: [Date]],
        pausedDayKeys: Set<String> = [],
        now: Date,
        calendar: Calendar
    ) -> Suggestion? {
        DailyReminderKind.allCases.lazy.compactMap { kind in
            Self.suggestion(
                for: kind, slot: settings.slot(kind), log: log, logs: logs[kind] ?? [],
                pausedDayKeys: pausedDayKeys, now: now, calendar: calendar
            )
        }.first
    }

    /// `kind`'s suggestion when at least `ignoredNeeded` of its last
    /// `recentRings` rings at the time now set went unanswered. Rings on
    /// paused days are left out.
    static func suggestion(
        for kind: DailyReminderKind,
        slot: DailyReminderSettings.Slot,
        log: Log,
        logs: [Date],
        pausedDayKeys: Set<String> = [],
        now: Date,
        calendar: Calendar
    ) -> Suggestion? {
        let planned = slot.hour * 60 + slot.minute
        guard slot.isEnabled, (log.keptUntil[kind.rawValue] ?? .distantPast) <= now,
              let since = calendar.date(byAdding: .day, value: -windowDays, to: now)
        else { return nil }
        let recent = log.rings
            .filter { $0.kind == kind && $0.planned == planned && $0.date >= since && $0.date <= now }
            .filter { !pausedDayKeys.contains(DayKey.compact($0.date, calendar: calendar)) }
            .filter { !wasDoneBefore($0, logs: logs, calendar: calendar) }
            .sorted { $0.date > $1.date }
            .prefix(recentRings)
        guard recent.count == recentRings else { return nil }
        let ignored = recent.filter { !isAnswered($0, opened: log.opened, logs: logs) }
        guard ignored.count >= ignoredNeeded else { return nil }
        return Suggestion(kind: kind, planned: planned, moveTo: usualTime(kind, after: Array(ignored), logs: logs, planned: planned, calendar: calendar))
    }

    /// Opened, or its thing logged within `actionWindow` either side.
    static func isAnswered(_ ring: Ring, opened: [Ring], logs: [Date]) -> Bool {
        opened.contains { $0.kind == ring.kind && abs($0.date.timeIntervalSince(ring.date)) <= actionWindow }
            || logs.contains { abs($0.timeIntervalSince(ring.date)) <= actionWindow }
    }

    /// Already logged that day well before it rang. The planner drops
    /// such a ring, so one that rang anyway says nothing. A log just
    /// after midnight that answered last night's ring doesn't count.
    static func wasDoneBefore(_ ring: Ring, logs: [Date], calendar: Calendar) -> Bool {
        let early = ring.date.addingTimeInterval(-actionWindow)
        let lastNight = ring.date.addingTimeInterval(-86_400 + actionWindow)
        return logs.contains { $0 < early && $0 > lastNight && calendar.isDate($0, inSameDayAs: ring.date) }
    }

    /// When the user did it on the days they let the reminder pass, once
    /// that is steady and far enough from `planned` to be worth a move.
    static func usualTime(_ kind: DailyReminderKind, after rings: [Ring], logs: [Date], planned: Int, calendar: Calendar) -> Int? {
        let minutes = rings.compactMap { ring in
            logs.filter { $0 > ring.date && calendar.isDate($0, inSameDayAs: ring.date) }.min()
        }.map { calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0) }
        guard minutes.count >= minimumDays, let middle = WorkLearningEngine.median(minutes) else { return nil }
        let steady = minutes.filter { LearnedTimeEngine.distance($0, middle) <= steadyMinutes }.count
        guard steady * 4 >= minutes.count * 3 else { return nil }
        let step = kind == .workout ? 15 : 5
        let rounded = Int((Double(middle) / Double(step)).rounded()) * step % (24 * 60)
        guard LearnedTimeEngine.distance(rounded, planned) >= LearnedTimeEngine.askMinutes else { return nil }
        return rounded
    }

    // MARK: - Answers

    /// The reminder moved to `minute`, still on.
    static func moving(_ settings: DailyReminderSettings, kind: DailyReminderKind, to minute: Int) -> DailyReminderSettings {
        var next = settings
        next.slots[kind] = DailyReminderSettings.Slot(isEnabled: true, hour: minute / 60, minute: minute % 60)
        return next
    }

    /// The reminder switched off, its time kept for when it comes back.
    static func turningOff(_ settings: DailyReminderSettings, kind: DailyReminderKind) -> DailyReminderSettings {
        var next = settings
        var slot = settings.slot(kind)
        slot.isEnabled = false
        next.slots[kind] = slot
        return next
    }
}
