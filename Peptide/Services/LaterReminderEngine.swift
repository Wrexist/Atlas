import Foundation

/// When an everyday reminder put off with "Later" rings again: in an
/// hour, or once the user is home from today's shift. The shift's busy
/// block already counts the commute (see `WorkScheduleEngine.blocks`),
/// and the schedule's buffer keeps the same gap a moved reminder keeps.
///
/// "After work" is only offered on a reminder whose day is known when
/// it is planned: a one-shot, or a weekly repeat on one weekday, judged
/// on both its usual weekday and its next ring. An every-day repeat also
/// rings on days off, so it only offers "In 1 h". The time is worked out
/// again when tapped; a shift that has ended since falls back to an hour.
enum LaterReminderEngine {
    enum Choice: String, Sendable {
        case inAnHour = "LATER_HOUR"
        case afterWork = "LATER_AFTER_WORK"
    }

    static let hour: TimeInterval = 60 * 60

    /// Put-off reminders share the snooze namespace, so every scheduler's
    /// set-diff leaves them alone and the pending budget counts them as
    /// external requests.
    static let idPrefix = NotificationService.snoozeIDPrefix + "later-"

    /// One put-off request per reminder: putting it off again replaces it.
    static func requestID(puttingOff id: String) -> String {
        idPrefix + originalID(of: id)
    }

    /// The reminder a put-off request came from; `id` itself otherwise.
    static func originalID(of id: String) -> String {
        id.hasPrefix(idPrefix) ? String(id.dropFirst(idPrefix.count)) : id
    }

    static func isPutOff(_ id: String) -> Bool {
        id.hasPrefix(idPrefix)
    }

    /// When the reminder rings again for `choice` tapped at `now`.
    static func fireDate(for choice: Choice, now: Date, schedule: WorkSchedule?, calendar: Calendar) -> Date {
        if choice == .afterWork, let home = afterWork(from: now, schedule: schedule, calendar: calendar) {
            return home
        }
        return now.addingTimeInterval(hour)
    }

    /// Home from the shift running at `now`, or the next one that day,
    /// plus the buffer. Nil on a day off, once the day's work is over, and
    /// for a shift that ends tomorrow: a reminder about today never moves
    /// into tomorrow.
    static func afterWork(from now: Date, schedule: WorkSchedule?, calendar: Calendar) -> Date? {
        guard let schedule, schedule.isEnabled else { return nil }
        let day = calendar.startOfDay(for: now)
        let clock = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
        let busy = WorkScheduleEngine.blocks(on: day, schedule: schedule, calendar: calendar)
        guard let home = homeMinute(after: minute, blocks: busy, buffer: schedule.bufferMinutes) else { return nil }
        return calendar.date(bySettingHour: home / 60, minute: home % 60, second: 0, of: day)
    }

    /// Whether a reminder planned with `trigger` offers "After work".
    static func offersAfterWork(for trigger: ReminderTriggerEngine.Trigger, schedule: WorkSchedule?, calendar: Calendar) -> Bool {
        guard let schedule, schedule.isEnabled,
              afterWork(from: trigger.nextFireDate, schedule: schedule, calendar: calendar) != nil
        else { return false }
        guard trigger.repeats else { return true }
        guard let weekday = trigger.components.weekday else { return false }
        let minute = (trigger.components.hour ?? 0) * 60 + (trigger.components.minute ?? 0)
        let usual = WorkScheduleEngine.usualBlocks(weekday: weekday, schedule: schedule)
        return homeMinute(after: minute, blocks: usual, buffer: schedule.bufferMinutes) != nil
    }

    /// The minute the user is home from the first block still running
    /// or to come after `minute`, on the same day's clock; nil when that
    /// lands past midnight or no work is left.
    private static func homeMinute(after minute: Int, blocks: [WorkScheduleEngine.Block], buffer: Int) -> Int? {
        guard let end = blocks.map(\.end).filter({ $0 > minute }).min() else { return nil }
        let home = end + max(0, buffer)
        return home < 24 * 60 ? home : nil
    }
}
