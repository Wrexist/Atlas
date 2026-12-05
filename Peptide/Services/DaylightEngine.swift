import Foundation

/// Today's minutes in daylight against the past week's average. Morning
/// light is what sets the body clock, and Apple Watch counts it from its
/// light sensor, so a dark shift week shows up here before it shows up in
/// sleep. Pure value-in / value-out so it tests without HealthKit.
enum DaylightEngine {

    struct Summary: Equatable, Sendable {
        /// Minutes so far today; 0 when nothing has been counted yet.
        let today: Double
        /// Mean of the last `averageDays` completed days that have data.
        let weekAverage: Double?
    }

    static let averageDays = 7
    /// Days to read: the week before today, plus today.
    static let readDays = averageDays + 1

    static func summary(daily: [(date: Date, value: Double)], now: Date, calendar: Calendar) -> Summary? {
        guard !daily.isEmpty else { return nil }
        let startOfToday = calendar.startOfDay(for: now)
        guard let weekStart = calendar.date(byAdding: .day, value: -averageDays, to: startOfToday) else { return nil }
        let today = daily.filter { calendar.isDate($0.date, inSameDayAs: now) }.reduce(0) { $0 + $1.value }
        let week = daily.filter { $0.date >= weekStart && $0.date < startOfToday }.map(\.value)
        return Summary(
            today: today,
            weekAverage: week.isEmpty ? nil : week.reduce(0, +) / Double(week.count)
        )
    }
}
