import Foundation

/// An easy run sized from the user's own recent runs in Apple Health:
/// their usual distance at a slower, conversational pace. Today's plan
/// offers it in place of plain easy cardio once there are enough runs to
/// read. Pure, so every rule is pinned by a test.
enum RunPlanEngine {
    /// One run the suggestion read.
    struct Run: Equatable, Sendable {
        let date: Date
        let meters: Double
        let seconds: TimeInterval

        var km: Double { meters / 1000 }
        var paceSecondsPerKm: Int { Int((seconds / km).rounded()) }
    }

    struct Suggestion: Equatable, Sendable {
        let km: Double
        let paceSecondsPerKm: Int
        /// The newest runs, newest first, for "Why?".
        let recent: [Run]
    }

    /// Six weeks: long enough to hold a few runs at one or two a week,
    /// short enough to follow the current fitness.
    static let windowDays = 42
    static let minimumRuns = 3
    /// Shorter "runs" are warm-ups or GPS blips, not a run to size from.
    static let minimumMeters = 1000.0
    static let distanceRange = 3.0...12.0
    /// Heuristic, not a measured threshold: easy runs sit below the first
    /// ventilatory threshold, where talking stays easy, and for most
    /// recreational runners that is somewhat slower than their usual
    /// logged pace. 30 s/km slower is a cautious rule of thumb.
    static let easyPaceOffsetSeconds = 30
    static let recentCount = 3
    /// Faster than 2:30 /km or slower than 15:00 /km is a GPS glitch or a
    /// mislabelled walk, not a pace to plan from.
    static let plausiblePace = 150...900
    static let metersPerMile = 1609.344

    /// Nil with fewer than `minimumRuns` runs of at least 1 km in the
    /// last six weeks, and on a day that already has a run.
    static func suggestion(
        from workouts: [ImportedCardioWorkout],
        now: Date,
        calendar: Calendar = .current
    ) -> Suggestion? {
        let runs = runs(from: workouts, now: now, calendar: calendar)
        guard runs.count >= minimumRuns,
              let newest = runs.first,
              !calendar.isDate(newest.date, inSameDayAs: now)
        else { return nil }
        let km = roundedKm(median(runs.map(\.km)))
        let pace = Int(median(runs.map { Double($0.paceSecondsPerKm) }).rounded()) + easyPaceOffsetSeconds
        return Suggestion(km: km, paceSecondsPerKm: pace, recent: Array(runs.prefix(recentCount)))
    }

    /// The runs the suggestion reads, newest first.
    static func runs(
        from workouts: [ImportedCardioWorkout],
        now: Date,
        calendar: Calendar = .current
    ) -> [Run] {
        let since = calendar.date(byAdding: .day, value: -windowDays, to: now) ?? now
        return workouts
            .filter { $0.activity == .running && $0.start >= since && $0.start <= now && $0.duration > 0 }
            .compactMap { workout in
                guard let meters = workout.distanceMeters, meters >= minimumMeters else { return nil }
                let run = Run(date: workout.start, meters: meters, seconds: workout.duration)
                return plausiblePace.contains(run.paceSecondsPerKm) ? run : nil
            }
            .sorted { $0.date > $1.date }
    }

    /// What a cached plan's easy run was worked out from: the suggestion's
    /// distance, pace and the runs "Why?" lists, or "none". A run Health
    /// corrects, adds or removes changes it, so the plan follows.
    static func planKey(_ suggestion: Suggestion?) -> String {
        guard let suggestion else { return "none" }
        let recent = suggestion.recent.map { run in
            "\(run.date.timeIntervalSinceReferenceDate):\(run.meters):\(run.seconds)"
        }
        return (["\(suggestion.km)", "\(suggestion.paceSecondsPerKm)"] + recent).joined(separator: "|")
    }

    /// "5:30", per kilometre or, in imperial, per mile.
    static func paceLabel(secondsPerKm: Int, unit: MeasurementUnit) -> String {
        let seconds = unit == .metric ? secondsPerKm : Int((Double(secondsPerKm) * metersPerMile / 1000).rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// To the nearest half kilometre, inside `distanceRange`.
    private static func roundedKm(_ km: Double) -> Double {
        min(max((km * 2).rounded() / 2, distanceRange.lowerBound), distanceRange.upperBound)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
