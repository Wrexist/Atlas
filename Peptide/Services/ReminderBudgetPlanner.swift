import Foundation

/// Gathers every reminder the daily cap counts, as each source would
/// plan it without the cap, and asks `ReminderBudgetEngine` where the
/// ones past it ring. The supplement and habit passes each call it, so
/// both see the same plan whichever runs first. `extra` adds reminders
/// no pass plans, such as the evening close, to find where they ring.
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
        return ReminderBudgetEngine.plan(dailyItems + supplementItems + habitItems + doseItems + extra, cap: cap)
    }
}
