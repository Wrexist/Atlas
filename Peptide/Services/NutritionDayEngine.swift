import Foundation

/// Which day the live "eaten today" figures count for. A night shift that
/// started yesterday evening keeps counting as yesterday until an hour
/// after it ends, so protein left and the calorie ring don't reset at
/// midnight mid-shift. Display only: meals stay stored and grouped by
/// their calendar day.
enum NutritionDayEngine {
    /// How long after the shift ends the night still counts as yesterday.
    static let afterShiftMinutes = 60
    /// The latest a night shift holds on to yesterday, minutes after midnight.
    static let latestMinute = 10 * 60

    /// Yesterday, while its macros still count toward today, and when
    /// that stops.
    struct CarryOver: Equatable {
        /// Start of yesterday.
        let day: Date
        /// When the live totals go back to the calendar day.
        let end: Date
    }

    /// The carry-over at `now`: while last night's shift runs and for
    /// `afterShiftMinutes` after, capped at `latestMinute`. Nil when
    /// today's own figures apply.
    static func carryOver(at now: Date, schedule: WorkSchedule?, calendar: Calendar) -> CarryOver? {
        let today = calendar.startOfDay(for: now)
        guard let schedule,
              let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
              let shift = schedule.shift(on: yesterday, calendar: calendar),
              shift.isOvernight
        else { return nil }
        let holdsUntil = min(shift.end + afterShiftMinutes, latestMinute)
        guard let end = calendar.date(bySettingHour: holdsUntil / 60, minute: holdsUntil % 60, second: 0, of: today),
              now < end
        else { return nil }
        return CarryOver(day: yesterday, end: end)
    }

    /// The running total of a day that carries on past midnight: the
    /// effective day's macros added to the calendar day's so far. Water
    /// stays the calendar day's, where the water buttons log and undo.
    static func runningTotal(_ day: DailyConsumption, plus since: DailyConsumption) -> DailyConsumption {
        var total = since
        total.caloriesKcal += day.caloriesKcal
        total.proteinG += day.proteinG
        total.carbsG += day.carbsG
        total.fatG += day.fatG
        return total
    }
}
