import Foundation

/// A week-by-week training load from the workouts in Apple Health:
/// minutes × effort (Apple's 1–10 scale), summed per calendar week and
/// set against the user's own usual week. A plain trend, deliberately
/// not an acute:chronic ratio, whose injury claims don't hold up. Pure
/// value-in / value-out so it tests without HealthKit.
enum TrainingLoadEngine {

    struct Workout: Equatable, Sendable {
        let start: Date
        let minutes: Double
        /// The user's rating, else the watch's estimate; nil when neither exists.
        let effort: Double?
    }

    struct Week: Equatable, Sendable {
        /// Start of the calendar week, on the calendar's `firstWeekday`.
        let start: Date
        let load: Double
        let minutes: Double
        let workouts: Int
    }

    enum Trend: Equatable, Sendable {
        /// This week so far is already above the usual week.
        case higher
        /// The last full week was well below the usual week.
        case lower
        case steady
        /// Too few weeks with workouts to know the usual week yet.
        case learning
    }

    struct Summary: Equatable, Sendable {
        /// Oldest first; the last is the current, still running week.
        let weeks: [Week]
        /// Mean load of the recent full weeks that had a workout.
        let usual: Double?
        let trend: Trend
        /// Workouts with no effort sample, counted at the user's mean effort.
        let estimatedEfforts: Int
        /// True when no workout had an effort, so the gaps used `fallbackEffort`.
        var noRatedEfforts = false

        var thisWeek: Week? { weeks.last }
    }

    /// Full weeks shown before the current one.
    static let fullWeeks = 8
    /// The most recent full weeks with a workout that the usual week is
    /// the mean of; rest weeks are skipped, not counted as zero.
    static let usualWeeks = 4
    /// Weeks with a workout needed before there is a usual week to compare with.
    static let minimumUsualWeeks = 2
    /// This week counts as higher once its load so far passes the usual
    /// week by 30%, and the last full week as lighter when it fell 30%
    /// short. Wide enough that ordinary week-to-week wobble reads steady.
    static let higherRatio = 1.3
    static let lowerRatio = 0.7
    /// The middle of Apple's 1–10 scale, when no workout has an effort at all.
    static let fallbackEffort: Double = 5

    /// Start of the oldest week shown, so the loader reads only what counts.
    static func windowStart(now: Date, calendar: Calendar) -> Date? {
        guard let current = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return nil }
        return calendar.date(byAdding: .weekOfYear, value: -fullWeeks, to: current)
    }

    /// Nil when no workout falls in the window.
    static func summary(workouts: [Workout], now: Date, calendar: Calendar) -> Summary? {
        guard let windowStart = windowStart(now: now, calendar: calendar) else { return nil }
        let inWindow = workouts.filter { $0.start >= windowStart && $0.start <= now }
        guard !inWindow.isEmpty else { return nil }

        let rated = inWindow.compactMap(\.effort)
        let fill = rated.isEmpty ? fallbackEffort : rated.reduce(0, +) / Double(rated.count)
        let byWeek = Dictionary(grouping: inWindow) { calendar.dateInterval(of: .weekOfYear, for: $0.start)?.start }

        let weeks = (0...fullWeeks).compactMap { index -> Week? in
            guard let start = calendar.date(byAdding: .weekOfYear, value: index, to: windowStart) else { return nil }
            let entries = byWeek[start] ?? []
            return Week(
                start: start,
                load: entries.reduce(0) { $0 + $1.minutes * ($1.effort ?? fill) },
                minutes: entries.reduce(0) { $0 + $1.minutes },
                workouts: entries.count
            )
        }
        let usual = usualLoad(fullWeeks: Array(weeks.dropLast()))
        return Summary(
            weeks: weeks,
            usual: usual,
            trend: trend(weeks: weeks, usual: usual),
            estimatedEfforts: inWindow.count - rated.count,
            noRatedEfforts: rated.isEmpty
        )
    }

    private static func usualLoad(fullWeeks: [Week]) -> Double? {
        let active = fullWeeks.filter { $0.workouts > 0 }.suffix(usualWeeks)
        guard active.count >= minimumUsualWeeks else { return nil }
        return active.reduce(0) { $0 + $1.load } / Double(active.count)
    }

    private static func trend(weeks: [Week], usual: Double?) -> Trend {
        guard let usual, let current = weeks.last else { return .learning }
        if current.load > usual * higherRatio { return .higher }
        if weeks.count >= 2, weeks[weeks.count - 2].load < usual * lowerRatio { return .lower }
        return .steady
    }
}
