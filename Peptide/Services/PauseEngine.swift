import Foundation

/// Pure rules for the pause the user turns on when sick, travelling or
/// off: which days it covers, when it ends, and how it holds reminders.
///
/// How the reminders come back without Atlas being opened. iOS has no
/// start date for a repeating `UNCalendarNotificationTrigger`: a repeat
/// left pending rings on every match from now on, so it can't simply
/// wait out the pause, and removing it would leave the reminder off
/// until the next launch. So during a pause no repeat whose next ring
/// falls inside it is kept: it becomes one dated one-shot at its first
/// ring on or after `resumeAt`, and a repeat whose next ring is already
/// after the pause stays as it is. One trigger in, at most one out, so a
/// pause never needs more of iOS's 64 pending slots than the plan
/// without it: an every-day repeat fanned out into seven weekdays would
/// crowd the dose reminders, which get whatever the others leave. A
/// one-shot that has fired stays quiet until the next re-plan, the same
/// limit `ReminderTriggerEngine` already has for a skipped day, so two
/// more things bring the repeats back: a one-shot "the pause is over"
/// notice on the first day back (it fires by itself, and a tap opens
/// Atlas, which re-plans everything), and the after-midnight background
/// refresh, which re-plans once the pause has ended.
enum PauseEngine {
    static let maxDays = 14
    static let defaultDays = 3
    /// When the "pause is over" notice rings on the first day back.
    static let noticeHour = 8

    // MARK: - Starting and ending

    /// A pause covering today and the following days, `days` in all
    /// (clamped to 1...`maxDays`), with reminders back at the midnight
    /// after. `startsTomorrow` leaves today out, for a sick or away day
    /// ahead picked at the evening close: the days run from tomorrow,
    /// though reminders are held from now, as a repeat can't wait out
    /// tonight. Days covered by earlier pauses stay covered; days a pause
    /// running now had planned from the first day on are replaced.
    static func start(
        _ reason: RoutinePause.Reason,
        area: RoutinePause.InjuryArea? = nil,
        days: Int,
        startsTomorrow: Bool = false,
        now: Date,
        previous: RoutinePause?,
        calendar: Calendar
    ) -> RoutinePause {
        let length = min(max(days, 1), maxDays)
        let first = firstDay(startsTomorrow: startsTomorrow, now: now, calendar: calendar)
        let firstKey = DayKey.compact(first, calendar: calendar)
        let covered = (0..<length).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: first).map { DayKey.compact($0, calendar: calendar) }
        }
        let earlier = (previous?.dayKeys ?? []).filter { $0 < firstKey }
        return RoutinePause(
            reason: reason,
            start: startsTomorrow ? first : now,
            resumeAt: resumeDay(startsTomorrow: startsTomorrow, days: length, now: now, calendar: calendar),
            dayKeys: earlier.union(covered),
            updatedAt: now,
            area: reason == .injured ? area : nil
        )
    }

    /// The first day back for a pause of `days` (clamped like `start`)
    /// turned on now, for the sheet's "Reminders come back on …".
    static func resumeDay(startsTomorrow: Bool, days: Int, now: Date, calendar: Calendar) -> Date {
        let length = min(max(days, 1), maxDays)
        let first = firstDay(startsTomorrow: startsTomorrow, now: now, calendar: calendar)
        return calendar.date(byAdding: .day, value: length, to: first).map { calendar.startOfDay(for: $0) }
            ?? first.addingTimeInterval(TimeInterval(length) * 86_400)
    }

    private static func firstDay(startsTomorrow: Bool, now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        guard startsTomorrow else { return today }
        return calendar.date(byAdding: .day, value: 1, to: today).map { calendar.startOfDay(for: $0) } ?? today
    }

    /// A pause after the fact over `days`, the whole days just missed,
    /// at most the `maxDays` before today: "I was sick". It ended at the
    /// midnight starting today, so nothing is held from now on. Days a
    /// pause already covered stay covered, and a day in `met` (a minimum
    /// day already counted) is never turned into a paused one.
    static func backfill(
        _ reason: RoutinePause.Reason,
        days: [Date],
        met: Set<String>,
        now: Date,
        previous: RoutinePause?,
        calendar: Calendar
    ) -> RoutinePause? {
        let today = calendar.startOfDay(for: now)
        let earliest = calendar.date(byAdding: .day, value: -maxDays, to: today) ?? today
        let covered = Set(days.map { calendar.startOfDay(for: $0) }.filter { $0 >= earliest && $0 < today })
        let keys = Set(covered.map { DayKey.compact($0, calendar: calendar) }).subtracting(met)
        guard let first = covered.min(), !keys.isEmpty else { return nil }
        return RoutinePause(
            reason: reason,
            start: first,
            resumeAt: today,
            dayKeys: (previous?.dayKeys ?? []).union(keys),
            updatedAt: now
        )
    }

    /// Ends the pause now. Reminders come back from this moment and later
    /// days are freed. Today stays a paused day when the pause ran over a
    /// midnight into it; one started today, as by mistake, frees it too.
    static func end(_ pause: RoutinePause, now: Date, calendar: Calendar) -> RoutinePause {
        let todayKey = DayKey.compact(now, calendar: calendar)
        let startedToday = calendar.isDate(pause.start, inSameDayAs: now)
        var ended = pause
        ended.dayKeys = pause.dayKeys.filter { $0 < todayKey || ($0 == todayKey && !startedToday) }
        ended.resumeAt = min(pause.resumeAt, now)
        ended.updatedAt = now
        return ended
    }

    static func isActive(_ pause: RoutinePause?, now: Date) -> Bool {
        guard let pause else { return false }
        return now < pause.resumeAt
    }

    /// The day the reminders come back, for "Paused, back on Thu 10 Dec".
    static func returnDay(of pause: RoutinePause, calendar: Calendar) -> Date {
        calendar.startOfDay(for: pause.resumeAt)
    }

    // MARK: - Reminders

    /// Where a reminder comes from. Only doses ring through a pause.
    enum ReminderSource: CaseIterable, Sendable {
        /// Dose reminders and their snoozes.
        case medication
        /// Meals, weigh-in and the workout.
        case daily
        case supplement
        case habit
        case fridge
        case prepBox
        case weeklySummary
    }

    /// Until when reminders from `source` are held, or nil when they ring
    /// as usual: no pause is running, or they are doses.
    static func heldUntil(_ source: ReminderSource, pause: RoutinePause?, now: Date) -> Date? {
        guard source != .medication, let pause, isActive(pause, now: now) else { return nil }
        return pause.resumeAt
    }

    /// True when a one-shot at `fireDate` falls inside the pause.
    static func isHeld(_ fireDate: Date, until resumeAt: Date?) -> Bool {
        guard let resumeAt else { return false }
        return fireDate < resumeAt
    }

    /// `triggers` with nothing ringing before `resumeAt` (see the type's
    /// note). A trigger whose next ring is on or after it is kept as is;
    /// one that would ring sooner becomes a dated one-shot at its first
    /// ring on or after `resumeAt`: an every-day repeat on the first day
    /// back, a weekday one on that weekday. Never more triggers than came
    /// in; soonest first.
    static func deferring(
        _ triggers: [ReminderTriggerEngine.Trigger],
        until resumeAt: Date?,
        calendar: Calendar
    ) -> [ReminderTriggerEngine.Trigger] {
        guard let resumeAt else { return triggers }
        var byKey: [String: ReminderTriggerEngine.Trigger] = [:]
        for trigger in triggers.compactMap({ deferred($0, until: resumeAt, calendar: calendar) }) {
            if let existing = byKey[trigger.key], existing.nextFireDate <= trigger.nextFireDate { continue }
            byKey[trigger.key] = trigger
        }
        return byKey.values.sorted { ($0.nextFireDate, $0.key) < ($1.nextFireDate, $1.key) }
    }

    private static func deferred(
        _ trigger: ReminderTriggerEngine.Trigger,
        until resumeAt: Date,
        calendar: Calendar
    ) -> ReminderTriggerEngine.Trigger? {
        guard trigger.nextFireDate < resumeAt else { return trigger }
        let hour = trigger.components.hour ?? calendar.component(.hour, from: trigger.nextFireDate)
        let minute = trigger.components.minute ?? calendar.component(.minute, from: trigger.nextFireDate)
        // An every-day repeat has no weekday: its first ring after the pause.
        let weekday: Int? = trigger.repeats
            ? trigger.components.weekday
            : calendar.component(.weekday, from: trigger.nextFireDate)
        let match = DateComponents(hour: hour, minute: minute, weekday: weekday)
        // A second back, so a ring exactly at `resumeAt` counts.
        guard let first = calendar.nextDate(
            after: resumeAt.addingTimeInterval(-1), matching: match, matchingPolicy: .nextTime
        ) else { return nil }
        return ReminderTriggerEngine.Trigger(
            key: trigger.key,
            components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: first),
            repeats: false,
            nextFireDate: first
        )
    }

    /// When the "pause is over" notice rings: `noticeHour` on the first
    /// day back. Nil for a pause that has already ended.
    static func noticeDate(for pause: RoutinePause, now: Date, calendar: Calendar) -> Date? {
        guard isActive(pause, now: now) else { return nil }
        return calendar.date(bySettingHour: noticeHour, minute: 0, second: 0, of: returnDay(of: pause, calendar: calendar))
    }

    /// True when the pause ended within the day before `now`, so the
    /// after-midnight refresh re-plans the reminders it held.
    static func justEnded(_ pause: RoutinePause?, now: Date) -> Bool {
        guard let pause else { return false }
        return pause.resumeAt <= now && now.timeIntervalSince(pause.resumeAt) < 86_400
    }
}
