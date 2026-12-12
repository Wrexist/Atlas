import Foundation

/// Whether last night's vitals rose together the way they often do when
/// the body is fighting something off: at least two of resting heart
/// rate, wrist temperature and breathing rate up on the user's own
/// baseline the same night. One night makes a lighter day; two nights in
/// a row make a rest or walk day. It never names a cause. Apple's Vitals
/// app reads the same signals; the thresholds are heuristic, set to
/// catch a clear rise rather than nightly noise. Pure, so every rule is
/// pinned by a test.
enum IllnessWatchEngine {
    enum Signal: String, Codable, CaseIterable, Sendable {
        case restingHeartRate, wristTemperature, respiratoryRate
    }

    /// The signals up on each of the last two nights.
    struct Nights: Codable, Equatable, Sendable {
        var lastNight: Set<Signal>
        var nightBefore: Set<Signal> = []
    }

    /// What the rise makes of today.
    struct Watch: Equatable, Sendable {
        /// Last night's signals, in `Signal.allCases` order.
        let signals: [Signal]
        /// True when the night before rose too.
        let twoNights: Bool
    }

    static let restingRiseBpm = 5.0
    static let temperatureRiseCelsius = 0.5
    static let breathingRisePerMinute = 1.5
    static let signalsNeeded = 2

    /// Last night's and the night before's signals, from the night that
    /// ended this morning. Nil without one, or with fewer than
    /// `signalsNeeded` up last night.
    static func nights(_ summary: NightlyVitalsEngine.Summary?) -> Nights? {
        guard let summary, summary.isLastNight else { return nil }
        let last = signals(summary.vitals)
        guard last.count >= signalsNeeded else { return nil }
        return Nights(lastNight: last, nightBefore: signals(summary.nightBefore))
    }

    /// Today's watch, or nil when last night doesn't count. After a night
    /// shift the sleep moved, and resting heart rate and breathing follow
    /// it, so wrist temperature must be one of the signals.
    static func watch(_ nights: Nights?, afterNightShift: Bool) -> Watch? {
        guard let nights, counts(nights.lastNight, afterNightShift: afterNightShift) else { return nil }
        return Watch(
            signals: Signal.allCases.filter { nights.lastNight.contains($0) },
            twoNights: counts(nights.nightBefore, afterNightShift: afterNightShift)
        )
    }

    /// The signals up against their baseline. A vital still calibrating
    /// has no baseline and never counts.
    static func signals(_ vitals: [NightlyVitalsEngine.Vital]) -> Set<Signal> {
        Set(vitals.compactMap { vital -> Signal? in
            guard let median = vital.median else { return nil }
            let rise = (vital.value - median) * 10
            switch vital.metric {
            case .restingHeartRate: return rise.rounded() >= restingRiseBpm * 10 ? .restingHeartRate : nil
            case .wristTemperature: return rise.rounded() >= temperatureRiseCelsius * 10 ? .wristTemperature : nil
            case .respiratoryRate: return rise.rounded() >= breathingRisePerMinute * 10 ? .respiratoryRate : nil
            case .hrv, .oxygenSaturation, .breathingDisturbances: return nil
            }
        })
    }

    private static func counts(_ signals: Set<Signal>, afterNightShift: Bool) -> Bool {
        signals.count >= signalsNeeded && (!afterNightShift || signals.contains(.wristTemperature))
    }
}
