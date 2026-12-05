import Foundation

/// The week of movement Apple Watch's Activity rings record: exercise
/// minutes and stand hours against the user's own goals. Atlas already
/// counts gym sessions; this is everything else, from the walk to work
/// to a dive. Pure value-in / value-out so it tests without HealthKit.
enum MovementEngine {

    struct Day: Equatable, Sendable {
        /// Start of the calendar day.
        let date: Date
        let exerciseMinutes: Double
        let exerciseGoal: Double
        let standHours: Double
        let standGoal: Double

        var metExerciseGoal: Bool { exerciseGoal > 0 && exerciseMinutes >= exerciseGoal }
    }

    struct Summary: Equatable, Sendable {
        /// Today, when the watch has written a summary for it.
        let today: Day?
        /// The last `weekDays` days, oldest first, with a zero day in
        /// place of one the watch has no summary for.
        let week: [Day]

        var activeDays: Int { week.filter(\.metExerciseGoal).count }
        var averageExercise: Double {
            week.isEmpty ? 0 : week.reduce(0) { $0 + $1.exerciseMinutes } / Double(week.count)
        }
    }

    static let weekDays = 7
    /// Apple's default when a summary carries no goal.
    static let defaultExerciseGoal: Double = 30
    static let defaultStandGoal: Double = 12

    /// Nil when the week holds no exercise and no standing at all: a user
    /// without a watch, rather than a week on the sofa.
    static func summary(days: [Day], now: Date, calendar: Calendar) -> Summary? {
        let byDay = Dictionary(days.map { (calendar.startOfDay(for: $0.date), $0) }, uniquingKeysWith: { $1 })
        let today = calendar.startOfDay(for: now)
        let week = (0..<weekDays).reversed().compactMap { offset -> Day? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return byDay[date] ?? Day(
                date: date,
                exerciseMinutes: 0,
                exerciseGoal: defaultExerciseGoal,
                standHours: 0,
                standGoal: defaultStandGoal
            )
        }
        guard week.contains(where: { $0.exerciseMinutes > 0 || $0.standHours > 0 }) else { return nil }
        return Summary(today: byDay[today], week: week)
    }
}
