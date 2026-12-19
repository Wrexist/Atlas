import Foundation

/// Plans habit reminders as repeating triggers (see
/// `ReminderTriggerEngine`), so they keep coming on days Atlas is not
/// opened. A habit ticked off before its reminder silences that day
/// only: meditate at 07:00 and today's 20:00 "Meditate" nudge is
/// dropped, tomorrow's stays. Once learned, a reminder rings a little
/// before the time the habit is usually done (see `HabitTimeEngine`).
/// Re-planned on every foreground, background and habit change.
enum HabitReminderEngine {
    struct Planned: Equatable, Sendable {
        let habit: Habit
        let trigger: ReminderTriggerEngine.Trigger
        let id: String
        /// The meal or weigh-in reminder it rings with, if any.
        var joined: ReminderMergeEngine.Anchor?

        var fireDate: Date { trigger.nextFireDate }
    }

    /// - Parameters:
    ///   - occupied: dose reminder slots (Calendar weekday, hour, minute) a
    ///     habit reminder steps past — see
    ///     `NotificationService.resolvedHabitFireTime`.
    ///   - anchors: meal and weigh-in reminders a habit less than half an
    ///     hour away rings with; habits that close to each other ring
    ///     together too (see `ReminderMergeEngine`). A dose slot still
    ///     wins: a habit moved onto one steps past it again.
    ///   - limit: the habit share of iOS's pending-request budget. Habits
    ///     are kept whole, in the given order, while they fit (see
    ///     `ReminderTriggerEngine.capped`).
    ///   - budget: the daily cap's plan; a habit past it rings with the
    ///     nearest moment that day (see `ReminderBudgetEngine`).
    ///   - bedtime: when tonight's bedtime reminder rings, if it is on. A
    ///     before-bed habit placed within `HabitAnchorEngine.bedtimeFoldMinutes`
    ///     of it rides on that ring instead (see
    ///     `HabitAnchorEngine.bedtimeHabits`).
    ///   - close: the evening close for a day, whose picked bedtime places
    ///     a before-bed habit.
    static func plan(
        habits: [Habit],
        entries: [HabitEntry],
        now: Date,
        calendar: Calendar = .current,
        occupied: [(weekday: Int, hour: Int, minute: Int)] = [],
        anchors: [ReminderMergeEngine.Anchor] = [],
        limit: Int = NotificationService.habitRequestLimit,
        work: WorkSchedule? = nil,
        heldUntil: Date? = nil,
        budget: ReminderBudgetEngine.Plan = .off,
        bedtime: Date? = nil,
        close: (Date) -> EveningClose? = { _ in nil }
    ) -> [Planned] {
        let today = calendar.startOfDay(for: now)
        let week = (0..<ReminderTriggerEngine.horizonDays).compactMap {
            calendar.date(byAdding: .day, value: $0, to: today)
        }
        // Yesterday too for an anchored habit: last evening's before-bed
        // ring can fall after midnight, still ahead at 00:10.
        let anchoredDays = (-1..<ReminderTriggerEngine.horizonDays).compactMap {
            calendar.date(byAdding: .day, value: $0, to: today)
        }
        var groups: [(owner: Habit, triggers: [ReminderTriggerEngine.Trigger])] = []
        let active = habits.filter { !$0.archived }
        // Rings a little before the usual tick on each kind of day once
        // that is learned; the user's own time until then. An anchored
        // habit follows its anchor instead, so it learns no time.
        let starts: [UUID: HabitTimeEngine.Starts] = Dictionary(
            active.filter { $0.reminderAnchor == nil }.compactMap { habit in
                habit.reminderMinute(calendar: calendar).map { planned in
                    (habit.id, HabitTimeEngine.starts(
                        for: habit, planned: planned, entries: entries, schedule: work, now: now, calendar: calendar
                    ))
                }
            },
            uniquingKeysWith: { first, _ in first }
        )
        // Merged per kind of day: a habit's workday and day-off times
        // never ring on the same day, so they must not pull each other.
        let workdayPlacements = ReminderMergeEngine.placements(for: starts.values.map(\.workday), anchors: anchors)
        let dayOffPlacements = ReminderMergeEngine.placements(for: starts.values.map(\.dayOff), anchors: anchors)

        let moves = work?.planning(.reminders)
        for habit in active {
            if let anchor = habit.reminderAnchor, let fallback = habit.reminderMinute(calendar: calendar) {
                let triggers = anchoredTriggers(
                    habit, anchor: anchor, fallback: fallback, days: anchoredDays, entries: entries, now: now,
                    calendar: calendar, occupied: occupied, work: work, bedtime: bedtime, close: close
                )
                // A paused day simply has no ring: each one is already dated.
                let held = triggers.filter { !PauseEngine.isHeld($0.nextFireDate, until: heldUntil) }
                let budgeted = ReminderBudgetEngine.applied(held, priority: .habit, plan: budget, now: now, calendar: calendar)
                groups.append((owner: habit, triggers: budgeted))
                continue
            }
            guard let start = starts[habit.id] else { continue }
            func placed(workday: Bool) -> Int {
                let minute = start.minute(workday: workday)
                return (workday ? workdayPlacements : dayOffPlacements)[minute]?.minute ?? minute
            }

            let slots = week
                .filter { habit.schedule.isDue(on: $0, calendar: calendar) }
                .compactMap { day -> ReminderTriggerEngine.Slot? in
                    let weekday = calendar.component(.weekday, from: day)
                    let base = placed(workday: !WorkScheduleEngine.usualBlocks(weekday: weekday, schedule: work).isEmpty)
                    // At work a habit waits for the break, or the nearer end.
                    let blocks = WorkScheduleEngine.usualBlocks(weekday: weekday, schedule: moves)
                    let tuning = moves?.tuning() ?? WorkScheduleEngine.Tuning()
                    guard let moved = WorkScheduleEngine.minute(for: base, rule: .breakOrNearest, blocks: blocks, tuning: tuning) else { return nil }
                    let resolved = NotificationService.resolvedHabitFireTime(
                        hour: moved / 60, minute: moved % 60, weekday: weekday, avoiding: occupied
                    )
                    return ReminderTriggerEngine.Slot(weekday: weekday, hour: resolved.hour, minute: resolved.minute)
                }
            let triggers = ReminderTriggerEngine.triggers(
                for: slots, now: now, calendar: calendar,
                isSkipped: { isDone(habit, on: $0, entries: entries, calendar: calendar) },
                moved: { next in
                    // A single day that differs from the usual week moves
                    // that day's ring; a usual day keeps the slot's time.
                    guard let moves, moves.isEnabled, moves.isException(next, calendar: calendar) else { return next }
                    let workday = !WorkScheduleEngine.blocks(on: calendar.startOfDay(for: next), schedule: work, calendar: calendar).isEmpty
                    return WorkScheduleEngine.firing(placed(workday: workday), rule: .breakOrNearest, on: next, schedule: moves, calendar: calendar)
                }
            )
            // Held by a pause first, so a held repeat stays one ring; past
            // the daily cap it then rings with the nearest moment instead.
            let held = PauseEngine.deferring(triggers, until: heldUntil, calendar: calendar)
            let budgeted = ReminderBudgetEngine.applied(held, priority: .habit, plan: budget, now: now, calendar: calendar)
            groups.append((owner: habit, triggers: budgeted))
        }
        return ReminderTriggerEngine.capped(groups, limit: limit, calendar: calendar)
            .map {
                Planned(
                    habit: $0.owner,
                    trigger: $0.trigger,
                    id: identifier(habitID: $0.owner.id, triggerKey: $0.trigger.key),
                    joined: joinedAnchor(at: $0.trigger, in: anchors)
                )
            }
            .sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
    }

    /// An anchored habit's rings over the coming week, one dated one-shot
    /// per due day not done yet: its anchor's minute that day, or the
    /// habit's own time on a day the anchor can't place. Neither moves
    /// around work (the anchor already is about work and sleep) nor to a
    /// learned time; a dose slot still wins. A before-bed ring the bedtime
    /// reminder carries is left out. Only rings ahead and within the
    /// horizon count, so `days` may start yesterday (its ring after
    /// midnight) and a habit still needs at most `horizonDays` requests.
    private static func anchoredTriggers(
        _ habit: Habit,
        anchor: HabitReminderAnchor,
        fallback: Int,
        days: [Date],
        entries: [HabitEntry],
        now: Date,
        calendar: Calendar,
        occupied: [(weekday: Int, hour: Int, minute: Int)],
        work: WorkSchedule?,
        bedtime: Date?,
        close: (Date) -> EveningClose?
    ) -> [ReminderTriggerEngine.Trigger] {
        let horizonEnd = calendar.date(byAdding: .day, value: ReminderTriggerEngine.horizonDays, to: now) ?? now
        let triggers = days.compactMap { day -> ReminderTriggerEngine.Trigger? in
            guard habit.schedule.isDue(on: day, calendar: calendar) else { return nil }
            let placed = HabitAnchorEngine.fireDate(for: anchor, on: day, work: work, calendar: calendar, close: close)
            if let placed, let bedtime, anchor.kind == .beforeBed,
               HabitAnchorEngine.foldsIntoBedtime(placed, ring: bedtime) {
                return nil
            }
            guard let planned = placed ?? BedtimeReminderEngine.date(minute: fallback, after: day, calendar: calendar) else { return nil }
            // A ring after midnight belongs to the day it lands on: a tick
            // made then is stored on that calendar day, so checking the
            // shift's own day would silence the next cycle's ring.
            guard !isDone(habit, on: calendar.startOfDay(for: planned), entries: entries, calendar: calendar) else { return nil }
            let clock = calendar.dateComponents([.hour, .minute], from: planned)
            let weekday = calendar.component(.weekday, from: planned)
            let resolved = NotificationService.resolvedHabitFireTime(
                hour: clock.hour ?? 0, minute: clock.minute ?? 0, weekday: weekday, avoiding: occupied
            )
            guard let fire = calendar.date(bySettingHour: resolved.hour, minute: resolved.minute, second: 0, of: planned),
                  fire > now, fire < horizonEnd
            else { return nil }
            return ReminderTriggerEngine.Trigger(
                key: "d\(DayKey.dashed(day, calendar: calendar))",
                components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire),
                repeats: false,
                nextFireDate: fire
            )
        }
        // Yesterday's after-midnight ring plus a week of evenings can come
        // to one more than the horizon; keep the soonest.
        return Array(triggers.prefix(ReminderTriggerEngine.horizonDays))
    }

    /// The anchor a trigger rings with: one at its exact minute. A habit
    /// that stepped past a dose rings alone.
    private static func joinedAnchor(at trigger: ReminderTriggerEngine.Trigger, in anchors: [ReminderMergeEngine.Anchor]) -> ReminderMergeEngine.Anchor? {
        let minute = (trigger.components.hour ?? 0) * 60 + (trigger.components.minute ?? 0)
        return anchors.first { $0.minute == minute }
    }

    /// Reminders that fire at the same moment, delivered as one
    /// notification so five morning habits don't ring five times.
    struct Batch: Equatable, Sendable {
        let habits: [Habit]
        let trigger: ReminderTriggerEngine.Trigger
        let id: String
        let joined: ReminderMergeEngine.Anchor?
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
            return Batch(habits: group.map(\.habit), trigger: first.trigger, id: id, joined: first.joined)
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

    /// Done that day or let go with "Not today", or — for a
    /// times-per-week habit — done often enough that week already, so
    /// the rest of the week stays quiet and the next week starts nudging
    /// again.
    static func isDone(_ habit: Habit, on day: Date, entries: [HabitEntry], calendar: Calendar) -> Bool {
        let own = entries.filter { $0.habitId == habit.id }
        if own.contains(where: {
            ($0.isSkipped || HabitsService.isComplete($0, habit: habit)) && calendar.isDate($0.date, inSameDayAs: day)
        }) {
            return true
        }
        guard let weekly = HabitsService.weeklyProgress(for: habit, entries: own, on: day, calendar: calendar) else {
            return false
        }
        return weekly.target > 0 && weekly.count >= weekly.target
    }
}
