import Foundation

/// Decides when Today greets the user with last night's sleep and how much
/// energy the body woke up with, and builds what that sheet shows. Pure
/// value-in / value-out like `SleepScoreEngine`, so it tests without
/// HealthKit; `MorningSleepLedger` remembers which night was already shown.
enum MorningSleepEngine {

    /// How the body woke up, from the Recovery score.
    enum Energy: Equatable, Sendable {
        case charged, steady, low
    }

    struct Summary: Equatable, Sendable, Identifiable {
        let night: SleepScoreEngine.Night
        let sleepScore: Int
        /// The Recovery score, 0…100. Nil without HRV / resting heart rate
        /// history, when the sheet leads with the sleep score instead.
        let energy: Int?
        let targetHours: Double

        var id: Date { night.end }
        var energyLevel: Energy? { energy.map(MorningSleepEngine.energyLevel) }
    }

    // MARK: - Tuning

    /// Shorter sleeps are naps or a broken night still in progress, and a
    /// morning greeting for them would be noise.
    static let minimumAsleep: TimeInterval = 3 * 3600
    /// The greeting belongs to the first open after waking. Past this the
    /// day is well under way and the Biology card has the same night.
    static let maximumAge: TimeInterval = 10 * 3600
    /// Recovery at or above this is a charged morning.
    static let chargedFrom = 70
    /// Recovery below this is a low morning.
    static let lowBelow = 45

    // MARK: - Public

    /// True when `night` hasn't been shown yet and is fresh enough to be
    /// this morning's. Keyed by the night's end, so a shift worker sleeping
    /// by day is greeted after that sleep too, and a nap after a shown
    /// night never brings the sheet back.
    static func shouldShow(night: SleepScoreEngine.Night?, lastShownEnd: Date?, now: Date) -> Bool {
        guard let night, night.asleep >= minimumAsleep else { return false }
        let age = now.timeIntervalSince(night.end)
        guard age >= 0, age <= maximumAge else { return false }
        guard let lastShownEnd else { return true }
        // A night that grew by a late sample keeps its start; it is still
        // the night already shown.
        return night.start > lastShownEnd
    }

    static func summary(night: SleepScoreEngine.Night, energy: Int?, targetHours: Double) -> Summary {
        Summary(
            night: night,
            sleepScore: SleepScoreEngine.score(night, targetHours: targetHours),
            energy: energy.map { min(100, max(0, $0)) },
            targetHours: targetHours
        )
    }

    static func energyLevel(_ score: Int) -> Energy {
        if score >= chargedFrom { return .charged }
        return score < lowBelow ? .low : .steady
    }

    /// A good-but-not-perfect night for the screenshot demo.
    static func demo(now: Date = .now) -> Summary {
        let end = now.addingTimeInterval(-25 * 60)
        let start = end.addingTimeInterval(-(7 * 3600 + 34 * 60))
        let night = SleepScoreEngine.Night(
            start: start,
            end: end,
            deep: 68 * 60,
            core: 3 * 3600 + 52 * 60,
            rem: 1 * 3600 + 46 * 60,
            unspecified: 0,
            awake: 18 * 60
        )
        return summary(night: night, energy: 78, targetHours: 8)
    }
}

/// Which night's greeting the user has already seen. One date in standard
/// defaults: it only ever matters on this device, and a reinstall greeting
/// the user once more is harmless.
enum MorningSleepLedger {
    private static let key = "com.peptidesai.app.morningSleep.lastShownEnd"

    static func lastShownEnd(in defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: key) as? Date
    }

    static func markShown(_ night: SleepScoreEngine.Night, in defaults: UserDefaults = .standard) {
        defaults.set(night.end, forKey: key)
    }
}
