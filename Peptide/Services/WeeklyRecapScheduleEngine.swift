import Foundation

/// When Today shows the weekly recap. Weeks run Monday to Sunday, so the
/// recap of a finished week belongs on its Sunday evening and on the
/// Monday after. Mid-week a recap is a part-week that rewrites itself
/// after every log, and before Wednesday there's too little to recap.
enum WeeklyRecapScheduleEngine {
    enum Role: Equatable, Sendable {
        /// Sunday: the week ending today.
        case currentWeek
        /// Monday: the week that ended yesterday.
        case lastWeek
    }

    static func role(on date: Date, calendar: Calendar) -> Role? {
        switch calendar.component(.weekday, from: date) {
        case 1: .currentWeek
        case 2: .lastWeek
        default: nil
        }
    }

    /// A day inside the week `.lastWeek` refers to.
    static func dayInLastWeek(from date: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: date)) ?? date
    }
}
