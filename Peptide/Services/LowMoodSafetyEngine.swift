import Foundation

/// Notices when mood has been low for a while and points to people who
/// can help. Over the last two weeks, each logged day counts once: the
/// daily check-in's mood, else Apple Health's State of Mind for a day the
/// check-in missed, read on the journal's scale. Enough logged days and
/// most of them low, and Today offers 1177 and Mind's line. Never a
/// diagnosis, and put away for two weeks with one tap.
///
/// Pure: the caller hands in the logs and the time it was put away.
enum LowMoodSafetyEngine {

    struct MoodLog: Equatable, Sendable {
        let date: Date
        /// The check-in's 1–5 mood.
        let mood: Int
    }

    static let windowDays = 14
    static let minimumLoggedDays = 5
    /// Low on at least this share of logged days, in percent.
    static let lowSharePercent = 60
    /// A check-in mood at or below this is low: "Low" or "Very low".
    static let lowMoodCeiling = 2
    static let dismissDays = 14

    /// Holds when the card was put away, as seconds since 1970.
    static let dismissedAtKey = "com.peptidesai.app.lowMoodSupport.dismissedAt"

    static func shouldShow(
        checkIns: [MoodLog],
        health: [HealthMood],
        now: Date,
        calendar: Calendar,
        dismissedAt: Date?
    ) -> Bool {
        guard !isDismissed(now: now, dismissedAt: dismissedAt, calendar: calendar) else { return false }
        let moods = dailyMoods(checkIns: checkIns, health: health, now: now, calendar: calendar)
        guard moods.count >= minimumLoggedDays else { return false }
        let low = moods.values.filter { $0 <= lowMoodCeiling }.count
        return low * 100 >= moods.count * lowSharePercent
    }

    static func isDismissed(now: Date, dismissedAt: Date?, calendar: Calendar) -> Bool {
        guard let dismissedAt,
              let until = calendar.date(byAdding: .day, value: dismissDays, to: dismissedAt)
        else { return false }
        return now < until
    }

    /// One 1–5 mood per logged day in the window, keyed by start of day.
    /// A check-in wins over Health on the same day.
    static func dailyMoods(checkIns: [MoodLog], health: [HealthMood], now: Date, calendar: Calendar) -> [Date: Int] {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -(windowDays - 1), to: today) else { return [:] }
        let inWindow: (Date) -> Bool = { $0 >= start && $0 <= today }
        var result: [Date: Int] = [:]
        for (day, moods) in Dictionary(grouping: health, by: { calendar.startOfDay(for: $0.date) }) where inWindow(day) {
            result[day] = StateOfMindEngine.mood(valence: valence(of: moods)).rawValue
        }
        for log in checkIns {
            let day = calendar.startOfDay(for: log.date)
            if inWindow(day) { result[day] = log.mood }
        }
        return result
    }

    /// The day's own mood when one was logged, the newest if several;
    /// otherwise the mean of its momentary feelings. The same rule the
    /// journal reads Health by.
    private static func valence(of moods: [HealthMood]) -> Double {
        let ordered = moods.sorted { $0.date < $1.date }
        if let daily = ordered.last(where: { $0.kind == .daily }) { return daily.valence }
        return ordered.reduce(0) { $0 + $1.valence } / Double(max(1, ordered.count))
    }
}
