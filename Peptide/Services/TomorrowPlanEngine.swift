import Foundation

/// Tomorrow at a glance for the evening close: when the user leaves for
/// work and gets home, and when each meal and the workout fall once
/// they step around the shift. Read from the same reminder times and
/// work hours the reminders use, so the line and tomorrow's pings agree.
enum TomorrowPlanEngine {
    enum Kind: Hashable, Sendable {
        case leave
        case home
        case meal(MealCategory)
        case workout
    }

    struct Item: Hashable, Identifiable, Sendable {
        let kind: Kind
        /// Minute of tomorrow's day.
        let minute: Int
        var id: Kind { kind }
    }

    private static let meals: [DailyReminderKind] = [.breakfast, .lunch, .dinner]

    /// The day's items in clock order. The workout is left out when
    /// tomorrow isn't a training day or the shift leaves no room; leaving
    /// and getting home only show for a shift on that day's clock.
    static func items(
        reminders: DailyReminderSettings,
        schedule: WorkSchedule?,
        on day: Date,
        isTrainingDay: Bool,
        calendar: Calendar
    ) -> [Item] {
        let work = schedule?.planning(.reminders)
        let training = schedule?.planning(.training)
        func minute(_ kind: DailyReminderKind) -> Int? {
            let slot = reminders.slot(kind)
            let planned = slot.hour * 60 + slot.minute
            let area = kind == .workout ? training : work
            let blocks = WorkScheduleEngine.blocks(on: day, schedule: area, calendar: calendar)
            let tuning = area?.tuning(kind, planned: planned) ?? WorkScheduleEngine.Tuning()
            let moved = WorkScheduleEngine.minute(for: planned, rule: WorkScheduleEngine.rule(for: kind), blocks: blocks, tuning: tuning)
            // A meal with no free time keeps its time; a workout with no
            // room isn't planned.
            return kind == .workout ? moved : moved ?? planned
        }
        var items = meals.compactMap { kind in
            kind.mealCategory.flatMap { meal in minute(kind).map { Item(kind: .meal(meal), minute: $0) } }
        }
        if isTrainingDay, let workout = minute(.workout) {
            items.append(Item(kind: .workout, minute: workout))
        }
        if let schedule, let shift = schedule.shift(on: day, calendar: calendar) {
            let leave = shift.start - schedule.commuteMinutes
            let home = shift.endOnStartDay + schedule.commuteMinutes
            if leave >= 0 { items.append(Item(kind: .leave, minute: leave)) }
            if home < 24 * 60 { items.append(Item(kind: .home, minute: home)) }
        }
        return items.sorted { $0.minute < $1.minute }
    }
}
