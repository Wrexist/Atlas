import Foundation

/// Gathers every reminder the daily cap counts, as each source would
/// plan it without the cap, and asks `ReminderBudgetEngine` where the
/// ones past it ring. The supplement, habit, close, fridge, prep box and
/// energy dip passes each call it, so all see the same plan whichever
/// runs first. `extra` adds a one-off its own pass is planning, to find
/// where it rings.
@MainActor
enum ReminderBudgetPlanner {
    static func plan(
        profile: UserProfile,
        habits: [Habit],
        entries: [HabitEntry],
        settings: DailyReminderSettings,
        now: Date = Date(),
        calendar: Calendar = .current,
        extra: [ReminderBudgetEngine.Item] = []
    ) -> ReminderBudgetEngine.Plan {
        guard let cap = settings.dailyCap else { return .off }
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
        let oneOffs = oneOffItems(profile: profile, now: now, calendar: calendar)
        return ReminderBudgetEngine.plan(dailyItems + supplementItems + habitItems + doseItems + oneOffs + extra, cap: cap)
    }

    /// When a one-off its own pass plans for `date` rings under the cap
    /// (see `ReminderBudgetEngine.placed`): nil when the cap drops it.
    static func placed(_ date: Date, priority: ReminderBudgetEngine.Priority, now: Date, calendar: Calendar) -> Date? {
        guard let dataStore = DataStore.current else { return date }
        let profile = dataStore.profile
        let budget = plan(
            profile: profile, habits: dataStore.activeHabits, entries: profile.habitEntries,
            settings: DailyReminderSettings.load(training: profile.trainingPreferences),
            now: now, calendar: calendar,
            extra: [ReminderBudgetEngine.item(priority: priority, at: date, calendar: calendar)]
        )
        return ReminderBudgetEngine.placed(date, priority: priority, plan: budget, calendar: calendar)
    }

    /// The single-request reminders the coming week holds: tonight's
    /// wind-down and close, the user's own reminders, the fridge's and the
    /// prep boxes'. Each counts on the day it rings; the energy dip's pass
    /// adds its own, as nothing ranks below it.
    private static func oneOffItems(profile: UserProfile, now: Date, calendar: Calendar) -> [ReminderBudgetEngine.Item] {
        // A weekday stands for one date: a one-off further out would
        // count against this week's same weekday.
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: now)) ?? now
        var items = LifeReminderEngine.toSchedule(profile.lifeReminders, now: now)
            .filter { $0.dueAt < weekEnd }
            .map { ReminderBudgetEngine.item(priority: .life, at: $0.dueAt, calendar: calendar) }
        func add(_ priority: ReminderBudgetEngine.Priority, at date: Date?) {
            guard let date, date < weekEnd else { return }
            items.append(ReminderBudgetEngine.item(priority: priority, at: date, calendar: calendar))
        }
        add(.bedtime, at: BedtimeReminderScheduler.plannedRing(
            work: profile.workSchedule, pause: profile.routinePause, now: now, calendar: calendar
        ))
        let fridge = FridgeStore.shared
        if fridge.isLoaded {
            add(.fridge, at: FridgeEngine.nextReminder(for: fridge.items, now: now, calendar: calendar)?.fireDate)
        }
        let prep = WeeklyPrepStore.shared
        add(.prepBox, at: WeeklyPrepEngine.nextReminder(for: prep.boxes, recipes: prep.recipes, now: now, calendar: calendar)?.fireDate)
        if let close = BedtimeReminderScheduler.closeItem(work: profile.workSchedule, now: now, calendar: calendar) {
            items.append(close)
        }
        return items
    }
}
