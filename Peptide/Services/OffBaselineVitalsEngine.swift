import Foundation

/// Which of last night's watch vitals earn a tile in Today's Health
/// monitor. HRV, resting heart rate and sleep always have one; breathing
/// rate, blood oxygen, wrist temperature and breathing disturbances only
/// appear on a morning they sit outside the user's own range, the way
/// Bevel's monitor stays quiet until something is off. The set is
/// `Summary.strainSignals`, so a cool wrist (a loose strap far more often
/// than the body) and an old night never show.
enum OffBaselineVitalsEngine {

    static func shown(_ summary: NightlyVitalsEngine.Summary?) -> [NightlyVitalsEngine.Vital] {
        guard let summary else { return [] }
        let signals = Set(summary.strainSignals)
        return summary.vitals.filter { signals.contains($0.metric) && $0.range != nil }
    }

    /// The vital as a personal-range sample, so it reads like its
    /// neighbours: the normal range as the band, the night's value judged
    /// at the precision it is shown with. Wrist temperature is a shift
    /// from the median, as everywhere else. No "early read" caption: the
    /// vitals engine only judges a vital once it has a week of nights, and
    /// a tile that appears only when something is off has no room to hedge.
    static func sample(_ vital: NightlyVitalsEngine.Vital) -> HealthRangeService.Sample? {
        guard let range = vital.range, let median = vital.median else { return nil }
        let isShift = vital.metric == .wristTemperature
        let latest = isShift
            ? NightlyVitalsEngine.roundedTemperatureDelta(vital.value - median)
            : rounded(vital.value, digits: vital.metric.displayDigits)
        let lower = isShift ? range.lowerBound - median : range.lowerBound
        let upper = isShift ? range.upperBound - median : range.upperBound
        let margin = (upper - lower) / 2
        return HealthRangeService.Sample(
            latest: latest,
            p10: lower - margin,
            p25: lower,
            p75: upper,
            p90: upper + margin,
            direction: vital.metric.concern == .low ? .higherIsBetter : .lowerIsBetter
        )
    }

    private static func rounded(_ value: Double, digits: Int) -> Double {
        let scale = pow(10, Double(digits))
        return (value * scale).rounded() / scale
    }
}
