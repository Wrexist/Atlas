import Foundation

/// Gathers every reminder the daily cap counts, as each source would
/// plan it without the cap, and asks `ReminderBudgetEngine` where the
/// ones past it ring. The daily, supplement and habit passes each call
/// `plan`, so all see the same plan whichever runs first. It holds only
/// the repeating reminders and doses: a one-off rings on one date, so it
/// must never move a weekday's repeat for every week after. The close,
/// fridge, prep box and energy dip passes ask `placed`, against the
/// repeating reminders plus every one-off the coming week holds.
@MainActor
enum ReminderBudgetPlanner {
    static func plan(
        profile: UserProfile,
        habits: [Habit],
        entries: [HabitEntry],
        settings: DailyReminderSettings,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ReminderBudgetEngine.Plan {
        ReminderBudgetEngine.plan(
            repeatingItems(profile: profile, habits: habits, entries: entries, settings: settings, now: now, calendar: calendar),
            cap: settings.dailyCap
        )
    }

    /// The plan a one-off is placed against: every one-off the coming
    /// week holds and `extra`, fitted around the repeating reminders at
    /// the times their own plan gives them. Those ring there whatever
    /// the one-offs do, so they are committed: counted, never moved.
    static func oneOffPlan(
        profile: UserProfile,
        habits: [Habit],
        entries: [HabitEntry],
        settings: DailyReminderSettings,
        now: Date,
        calendar: Calendar,
        extra: [ReminderBudgetEngine.Item] = []
    ) -> ReminderBudgetEngine.Plan {
        let repeating = repeatingItems(profile: profile, habits: habits, entries: entries, settings: settings, now: now, calendar: calendar)
        let repeatingPlan = ReminderBudgetEngine.plan(repeating, cap: settings.dailyCap)
        let committed = repeating.map {
            ReminderBudgetEngine.Item(
                priority: $0.priority, weekday: $0.weekday,
                minute: repeatingPlan.minute(for: $0.priority, weekday: $0.weekday, minute: $0.minute)
            )
        }
        let oneOffs = oneOffItems(profile: profile, now: now, calendar: calendar)
        return ReminderBudgetEngine.plan(oneOffs + extra, cap: settings.dailyCap, committed: committed)
    }

    private static func repeatingItems(
        profile: UserProfile,
        habits: [Habit],
        entries: [HabitEntry],
        settings: DailyReminderSettings,
        now: Date,
        calendar: Calendar
    ) -> [ReminderBudgetEngine.Item] {
        let work = profile.workSchedule
        let anchors = DailyReminderScheduler.mergeAnchors(settings)
        let doseSlots = NotificationService.shared.doseReminderSlots
        let trainingWeekdays = Set((profile.trainingPreferences?.preferredDays ?? []).map(\.calendarWeekdayValue))

        // Whether a reminder is already done only changes its trigger's
        // shape, never its weekday or minute, so none is asked about.
        let daily = DailyReminderEngine.plan(
            settings: settings, trainingWeekdays: trainingWeekdays, now: now, calendar: calendar,
            limit: .max, work: work
        ) { _, _ in false }
        let supplements = SupplementEngine.reminderPlan(
            profile.supplements, now: now, calendar: calendar, anchors: anchors, limit: .max, work: work
        )
        let habitReminders = HabitReminderEngine.plan(
            habits: habits, entries: entries, now: now, calendar: calendar,
            occupied: doseSlots, anchors: anchors, limit: .max, work: work,
            bedtime: BedtimeReminderScheduler.plannedRing(work: work, pause: profile.routinePause, now: now, calendar: calendar),
            close: { EveningClose.closed(on: $0, calendar: calendar) }
        )

        let dailyItems = daily.flatMap {
            ReminderBudgetEngine.items(for: [$0.trigger], priority: .init($0.kind), calendar: calendar)
        }
        let supplementItems = ReminderBudgetEngine.items(for: supplements.map(\.trigger), priority: .supplement, calendar: calendar)
        let habitItems = ReminderBudgetEngine.items(for: habitReminders.map(\.trigger), priority: .habit, calendar: calendar)
        let doseItems = doseSlots.map {
            ReminderBudgetEngine.Item(priority: .dose, weekday: $0.weekday, minute: $0.hour * 60 + $0.minute)
        }
        return dailyItems + supplementItems + habitItems + doseItems
    }

    /// When a one-off its own pass plans for `date` rings under the cap
    /// (see `ReminderBudgetEngine.placed`): nil when the cap drops it.
    /// Before the evening with the daily cap off nothing can move it, so
    /// no plan is made.
    static func placed(_ date: Date, priority: ReminderBudgetEngine.Priority, now: Date, calendar: Calendar) -> Date? {
        guard let dataStore = DataStore.current else { return date }
        let profile = dataStore.profile
        let settings = DailyReminderSettings.load(training: profile.trainingPreferences)
        let item = ReminderBudgetEngine.item(priority: priority, at: date, calendar: calendar)
        guard settings.dailyCap != nil || item.minute >= ReminderBudgetEngine.eveningStartMinute else { return date }
        let budget = oneOffPlan(
            profile: profile, habits: dataStore.activeHabits, entries: profile.habitEntries,
            settings: settings, now: now, calendar: calendar, extra: [item]
        )
        return ReminderBudgetEngine.placed(date, priority: priority, plan: budget, calendar: calendar)
    }

    /// The single-request reminders the coming week holds: tonight's
    /// wind-down and close, the user's own reminders, the fridge's and the
    /// prep boxes', each left out while a pause holds it as its own
    /// scheduler does. Each counts on the day it rings; the energy dip's
    /// pass adds its own, as nothing ranks below it.
    private static func oneOffItems(profile: UserProfile, now: Date, calendar: Calendar) -> [ReminderBudgetEngine.Item] {
        // A weekday stands for one date: a one-off further out would
        // count against this week's same weekday.
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: now)) ?? now
        let pause = profile.routinePause
        var items = LifeReminderEngine.toSchedule(profile.lifeReminders, now: now)
            .filter { $0.dueAt < weekEnd }
            .map { ReminderBudgetEngine.item(priority: .life, at: $0.dueAt, calendar: calendar) }
        func add(_ priority: ReminderBudgetEngine.Priority, at date: Date?, heldBy source: PauseEngine.ReminderSource) {
            guard let date, date < weekEnd,
                  !PauseEngine.isHeld(date, until: PauseEngine.heldUntil(source, pause: pause, now: now))
            else { return }
            items.append(ReminderBudgetEngine.item(priority: priority, at: date, calendar: calendar))
        }
        let bedtime = BedtimeReminderScheduler.plannedRing(work: profile.workSchedule, pause: pause, now: now, calendar: calendar)
        add(.bedtime, at: bedtime, heldBy: .daily)
        if let close = BedtimeReminderScheduler.closeItem(work: profile.workSchedule, now: now, calendar: calendar),
           CloseDayReminderEngine.ringsAlone(closeMinute: close.minute, bedtimeRing: bedtime, now: now, calendar: calendar) {
            add(.close, at: calendar.date(bySettingHour: close.minute / 60, minute: close.minute % 60, second: 0, of: now), heldBy: .daily)
        }
        let fridge = FridgeStore.shared
        if fridge.isLoaded {
            add(.fridge, at: FridgeEngine.nextReminder(for: fridge.items, now: now, calendar: calendar)?.fireDate, heldBy: .fridge)
        }
        let prep = WeeklyPrepStore.shared
        add(
            .prepBox,
            at: WeeklyPrepEngine.nextReminder(for: prep.boxes, recipes: prep.recipes, now: now, calendar: calendar)?.fireDate,
            heldBy: .prepBox
        )
        return items
    }
}
