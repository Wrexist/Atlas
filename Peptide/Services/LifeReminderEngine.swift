import Foundation

/// Due dates, row status and the notification plan for `LifeReminder`s.
/// Pure: every function takes the clock and calendar it reads.
enum LifeReminderEngine {
    /// What the row says about when a reminder is due, by calendar day.
    enum Status: Equatable, Sendable {
        case upcoming(days: Int)
        case today
        case overdue(days: Int)
    }

    /// The one-tap times in the editor.
    enum QuickPick: String, CaseIterable, Identifiable, Sendable {
        case in15Minutes, inAnHour, tonight, tomorrowMorning

        var id: String { rawValue }
    }

    /// iOS keeps 64 pending requests for the whole app; reminders take
    /// at most this many, soonest first, and the rest are scheduled as
    /// those ring and the app plans again.
    static let notificationLimit = 12

    /// Past this, "Tonight" is an hour from now instead of 20:00.
    private static let tonightCutoffMinute = 19 * 60 + 30
    private static let tonightHour = 20
    private static let morningHour = 9

    // MARK: - Repeats

    /// When a repeating reminder is next due after being done at `done`,
    /// at the clock time of its current `dueAt`; nil for a one-off.
    /// Every N days counts from the day it was done. Weekly and monthly
    /// take the next matching day after both the day it was done and the
    /// day it was due, so doing it early doesn't bring it back tomorrow.
    static func nextDue(after done: Date, reminder: LifeReminder, calendar: Calendar) -> Date? {
        guard let rule = reminder.repeatRule else { return nil }
        let clock = reminder.timeOfDay.map { DateComponents(hour: $0 / 60, minute: $0 % 60) }
            ?? calendar.dateComponents([.hour, .minute], from: reminder.dueAt)
        let doneDay = calendar.startOfDay(for: done)
        let anchor = max(doneDay, calendar.startOfDay(for: reminder.dueAt))
        let day: Date?
        switch rule {
        case .everyDays(let count):
            day = calendar.date(byAdding: .day, value: max(1, count), to: doneDay)
        case .weekly(let weekday):
            day = nextWeekday(weekday, after: anchor, calendar: calendar)
        case .monthly(let dayOfMonth):
            day = nextMonthDay(dayOfMonth, after: anchor, calendar: calendar)
        }
        return day.flatMap { at(clock, on: $0, calendar: calendar) }
    }

    /// The reminder after a tick at `now`: a one-off is finished, a
    /// repeating one moves to its next due date.
    static func completed(_ reminder: LifeReminder, at now: Date, calendar: Calendar) -> LifeReminder {
        var next = reminder
        next.updatedAt = now
        if let due = nextDue(after: now, reminder: reminder, calendar: calendar) {
            next.lastDoneAt = now
            next.dueAt = due
        } else {
            next.completedAt = now
        }
        return next
    }

    /// The reminder rung again `interval` from now, as the notification's
    /// "In 1 hour" does.
    /// Whole minutes, as the notification trigger fires, so the ring
    /// isn't taken for an earlier, finished one.
    static func postponed(_ reminder: LifeReminder, by interval: TimeInterval, now: Date) -> LifeReminder {
        var next = reminder
        let later = now.addingTimeInterval(interval)
        next.dueAt = Calendar.current.dateInterval(of: .minute, for: later)?.start ?? later
        next.updatedAt = now
        return next
    }

    /// `date`, or the first day on or after it that `rule` falls on, at
    /// `date`'s clock time: "Tomorrow, every Monday" means next Monday.
    /// Every N days starts on the picked day itself.
    static func aligned(_ date: Date, to rule: LifeReminderRepeat?, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        guard let dayBefore = calendar.date(byAdding: .day, value: -1, to: day) else { return date }
        let alignedDay: Date?
        switch rule {
        case nil, .everyDays:
            return date
        case .weekly(let weekday):
            alignedDay = nextWeekday(weekday, after: dayBefore, calendar: calendar)
        case .monthly(let dayOfMonth):
            alignedDay = nextMonthDay(dayOfMonth, after: dayBefore, calendar: calendar)
        }
        let clock = calendar.dateComponents([.hour, .minute], from: date)
        return alignedDay.flatMap { at(clock, on: $0, calendar: calendar) } ?? date
    }

    private static func nextWeekday(_ weekday: HabitWeekday, after day: Date, calendar: Calendar) -> Date? {
        for offset in 1...7 {
            guard let candidate = calendar.date(byAdding: .day, value: offset, to: day) else { return nil }
            if calendar.component(.weekday, from: candidate) == weekday.rawValue { return candidate }
        }
        return nil
    }

    /// Day `dayOfMonth` of the first month that has it after `day`,
    /// clamped to the month's length (31 is always the last day).
    private static func nextMonthDay(_ dayOfMonth: Int, after day: Date, calendar: Calendar) -> Date? {
        guard let monthStart = calendar.dateInterval(of: .month, for: day)?.start else { return nil }
        for offset in 0...2 {
            guard let month = calendar.date(byAdding: .month, value: offset, to: monthStart),
                  let length = calendar.range(of: .day, in: .month, for: month)?.count,
                  let candidate = calendar.date(byAdding: .day, value: min(max(1, dayOfMonth), length) - 1, to: month)
            else { return nil }
            if candidate > day { return candidate }
        }
        return nil
    }

    private static func at(_ clock: DateComponents, on day: Date, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: day)
    }

    // MARK: - Status

    static func status(of reminder: LifeReminder, now: Date, calendar: Calendar) -> Status {
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: reminder.dueAt)
        ).day ?? 0
        if days > 0 { return .upcoming(days: days) }
        if days < 0 { return .overdue(days: -days) }
        return .today
    }

    /// Reminders still on the list, soonest first.
    static func open(_ reminders: [LifeReminder]) -> [LifeReminder] {
        reminders.filter { !$0.isFinished }.sorted { $0.dueAt < $1.dueAt }
    }

    // MARK: - Notifications

    /// The reminders to schedule one notification each for: not finished,
    /// still to come, soonest first, at most `limit`.
    static func toSchedule(_ reminders: [LifeReminder], now: Date, limit: Int = notificationLimit) -> [LifeReminder] {
        Array(open(reminders).filter { $0.dueAt > now }.prefix(max(0, limit)))
    }

    // MARK: - Quick picks

    /// The time a quick pick means at `now`, to the minute.
    static func date(for pick: QuickPick, now: Date, calendar: Calendar) -> Date {
        let date: Date
        switch pick {
        case .in15Minutes:
            date = now.addingTimeInterval(15 * 60)
        case .inAnHour:
            date = now.addingTimeInterval(60 * 60)
        case .tonight:
            let clock = calendar.dateComponents([.hour, .minute], from: now)
            let minute = (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
            date = minute >= tonightCutoffMinute
                ? now.addingTimeInterval(60 * 60)
                : calendar.date(bySettingHour: tonightHour, minute: 0, second: 0, of: now) ?? now
        case .tomorrowMorning:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            date = calendar.date(bySettingHour: morningHour, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        }
        return calendar.dateInterval(of: .minute, for: date)?.start ?? date
    }
}
