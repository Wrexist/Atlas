import Foundation

/// The two budgets the non-medication reminders share; doses are never
/// capped, moved or dropped by either (see `docs/reminder-cap-design.md`).
///
/// The daily cap limits how many moments a weekday rings. Every reminder
/// stays a repeating trigger, so nothing stops when Atlas isn't opened;
/// a supplement or habit past the cap rings with the nearest moment
/// that day instead.
///
/// The pending guard keeps everything Atlas plans within
/// `plannedLimit` of iOS's 64 pending requests, giving doses their slots
/// first and shrinking the lowest-ranked source when room runs out.
enum ReminderBudgetEngine {
    // MARK: - Daily cap

    /// Highest first. Workout, meals and weigh-in are the fixed anchors;
    /// only supplements, habits and the rest move to fit the cap.
    enum Priority: Int, Comparable, Sendable {
        case dose, workout, meal, weighIn, supplement, habit, other

        static func < (lhs: Priority, rhs: Priority) -> Bool { lhs.rawValue < rhs.rawValue }

        var isMovable: Bool { self >= .supplement }

        init(_ kind: DailyReminderKind) {
            switch kind {
            case .workout: self = .workout
            case .breakfast, .lunch, .dinner: self = .meal
            case .weighIn: self = .weighIn
            }
        }
    }

    /// One reminder ringing at `minute` on `weekday` (Calendar, 1 = Sunday).
    struct Item: Hashable, Sendable {
        let priority: Priority
        let weekday: Int
        let minute: Int
    }

    struct Plan: Equatable, Sendable {
        /// No cap: every reminder keeps its time.
        static let off = Plan(targets: [:], moments: [:])

        /// Where each moved reminder rings instead.
        let targets: [Item: Int]
        /// Non-medication moments per weekday after the cap.
        let moments: [Int: Int]

        func minute(for priority: Priority, weekday: Int, minute: Int) -> Int {
            targets[Item(priority: priority, weekday: weekday, minute: minute)] ?? minute
        }
    }

    /// The choices in Settings; nil is off.
    static let capChoices = [4, 5, 6, 8]

    /// Walks each weekday in priority order. Doses never count and are
    /// never joined. Fixed kinds always keep their moment. A movable one
    /// joins a minute that already rings, takes a new moment while the
    /// day is under `cap`, and past it moves to the nearest kept moment
    /// (the earlier on a tie) that isn't within the dose cooldown. With
    /// nowhere to go it keeps its own time: over the cap, never dropped.
    static func plan(_ items: [Item], cap: Int?) -> Plan {
        guard let cap else { return .off }
        var targets: [Item: Int] = [:]
        var moments: [Int: Int] = [:]
        for weekday in Set(items.map(\.weekday)) {
            let day = Set(items.filter { $0.weekday == weekday })
            let doses = day.filter { $0.priority == .dose }.map(\.minute)
            let ordered = day
                .filter { $0.priority != .dose }
                .sorted { ($0.priority.rawValue, $0.minute) < ($1.priority.rawValue, $1.minute) }
            var kept: [Int] = []
            for item in ordered where !kept.contains(item.minute) {
                if !item.priority.isMovable || kept.count < cap {
                    kept.append(item.minute)
                } else if let target = nearest(to: item.minute, in: kept.filter { !isNearDose($0, doses: doses) }) {
                    targets[item] = target
                } else {
                    kept.append(item.minute)
                }
            }
            moments[weekday] = kept.count
        }
        return Plan(targets: targets, moments: moments)
    }

    /// The weekdays and minute each trigger rings: an every-day repeat on
    /// all seven, a weekly repeat on its weekday, a one-shot (a skipped
    /// day or a day moved around work) on the day it fires.
    static func items(
        for triggers: [ReminderTriggerEngine.Trigger],
        priority: Priority,
        calendar: Calendar
    ) -> [Item] {
        triggers.flatMap { trigger -> [Item] in
            let weekdays = trigger.repeats
                ? trigger.components.weekday.map { [$0] } ?? Array(1...7)
                : [calendar.component(.weekday, from: trigger.nextFireDate)]
            return weekdays.map { Item(priority: priority, weekday: $0, minute: minuteOfDay(trigger)) }
        }
    }

    /// `triggers` moved to `plan`'s times. An every-day repeat moved on
    /// some weekdays only becomes one weekly repeat per weekday; a
    /// one-shot keeps its time when the new one has already passed.
    static func applied(
        _ triggers: [ReminderTriggerEngine.Trigger],
        priority: Priority,
        plan: Plan,
        now: Date,
        calendar: Calendar
    ) -> [ReminderTriggerEngine.Trigger] {
        guard !plan.targets.isEmpty else { return triggers }
        return triggers.flatMap { applied($0, priority: priority, plan: plan, now: now, calendar: calendar) }
    }

    private static func applied(
        _ trigger: ReminderTriggerEngine.Trigger,
        priority: Priority,
        plan: Plan,
        now: Date,
        calendar: Calendar
    ) -> [ReminderTriggerEngine.Trigger] {
        let planned = minuteOfDay(trigger)
        guard trigger.repeats else {
            let weekday = calendar.component(.weekday, from: trigger.nextFireDate)
            let target = plan.minute(for: priority, weekday: weekday, minute: planned)
            guard target != planned,
                  let date = calendar.date(bySettingHour: target / 60, minute: target % 60, second: 0, of: trigger.nextFireDate),
                  date > now
            else { return [trigger] }
            return [ReminderTriggerEngine.Trigger(
                key: trigger.key,
                components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date),
                repeats: false,
                nextFireDate: date
            )]
        }
        let weekdays = trigger.components.weekday.map { [$0] } ?? Array(1...7)
        let targets = weekdays.map { plan.minute(for: priority, weekday: $0, minute: planned) }
        guard targets.contains(where: { $0 != planned }) else { return [trigger] }
        if trigger.components.weekday == nil, Set(targets).count == 1, let target = targets.first {
            return [repeating(key: trigger.key, weekday: nil, minute: target, now: now, calendar: calendar) ?? trigger]
        }
        return zip(weekdays, targets).compactMap { weekday, target in
            repeating(key: "w\(weekday)", weekday: weekday, minute: target, now: now, calendar: calendar)
        }
    }

    private static func repeating(
        key: String,
        weekday: Int?,
        minute: Int,
        now: Date,
        calendar: Calendar
    ) -> ReminderTriggerEngine.Trigger? {
        let components = DateComponents(hour: minute / 60, minute: minute % 60, weekday: weekday)
        guard let next = calendar.nextDate(after: now, matching: components, matchingPolicy: .nextTime) else { return nil }
        return ReminderTriggerEngine.Trigger(key: key, components: components, repeats: true, nextFireDate: next)
    }

    private static func minuteOfDay(_ trigger: ReminderTriggerEngine.Trigger) -> Int {
        (trigger.components.hour ?? 0) * 60 + (trigger.components.minute ?? 0)
    }

    private static func nearest(to minute: Int, in candidates: [Int]) -> Int? {
        candidates.min { (abs($0 - minute), $0) < (abs($1 - minute), $1) }
    }

    private static func isNearDose(_ minute: Int, doses: [Int]) -> Bool {
        doses.contains { abs($0 - minute) < NotificationService.crossTypeCooldownMinutes }
    }

    // MARK: - Pending guard

    /// Who holds a pending request, highest rank first. External covers
    /// the single-request schedulers and timers (snoozes, fridge, prep
    /// box, fasting, recap, bedtime, rest and cooking timers): never
    /// evicted, as only their own scheduler can put them back.
    enum Source: Int, CaseIterable, Comparable, Sendable {
        case dose, external, daily, supplement, habit

        static func < (lhs: Source, rhs: Source) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// iOS keeps at most this many pending requests per app and silently
    /// discards the rest.
    static let iOSLimit = 64

    /// What the non-medication reminders plan up to, leaving 4 of iOS's
    /// 64 for snoozes and timers added between passes.
    static let plannedLimit = 60

    static func share(of source: Source) -> Int {
        switch source {
        case .dose, .external: .max
        case .daily: DailyReminderEngine.requestLimit
        case .supplement: SupplementEngine.reminderLimit
        case .habit: NotificationService.habitRequestLimit
        }
    }

    /// The requests `source` may plan: its share, within what the sources
    /// ranked above it leave of `limit`. Doses yield only to external
    /// requests and may use all of iOS's 64; the rest make room for them.
    static func room(for source: Source, pending: [Source: Int], limit: Int = plannedLimit) -> Int {
        let above: [Source] = source == .dose ? [.external] : Source.allCases.filter { $0 < source }
        let used = above.reduce(0) { $0 + (pending[$1] ?? 0) }
        let ceiling = source == .dose ? iOSLimit : limit
        return min(share(of: source), max(0, ceiling - used))
    }

    /// How many pending requests each source must give up for the total
    /// to fit `limit`: habits first, then supplements, then the daily
    /// kinds. Doses and external requests never.
    static func evictions(pending: [Source: Int], limit: Int = plannedLimit) -> [Source: Int] {
        var over = pending.values.reduce(0, +) - limit
        var result: [Source: Int] = [:]
        for source in [Source.habit, .supplement, .daily] where over > 0 {
            let count = min(over, pending[source] ?? 0)
            guard count > 0 else { continue }
            result[source] = count
            over -= count
        }
        return result
    }
}
