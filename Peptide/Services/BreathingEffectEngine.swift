import Foundation

/// Did slow breathing calm the body? Heart rate in the 20 minutes before
/// a session against the 15 minutes after it, from the watch's own
/// readings. The watch reads heart rate only every few minutes at rest,
/// so "after" often arrives later than the session ends; until then the
/// session shows without a result.
enum BreathingEffectEngine {
    static let beforeWindow: TimeInterval = 20 * 60
    static let afterWindow: TimeInterval = 15 * 60

    struct Session: Equatable, Sendable {
        let interval: DateInterval
        /// Median bpm before and after; nil until the watch has a reading.
        let before: Int?
        let after: Int?

        var drop: Int? {
            guard let before, let after else { return nil }
            return before - after
        }
    }

    static func sessions(_ intervals: [DateInterval], readings: [NightlyVitalsEngine.Reading]) -> [Session] {
        intervals.map { interval in
            let before = readings.filter { $0.date >= interval.start.addingTimeInterval(-beforeWindow) && $0.date < interval.start }
            let after = readings.filter { $0.date > interval.end && $0.date <= interval.end.addingTimeInterval(afterWindow) }
            return Session(interval: interval, before: median(before), after: median(after))
        }
    }

    private static func median(_ readings: [NightlyVitalsEngine.Reading]) -> Int? {
        let values = readings.map(\.value).sorted()
        guard !values.isEmpty else { return nil }
        let middle = values.count / 2
        let value = values.count.isMultiple(of: 2) ? (values[middle - 1] + values[middle]) / 2 : values[middle]
        return Int(value.rounded())
    }
}

/// Finished slow-breathing sessions, on this device only, newest last.
enum BreathingLog {
    private static let key = "atlas.breathing.sessions"
    static let kept = 60

    static func record(_ interval: DateInterval, defaults: UserDefaults = .standard) {
        var all = sessions(defaults: defaults)
        all.append(interval)
        let flat = all.suffix(kept).flatMap { [$0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970] }
        defaults.set(flat, forKey: key)
    }

    static func sessions(defaults: UserDefaults = .standard) -> [DateInterval] {
        let flat = defaults.array(forKey: key) as? [Double] ?? []
        return stride(from: 0, to: flat.count - 1, by: 2).compactMap { index in
            let start = Date(timeIntervalSince1970: flat[index])
            let end = Date(timeIntervalSince1970: flat[index + 1])
            return end > start ? DateInterval(start: start, end: end) : nil
        }
    }
}
