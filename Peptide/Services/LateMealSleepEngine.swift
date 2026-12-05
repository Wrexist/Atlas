import Foundation

/// Sleep on nights after a late meal against sleep on other nights, from
/// the meals logged in Atlas and the nights in Apple Health. A personal
/// pattern over a few weeks, not causation: a late dinner often comes with
/// a late, busy or social evening, and any of those could be what the night
/// reflects. Pure value-in / value-out so it tests without HealthKit.
enum LateMealSleepEngine {

    /// Compared in this order; on an equally clear difference the first wins.
    enum Metric: CaseIterable, Equatable, Sendable {
        /// Asleep ÷ (asleep + awake), in percent.
        case efficiency
        /// Time asleep, in seconds.
        case asleep
    }

    struct Finding: Equatable, Sendable {
        let metric: Metric
        /// Medians in the metric's unit: percent or seconds.
        let lateMedian: Double
        let otherMedian: Double
        let lateNights: Int
        let otherNights: Int

        /// Late minus other; negative when late nights were lower.
        var difference: Double { lateMedian - otherMedian }
    }

    enum Result: Equatable, Sendable {
        case found(Finding)
        /// Every compared metric differed by less than its clear threshold.
        case noClearDifference(lateNights: Int, otherNights: Int)
        /// Too few nights in one group to compare yet.
        case learning(lateNights: Int, otherNights: Int)
    }

    /// Nights ending within this many days of now.
    static let windowDays = 28
    /// A last meal closer than this to sleep onset makes the night late.
    static let lateGap: TimeInterval = 3 * 3600
    /// Meals further back than this belong to the afternoon, not the evening.
    static let lookback: TimeInterval = 8 * 3600
    static let minimumNightsPerGroup = 5
    /// Smaller differences than these read as no clear difference: a night's
    /// efficiency and duration wobble by about this much on their own.
    static let clearEfficiencyPoints = 2.0
    static let clearAsleep: TimeInterval = 15 * 60

    /// Nil when no night in the window had a meal logged before it, so there
    /// is nothing to compare. Nights with no meal in the `lookback` before
    /// onset are left out rather than counted as early: their timing is
    /// unknown.
    static func result(nights: [SleepScoreEngine.Night], meals: [Date], now: Date) -> Result? {
        let windowStart = now.addingTimeInterval(-Double(windowDays) * 86_400)
        var late: [SleepScoreEngine.Night] = []
        var other: [SleepScoreEngine.Night] = []
        for night in nights where night.end > windowStart && night.end <= now {
            guard let wasLate = isLate(night, meals: meals) else { continue }
            if wasLate { late.append(night) } else { other.append(night) }
        }
        guard !late.isEmpty || !other.isEmpty else { return nil }
        guard late.count >= minimumNightsPerGroup, other.count >= minimumNightsPerGroup else {
            return .learning(lateNights: late.count, otherNights: other.count)
        }

        let findings = Metric.allCases.compactMap { metric -> Finding? in
            guard let lateMedian = median(late.compactMap { value(metric, of: $0) }),
                  let otherMedian = median(other.compactMap { value(metric, of: $0) }) else { return nil }
            return Finding(metric: metric, lateMedian: lateMedian, otherMedian: otherMedian,
                           lateNights: late.count, otherNights: other.count)
        }
        let clear = findings.filter { abs($0.difference) >= threshold($0.metric) }
        guard let clearest = clear.max(by: { clarity($0) < clarity($1) }) else {
            return .noClearDifference(lateNights: late.count, otherNights: other.count)
        }
        return .found(clearest)
    }

    /// The first asleep moment: the night's start, past any awake stretch
    /// that opens it (lying in bed before falling asleep).
    static func onset(of night: SleepScoreEngine.Night) -> Date {
        guard let first = night.awakeSpans.first, first.start == night.start else { return night.start }
        return first.end
    }

    // MARK: - Private

    /// True when the last meal before onset came within `lateGap`; nil when
    /// no meal fell in the `lookback` before onset. Meals logged after onset
    /// (a midnight snack, a next-morning entry) are ignored.
    private static func isLate(_ night: SleepScoreEngine.Night, meals: [Date]) -> Bool? {
        let onset = onset(of: night)
        let lastMeal = meals.filter { $0 <= onset && onset.timeIntervalSince($0) <= lookback }.max()
        return lastMeal.map { onset.timeIntervalSince($0) < lateGap }
    }

    private static func value(_ metric: Metric, of night: SleepScoreEngine.Night) -> Double? {
        switch metric {
        case .efficiency:
            let inBed = night.asleep + night.awake
            return inBed > 0 ? night.asleep / inBed * 100 : nil
        case .asleep:
            return night.asleep
        }
    }

    /// How many thresholds a difference spans, so minutes and points compare.
    private static func clarity(_ finding: Finding) -> Double {
        abs(finding.difference) / threshold(finding.metric)
    }

    private static func threshold(_ metric: Metric) -> Double {
        switch metric {
        case .efficiency: clearEfficiencyPoints
        case .asleep: clearAsleep
        }
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
