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
        /// Kind and time: a morning home from last night's shift and an
        /// evening home from today's can share a day.
        var id: Self { self }
    }

    private static let meals: [DailyReminderKind] = [.breakfast, .lunch, .dinner]

    /// The day's items in clock order. The workout shows whenever work
    /// leaves room for it; the close hides it for a rest day the user
    /// picks. Leaving shows for a shift starting that day, home for one
    /// ending that day, so tonight's overnight shift brings home in the
    /// morning.
    static func items(
        reminders: DailyReminderSettings,
        schedule: WorkSchedule?,
        on day: Date,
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
        if let workout = minute(.workout) {
            items.append(Item(kind: .workout, minute: workout))
        }
        if let schedule {
            items += commute(schedule: schedule, on: day, calendar: calendar)
        }
        return items.sorted { $0.minute < $1.minute }
    }

    /// Leaving for a shift that starts on `day` and getting home from one
    /// that ends on it, including the evening before's overnight shift.
    private static func commute(schedule: WorkSchedule, on day: Date, calendar: Calendar) -> [Item] {
        let dayMinutes = 24 * 60
        var items: [Item] = []
        let shift = schedule.shift(on: day, calendar: calendar)
        if let shift {
            let leave = shift.start - schedule.commuteMinutes
            let home = shift.endOnStartDay + schedule.commuteMinutes
            if leave >= 0 { items.append(Item(kind: .leave, minute: leave)) }
            if home < dayMinutes { items.append(Item(kind: .home, minute: home)) }
        }
        if let eve = calendar.date(byAdding: .day, value: -1, to: day),
           let overnight = schedule.shift(on: eve, calendar: calendar), overnight.isOvernight {
            let home = overnight.endOnStartDay + schedule.commuteMinutes - dayMinutes
            if (0..<dayMinutes).contains(home) { items.append(Item(kind: .home, minute: home)) }
        }
        return items
    }
}
