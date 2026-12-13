import Foundation

/// Last night's vitals from Apple Watch, each against the user's own
/// normal range: resting heart rate, HRV, breathing rate, blood oxygen,
/// wrist temperature and breathing disturbances. The idea is Apple's
/// Vitals app — one value out of range is noise, several at once often
/// mean illness, alcohol, a hard late session or a bad night — but
/// computed here, because HealthKit exposes the samples, not Apple's flags.
///
/// The range is the median of up to four weeks of earlier nights, plus or
/// minus twice their spread (median absolute deviation, so one odd night
/// doesn't widen it) and never narrower than the metric's own noise floor.
/// Pure value-in / value-out so it tests without HealthKit.
enum NightlyVitalsEngine {

    enum Metric: String, CaseIterable, Sendable {
        case restingHeartRate, hrv, respiratoryRate, oxygenSaturation, wristTemperature, breathingDisturbances

        /// The direction that means something. A low resting heart rate or
        /// a high HRV is good news, and a high blood-oxygen reading is
        /// just a reading, so only the other side is ever flagged.
        var concern: Concern {
            switch self {
            case .restingHeartRate, .respiratoryRate, .breathingDisturbances: .high
            case .hrv, .oxygenSaturation: .low
            case .wristTemperature: .both
            }
        }

        /// Decimals the value and its range are shown with. The flag is
        /// judged at the same precision, so "94 %" is never Low next to
        /// a normal that reads "94–98 %".
        var displayDigits: Int {
            switch self {
            case .respiratoryRate, .breathingDisturbances, .wristTemperature: 1
            case .restingHeartRate, .hrv, .oxygenSaturation: 0
            }
        }

        /// Half-width the range never goes under. Below it, a sensor's
        /// night-to-night noise would flag perfectly ordinary nights.
        func minimumHalfWidth(median: Double) -> Double {
            switch self {
            case .restingHeartRate: 3
            case .hrv: max(5, median * 0.15)
            case .respiratoryRate: 1
            case .oxygenSaturation: 2
            case .wristTemperature: 0.5
            case .breathingDisturbances: 3
            }
        }
    }

    enum Concern: Sendable { case high, low, both }

    struct Reading: Equatable, Sendable {
        let date: Date
        let value: Double
    }

    enum Status: Equatable, Sendable {
        case typical, high, low
        /// Fewer than `minBaselineNights` earlier nights to compare with.
        case calibrating(nights: Int)

        var isOutOfRange: Bool { self == .high || self == .low }
    }

    struct Vital: Equatable, Sendable {
        let metric: Metric
        let value: Double
        /// The user's normal range; nil while calibrating.
        let range: ClosedRange<Double>?
        /// Median of the earlier nights, for showing a deviation (wrist
        /// temperature reads as "+0.3 °C", not an absolute).
        let median: Double?
        let status: Status
        /// Earlier nights the range was built from.
        var baselineNights = 0

        var isCalibrating: Bool { if case .calibrating = status { true } else { false } }
    }

    struct Summary: Equatable, Sendable {
        /// Start of the wake-up day the night belongs to.
        let night: Date
        /// True for the night that ended this morning.
        let isLastNight: Bool
        /// In `Metric.allCases` order; a metric without a reading that
        /// night is left out.
        let vitals: [Vital]
        /// The night before `night`, each vital against the nights before
        /// it, for a rise that holds two nights in a row.
        var nightBefore: [Vital] = []

        var outOfRange: [Vital] { vitals.filter(\.status.isOutOfRange) }
        /// The out-of-range vitals Recovery doesn't already score (it
        /// reads HRV and resting heart rate itself), and only for the night
        /// that ended this morning: yesterday's night says nothing about today.
        /// A cool wrist is shown but not counted: a loose strap or a cold
        /// room explains it far more often than the body does.
        var strainSignals: [Metric] {
            guard isLastNight else { return [] }
            return outOfRange
                .filter { $0.metric != .restingHeartRate && $0.metric != .hrv }
                .filter { !($0.metric == .wristTemperature && $0.status == .low) }
                .map(\.metric)
        }
        var isCalibrating: Bool { !vitals.isEmpty && vitals.allSatisfy(\.isCalibrating) }
        /// Vitals still learning the user's normal while others are judged.
        var stillCalibrating: Int { vitals.filter(\.isCalibrating).count }
        /// The most earlier nights any judged vital was compared with.
        var baselineNights: Int { vitals.filter { !$0.isCalibrating }.map(\.baselineNights).max() ?? 0 }
    }

    /// Apple's Vitals app wants about a week of nights before it judges.
    static let minBaselineNights = 7
    /// Wrist blood oxygen and breathing rate are noisy: a night with fewer
    /// readings than this during sleep is left out rather than judged.
    static let minSamplesPerNight = 3
    static let baselineWindowNights = 28
    /// Days of history to read for a full baseline plus last night.
    static let readDays = baselineWindowNights + 2
    /// Spread multiplier: about 95 % of ordinary nights land inside.
    static let spreadMultiplier = 2.0
    /// Scales a median absolute deviation to a standard deviation.
    private static let madScale = 1.4826

    /// The newest night that ended today or yesterday, with every metric
    /// measured that night judged against the nights before it. Nil when
    /// no metric has a reading from either night.
    static func summary(nightly: [Metric: [Date: Double]], now: Date, calendar: Calendar) -> Summary? {
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
        let recentNights = nightly.values.flatMap(\.keys).filter { $0 == today || $0 == yesterday }
        guard let night = recentNights.max() else { return nil }

        let vitals = judged(on: night, nightly: nightly)
        guard !vitals.isEmpty else { return nil }
        let before = calendar.date(byAdding: .day, value: -1, to: night).map { judged(on: $0, nightly: nightly) } ?? []
        return Summary(night: night, isLastNight: night == today, vitals: vitals, nightBefore: before)
    }

    /// Every metric measured on `night`, judged against the nights before it.
    private static func judged(on night: Date, nightly: [Metric: [Date: Double]]) -> [Vital] {
        Metric.allCases.compactMap { metric -> Vital? in
            guard let series = nightly[metric], let value = series[night] else { return nil }
            let earlier = series.filter { $0.key < night }.sorted { $0.key < $1.key }.suffix(baselineWindowNights).map { $0.value }
            return vital(metric, value: value, baseline: Array(earlier))
        }
    }

    /// One value against its baseline nights.
    static func vital(_ metric: Metric, value: Double, baseline: [Double]) -> Vital {
        guard baseline.count >= minBaselineNights, let median = median(baseline) else {
            return Vital(metric: metric, value: value, range: nil, median: nil, status: .calibrating(nights: baseline.count), baselineNights: baseline.count)
        }
        let mad = Self.median(baseline.map { abs($0 - median) }) ?? 0
        let halfWidth = max(spreadMultiplier * mad * madScale, metric.minimumHalfWidth(median: median))
        if metric == .wristTemperature {
            return wristTemperature(value: value, median: median, halfWidth: halfWidth, nights: baseline.count)
        }
        let range = outward((median - halfWidth)...(median + halfWidth), digits: metric.displayDigits)
        let shown = rounded(value, digits: metric.displayDigits)
        return Vital(
            metric: metric,
            value: value,
            range: range,
            median: median,
            status: status(metric, value: shown, range: range),
            baselineNights: baseline.count
        )
    }

    /// Wrist temperature is shown as a shift from the median against a ±
    /// half-width, so it is judged on those two numbers as shown: both
    /// rounded to 0.1 °C. Fahrenheit is converted from the rounded
    /// Celsius values, where 0.1 °C apart stays at least 0.1 °F apart, so
    /// the verdict agrees with the figures in either unit.
    private static func wristTemperature(value: Double, median: Double, halfWidth: Double, nights: Int) -> Vital {
        let half = (halfWidth * 10).rounded(.up) / 10
        let delta = roundedTemperatureDelta(value - median)
        return Vital(
            metric: .wristTemperature,
            value: value,
            range: (median - half)...(median + half),
            median: median,
            status: status(.wristTemperature, value: delta, range: -half...half),
            baselineNights: nights
        )
    }

    /// A wrist-temperature shift (°C) at the precision it is shown with.
    static func roundedTemperatureDelta(_ celsius: Double) -> Double {
        rounded(celsius, digits: 1)
    }

    /// Averages samples that fall inside a night's sleep, keyed by that
    /// night's wake-up day. A daytime blood-oxygen spot check or an HRV
    /// reading during a workout says nothing about the night.
    /// A wake-up day with fewer than `minimumSamples` readings is left out.
    static func duringSleep(
        _ readings: [Reading],
        nights: [SleepScoreEngine.Night],
        calendar: Calendar,
        minimumSamples: Int = 1
    ) -> [Date: Double] {
        var sums: [Date: (total: Double, count: Int)] = [:]
        for night in nights {
            let inside = readings.filter { $0.date >= night.start && $0.date <= night.end }
            guard !inside.isEmpty else { continue }
            let day = calendar.startOfDay(for: night.end)
            let previous = sums[day] ?? (0, 0)
            sums[day] = (previous.total + inside.reduce(0) { $0 + $1.value }, previous.count + inside.count)
        }
        return sums.filter { $0.value.count >= minimumSamples }.mapValues { $0.total / Double($0.count) }
    }

    /// One value per wake-up day for metrics Apple Watch writes once per
    /// night (wrist temperature, breathing disturbances) or once per day
    /// (resting heart rate), dated by when the sample ended.
    static func perWakeDay(_ readings: [Reading], calendar: Calendar) -> [Date: Double] {
        Dictionary(grouping: readings) { calendar.startOfDay(for: $0.date) }
            .mapValues { $0.reduce(0) { $0 + $1.value } / Double($0.count) }
    }

    /// A temperature *difference* in the user's unit: Fahrenheit scales
    /// by 1.8 with no offset.
    static func displayDelta(_ celsius: Double, unit: MeasurementUnit) -> Double {
        unit == .imperial ? celsius * 9 / 5 : celsius
    }

    // MARK: - Private

    private static func status(_ metric: Metric, value: Double, range: ClosedRange<Double>) -> Status {
        switch metric.concern {
        case .high: value > range.upperBound ? .high : .typical
        case .low: value < range.lowerBound ? .low : .typical
        case .both: value > range.upperBound ? .high : value < range.lowerBound ? .low : .typical
        }
    }

    private static func rounded(_ value: Double, digits: Int) -> Double {
        let scale = pow(10, Double(digits))
        // Half to even, like the number formatter that shows it.
        return (value * scale).rounded(.toNearestOrEven) / scale
    }

    /// Widens a range to the display precision, so the bounds shown are
    /// the bounds judged.
    private static func outward(_ range: ClosedRange<Double>, digits: Int) -> ClosedRange<Double> {
        let scale = pow(10, Double(digits))
        return ((range.lowerBound * scale).rounded(.down) / scale)...((range.upperBound * scale).rounded(.up) / scale)
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }
}
