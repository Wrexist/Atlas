import Foundation

/// Plans habit reminders as repeating triggers (see
/// `ReminderTriggerEngine`), so they keep coming on days Atlas is not
/// opened. A habit ticked off before its reminder silences that day
/// only: meditate at 07:00 and today's 20:00 "Meditate" nudge is
/// dropped, tomorrow's stays. Re-planned on every foreground, background
/// and habit change.
enum HabitReminderEngine {
    struct Planned: Equatable, Sendable {
        let habit: Habit
        let trigger: ReminderTriggerEngine.Trigger
        let id: String

        var fireDate: Date { trigger.nextFireDate }
    }

    /// - Parameters:
    ///   - occupied: dose reminder slots (Calendar weekday, hour, minute) a
    ///     habit reminder steps past — see
    ///     `NotificationService.resolvedHabitFireTime`.
    ///   - limit: the habit share of iOS's pending-request budget. Habits
    ///     are kept whole, in the given order, while they fit (see
    ///     `ReminderTriggerEngine.capped`).
    static func plan(
        habits: [Habit],
        entries: [HabitEntry],
        now: Date,
        calendar: Calendar = .current,
        occupied: [(weekday: Int, hour: Int, minute: Int)] = [],
        limit: Int = NotificationService.habitRequestLimit
    ) -> [Planned] {
        let today = calendar.startOfDay(for: now)
        let week = (0..<ReminderTriggerEngine.horizonDays).compactMap {
            calendar.date(byAdding: .day, value: $0, to: today)
        }
        var groups: [(owner: Habit, triggers: [ReminderTriggerEngine.Trigger])] = []

        for habit in habits where !habit.archived {
            guard let clock = habit.reminderClock(calendar: calendar) else { continue }
            let hour = clock.hour
            let minute = clock.minute

            let slots = week
                .filter { habit.schedule.isDue(on: $0, calendar: calendar) }
                .map { day in
                    let weekday = calendar.component(.weekday, from: day)
                    let resolved = NotificationService.resolvedHabitFireTime(
                        hour: hour, minute: minute, weekday: weekday, avoiding: occupied
                    )
                    return ReminderTriggerEngine.Slot(weekday: weekday, hour: resolved.hour, minute: resolved.minute)
                }
            let triggers = ReminderTriggerEngine.triggers(for: slots, now: now, calendar: calendar) {
                isDone(habit, on: $0, entries: entries, calendar: calendar)
            }
            groups.append((owner: habit, triggers: triggers))
        }
        return ReminderTriggerEngine.capped(groups, limit: limit, calendar: calendar)
            .map { Planned(habit: $0.owner, trigger: $0.trigger, id: identifier(habitID: $0.owner.id, triggerKey: $0.trigger.key)) }
            .sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
    }

    /// Reminders that fire at the same moment, delivered as one
    /// notification so five morning habits don't ring five times.
    struct Batch: Equatable, Sendable {
        let habits: [Habit]
        let trigger: ReminderTriggerEngine.Trigger
        let id: String
    }

    /// Folds planned reminders with the same trigger into one batch, in
    /// plan order. A lone reminder keeps its per-habit id; a shared one
    /// takes an id from the slot, so a habit ticked off drops out of the
    /// batch on the next re-plan. Only merges, so it never needs more
    /// requests than `plan` was capped to.
    static func batched(_ planned: [Planned]) -> [Batch] {
        struct Moment: Hashable {
            let components: DateComponents
            let repeats: Bool
        }
        var order: [Moment] = []
        var byMoment: [Moment: [Planned]] = [:]
        for reminder in planned {
            let moment = Moment(components: reminder.trigger.components, repeats: reminder.trigger.repeats)
            if byMoment[moment] == nil { order.append(moment) }
            byMoment[moment, default: []].append(reminder)
        }
        return order.compactMap { moment in
            guard let group = byMoment[moment], let first = group.first else { return nil }
            let id = group.count == 1 ? first.id : batchIdentifier(for: first.trigger)
            return Batch(habits: group.map(\.habit), trigger: first.trigger, id: id)
        }
    }

    private static func batchIdentifier(for trigger: ReminderTriggerEngine.Trigger) -> String {
        let hour = trigger.components.hour ?? 0
        let minute = trigger.components.minute ?? 0
        let once = trigger.repeats ? "" : "-once"
        return "\(NotificationService.habitIDPrefix)batch-\(hour)-\(minute)-\(trigger.key)\(once)"
    }

    static func identifier(habitID: UUID, triggerKey: String) -> String {
        "\(NotificationService.habitIDPrefix)\(habitID.uuidString)-\(triggerKey)"
    }

    /// Done that day, or — for a times-per-week habit — done often
    /// enough that week already, so the rest of the week stays quiet and
    /// the next week starts nudging again.
    static func isDone(_ habit: Habit, on day: Date, entries: [HabitEntry], calendar: Calendar) -> Bool {
        let own = entries.filter { $0.habitId == habit.id }
        if own.contains(where: { HabitsService.isComplete($0, habit: habit) && calendar.isDate($0.date, inSameDayAs: day) }) {
            return true
        }
        guard let weekly = HabitsService.weeklyProgress(for: habit, entries: own, on: day, calendar: calendar) else {
            return false
        }
        return weekly.target > 0 && weekly.count >= weekly.target
    }
}
