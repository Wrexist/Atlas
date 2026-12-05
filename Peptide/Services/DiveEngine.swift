import Foundation

/// A dive's depth profile and water temperature, from the samples Apple
/// Watch Ultra's Depth app (or a dive computer app such as Oceanic+)
/// writes to Health while submerged. Pure value-in / value-out so it
/// tests without HealthKit.
enum DiveEngine {

    struct Point: Equatable, Sendable {
        let date: Date
        let meters: Double
    }

    struct Profile: Equatable, Sendable {
        /// Oldest first, thinned to at most `maxChartPoints`.
        let points: [Point]
        let maxDepth: Double
        /// Mean of the readings taken below `surfaceMeters`.
        let averageDepth: Double
        /// Seconds spent below `surfaceMeters`; surface intervals don't count.
        let timeUnderwater: TimeInterval
        /// Coldest water reading during the dive, °C.
        let coldestWater: Double?
    }

    /// Shallower than this is the surface: a snorkel between dives isn't depth.
    static let surfaceMeters = 0.5
    /// Plenty for a phone-wide chart; the Watch samples about once a second.
    static let maxChartPoints = 120

    /// Nil when nothing in the readings went below the surface.
    static func profile(depths: [Point], waterTemperatures: [Double]) -> Profile? {
        let sorted = depths.sorted { $0.date < $1.date }
        let submerged = sorted.filter { $0.meters >= surfaceMeters }
        guard let deepest = submerged.map(\.meters).max() else { return nil }
        return Profile(
            points: thinned(sorted),
            maxDepth: deepest,
            averageDepth: submerged.reduce(0) { $0 + $1.meters } / Double(submerged.count),
            timeUnderwater: timeUnderwater(sorted),
            coldestWater: waterTemperatures.min()
        )
    }

    /// Sums the spans between neighbouring readings that are both below the
    /// surface. A surface interval shows up as surface readings, so it drops
    /// out. Readings aren't evenly spaced: the series can thin out while the
    /// depth holds steady, so a long span between two deep readings still counts.
    static func timeUnderwater(_ sorted: [Point]) -> TimeInterval {
        zip(sorted, sorted.dropFirst()).reduce(0) { total, pair in
            let submerged = pair.0.meters >= surfaceMeters && pair.1.meters >= surfaceMeters
            return submerged ? total + pair.1.date.timeIntervalSince(pair.0.date) : total
        }
    }

    /// Every n-th point, plus the deepest, so the chart's floor stays true.
    static func thinned(_ points: [Point]) -> [Point] {
        guard points.count > maxChartPoints else { return points }
        let step = Int((Double(points.count) / Double(maxChartPoints)).rounded(.up))
        var kept = stride(from: 0, to: points.count, by: step).map { points[$0] }
        if let deepest = points.max(by: { $0.meters < $1.meters }), !kept.contains(deepest) {
            kept.append(deepest)
            kept.sort { $0.date < $1.date }
        }
        return kept
    }

    // MARK: - Display

    private static let feetPerMeter = 3.28084

    static func depthLabel(_ meters: Double, unit: MeasurementUnit) -> String {
        unit == .imperial
            ? (meters * feetPerMeter).formatted(.number.precision(.fractionLength(0))) + " ft"
            : meters.formatted(.number.precision(.fractionLength(1))) + " m"
    }

    static func durationLabel(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    static func temperatureLabel(_ celsius: Double, unit: MeasurementUnit) -> String {
        unit == .imperial
            ? (celsius * 9 / 5 + 32).formatted(.number.precision(.fractionLength(0))) + " °F"
            : celsius.formatted(.number.precision(.fractionLength(0...1))) + " °C"
    }
}
