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
    /// logged pace. 30 s/km slower is a cautious rule of thumb. It is added
    /// to the faster half of the runs, so runs at the suggested easy pace
    /// don't pull the next suggestion slower, week after week.
    static let easyPaceOffsetSeconds = 30
    /// A run this much longer than the usual one was a long run.
    static let longRunFactor = 1.3
    /// A run this much faster than the usual pace was a hard one.
    static let hardRunPaceMarginSeconds = 20
    static let recentCount = 3
    /// Faster than 2:30 /km or slower than 15:00 /km is a GPS glitch or a
    /// mislabelled walk, not a pace to plan from.
    static let plausiblePace = 150...900
    static let metersPerMile = 1609.344
    /// A single run longer than the longest of the last 30 days raised
    /// overuse injury risk (HR 1.64 at +10–30 %), while week-to-week change
    /// and ACWR did not (Frandsen et al. 2025, BJSM, n ≈ 5 200). So the
    /// suggestion stays within 110 % of that run and the weekly sum is free.
    static let longestRunWindowDays = 30
    static let longestRunFactor = 1.10
    /// Endurance work alongside lifting blunted lower-body strength gains
    /// in men (SMD −0.43; Huiberts et al. 2024, Sports Med). So the day
    /// before a likely leg day the run stays easy and under 45 minutes.
    static let beforeLegDayMaxSeconds = 45 * 60

    /// Nil with fewer than `minimumRuns` runs of at least 1 km in the
    /// last six weeks, on a day that already has a run, and on a day the
    /// legs should rest from running (`needsRunRest`).
    static func suggestion(
        from workouts: [ImportedCardioWorkout],
        now: Date,
        calendar: Calendar = .current
    ) -> Suggestion? {
        let runs = runs(from: workouts, now: now, calendar: calendar)
        guard runs.count >= minimumRuns,
              let newest = runs.first,
              !calendar.isDate(newest.date, inSameDayAs: now),
              !needsRunRest(runs, now: now, calendar: calendar)
        else { return nil }
        let km = min(roundedKm(median(runs.map(\.km))), longestRunCap(runs, now: now, calendar: calendar))
        let pace = Int(median(fasterHalf(runs)).rounded()) + easyPaceOffsetSeconds
        return Suggestion(km: km, paceSecondsPerKm: pace, recent: Array(runs.prefix(recentCount)))
    }

    /// The suggestion shortened to the longest half kilometre under
    /// `beforeLegDayMaxSeconds` at its pace, never under the 3 km shortest
    /// easy run, for the day before a likely leg day.
    static func beforeLegDay(_ suggestion: Suggestion) -> Suggestion {
        let pace = Double(suggestion.paceSecondsPerKm)
        let limit = (Double(beforeLegDayMaxSeconds) / pace * 2).rounded(.up) / 2 - 0.5
        let km = max(min(suggestion.km, limit), distanceRange.lowerBound)
        return Suggestion(km: km, paceSecondsPerKm: suggestion.paceSecondsPerKm, recent: suggestion.recent)
    }

    /// Yesterday's run was long (over 1.3x the usual distance) or hard
    /// (more than 20 s/km faster than the usual pace), or the last two days
    /// both had a run. Hard days followed by easy or rest days is how
    /// endurance athletes spread their load (Seiler 2010); another run on
    /// top only adds to the legs' fatigue.
    static func needsRunRest(_ runs: [Run], now: Date, calendar: Calendar = .current) -> Bool {
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
              let dayBefore = calendar.date(byAdding: .day, value: -2, to: now)
        else { return false }
        let yesterdays = runs.filter { calendar.isDate($0.date, inSameDayAs: yesterday) }
        guard !yesterdays.isEmpty else { return false }
        if runs.contains(where: { calendar.isDate($0.date, inSameDayAs: dayBefore) }) { return true }
        let usualKm = median(runs.map(\.km))
        let usualPace = median(runs.map { Double($0.paceSecondsPerKm) })
        return yesterdays.contains { run in
            run.km > usualKm * longRunFactor
                || Double(run.paceSecondsPerKm) < usualPace - Double(hardRunPaceMarginSeconds)
        }
    }

    /// 110 % of the longest run in the last 30 days, to a tenth of a
    /// kilometre, never under the 3 km shortest easy run. With no run in
    /// those 30 days that shortest run is the cap.
    static func longestRunCap(_ runs: [Run], now: Date, calendar: Calendar = .current) -> Double {
        let since = calendar.date(byAdding: .day, value: -longestRunWindowDays, to: now) ?? now
        let longest = runs.filter { $0.date >= since }.map(\.km).max() ?? 0
        return max((longest * longestRunFactor * 10).rounded() / 10, distanceRange.lowerBound)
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

    /// The paces of the faster half of `runs`, the middle one included
    /// when the count is odd.
    private static func fasterHalf(_ runs: [Run]) -> [Double] {
        let paces = runs.map { Double($0.paceSecondsPerKm) }.sorted()
        return Array(paces.prefix((paces.count + 1) / 2))
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
