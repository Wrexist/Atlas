import Foundation

/// How long a workout spent in each of five heart-rate zones, by share of
/// the user's maximum heart rate. Pure value-in / value-out so it tests
/// without HealthKit.
enum HeartRateZoneEngine {

    struct Sample: Equatable, Sendable {
        let date: Date
        let bpm: Double
    }

    struct Zone: Equatable, Sendable, Identifiable {
        /// 1 to 5.
        let index: Int
        let lowerBPM: Int
        /// The next zone's lower bound, exclusive. Nil for the top zone.
        let upperBPM: Int?
        let seconds: TimeInterval

        var id: Int { index }
    }

    struct Summary: Equatable, Sendable {
        /// Five zones, lowest first.
        let zones: [Zone]
        /// Seconds credited to any zone; time under the first zone is left out.
        let totalCounted: TimeInterval
        let averageBPM: Int
        let maxBPM: Int

        /// The zone's part of the counted time, 0 to 1.
        func share(of zone: Zone) -> Double {
            totalCounted > 0 ? zone.seconds / totalCounted : 0
        }
    }

    /// Each zone's lower bound as a share of max heart rate. Below the
    /// first is easy movement and belongs to no zone.
    static let zoneLowerBounds: [Double] = [0.5, 0.6, 0.7, 0.8, 0.9]
    /// A reading stands for at most this long, so a pause or a dropped
    /// strap isn't credited to the zone the last reading was in.
    static let maxGap: TimeInterval = 60
    /// Fewer readings than this is not enough to split a workout into zones.
    static let minimumSamples = 10
    /// Used when the user hasn't entered an age.
    static let fallbackMaxHeartRate = 190

    /// Tanaka's estimate, 208 − 0.7 × age, else `fallbackMaxHeartRate`.
    static func estimatedMaxHeartRate(age: Int?) -> Int {
        guard let age, age > 0 else { return fallbackMaxHeartRate }
        return Int((208 - 0.7 * Double(age)).rounded())
    }

    /// Nil with fewer than `minimumSamples` readings inside the workout, or
    /// when none of its time reached the first zone.
    static func summary(samples: [Sample], start: Date, end: Date, maxHeartRate: Int) -> Summary? {
        guard end > start, maxHeartRate > 0 else { return nil }
        let inside = samples
            .filter { $0.date >= start && $0.date <= end }
            .sorted { $0.date < $1.date }
        guard inside.count >= minimumSamples else { return nil }

        var seconds = Array(repeating: 0.0, count: zoneLowerBounds.count)
        for (offset, sample) in inside.enumerated() {
            guard let zone = zoneIndex(bpm: sample.bpm, maxHeartRate: maxHeartRate) else { continue }
            let next = offset + 1 < inside.count ? inside[offset + 1].date : end
            seconds[zone] += min(max(0, next.timeIntervalSince(sample.date)), maxGap)
        }
        let total = seconds.reduce(0, +)
        guard total > 0 else { return nil }

        let bpms = inside.map(\.bpm)
        return Summary(
            zones: zones(seconds: seconds, maxHeartRate: maxHeartRate),
            totalCounted: total,
            averageBPM: Int((bpms.reduce(0, +) / Double(bpms.count)).rounded()),
            maxBPM: Int((bpms.max() ?? 0).rounded())
        )
    }

    /// 0-based zone, or nil under the first zone. A reading exactly on a
    /// bound belongs to the zone above it.
    static func zoneIndex(bpm: Double, maxHeartRate: Int) -> Int? {
        let share = bpm / Double(maxHeartRate)
        return zoneLowerBounds.lastIndex { share >= $0 }
    }

    /// "12m", "1h 5m".
    static func durationLabel(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    /// "12 minutes", for VoiceOver.
    static func spokenDuration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }

    private static func zones(seconds: [Double], maxHeartRate: Int) -> [Zone] {
        let lowers = zoneLowerBounds.map { Int(($0 * Double(maxHeartRate)).rounded()) }
        return lowers.indices.map { offset in
            Zone(
                index: offset + 1,
                lowerBPM: lowers[offset],
                upperBPM: offset + 1 < lowers.count ? lowers[offset + 1] : nil,
                seconds: seconds[offset]
            )
        }
    }
}
