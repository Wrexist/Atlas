import Foundation

/// Fits the energy model to the user: each daily check-in's energy rating
/// is set against what the model said when the check-in was first saved,
/// and the gap, recent days weighing most, becomes a personal offset. Few
/// days move it little, so one odd day can't swing the ring. Pure;
/// `EnergyCalibrationLedger` keeps the pairs.
enum EnergyCalibrationEngine {

    struct Pair: Codable, Hashable, Sendable {
        /// The check-in's day, `yyyy-MM-dd`.
        let day: String
        /// The model's energy at check-in time, before any offset.
        let modelled: Double
        /// The check-in's energy rating, 1–5.
        let rating: Int
    }

    // MARK: - Tuning

    /// Ratings 1–5 read as evenly spaced energy levels across the scale.
    static let ratingEnergy: [Int: Double] = [1: 10, 2: 30, 3: 50, 4: 70, 5: 90]
    /// No offset before this many check-ins.
    static let minimumPairs = 7
    /// Shrinks the offset towards zero: with `n` pairs it keeps
    /// `n / (n + shrink)` of the average gap.
    static let shrink = 7.0
    static let maxOffset = 15.0
    /// Pairs older than this many are dropped.
    static let keep = 60
    /// A check-in this many check-ins back counts half as much as today's.
    static let halfLife = 21.0

    /// Points to add to the model, or 0 until enough check-ins agree.
    static func offset(_ pairs: [Pair]) -> Double {
        let gaps = pairs.compactMap { pair in ratingEnergy[pair.rating].map { $0 - pair.modelled } }
        guard gaps.count >= minimumPairs else { return 0 }
        let weights = gaps.indices.map { pow(0.5, Double(gaps.count - 1 - $0) / halfLife) }
        let mean = zip(gaps, weights).reduce(0) { $0 + $1.0 * $1.1 } / weights.reduce(0, +)
        let trust = Double(gaps.count) / (Double(gaps.count) + shrink)
        return min(maxOffset, max(-maxOffset, mean * trust))
    }

    /// The pairs with `pair` added and the oldest dropped. A day already
    /// held keeps the model's value from its first check-in, so editing
    /// the check-in later, or food logged after it, can't move what the
    /// rating is compared against; only the rating changes.
    static func recording(_ pair: Pair, into pairs: [Pair]) -> [Pair] {
        if let held = pairs.firstIndex(where: { $0.day == pair.day }) {
            var updated = pairs
            updated[held] = Pair(day: pair.day, modelled: pairs[held].modelled, rating: pair.rating)
            return updated
        }
        return (pairs + [pair]).suffix(keep).map { $0 }
    }

    /// What the model said of the day up to `date`, before the check-ins'
    /// offset: the mean of its readings from waking, since the check-in
    /// rates how the day has felt, not one moment of it. Nil when a
    /// reading hit empty or full, where the offset can't be taken back
    /// off exactly.
    static func modelled(_ day: BodyEnergyEngine.Day, at date: Date) -> Double? {
        let readings = day.curve.filter { $0.date <= date }
        guard !readings.isEmpty, readings.allSatisfy({ $0.value > 0 && $0.value < 100 }) else { return nil }
        return readings.reduce(0) { $0 + $1.value } / Double(readings.count) - day.personalOffset
    }
}

/// The check-in pairs behind the personal offset, on this device.
enum EnergyCalibrationLedger {
    private static let key = "com.peptidesai.app.energyCalibration.v1"

    static func pairs(in defaults: UserDefaults = .standard) -> [EnergyCalibrationEngine.Pair] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([EnergyCalibrationEngine.Pair].self, from: data)) ?? []
    }

    static func record(_ pair: EnergyCalibrationEngine.Pair, in defaults: UserDefaults = .standard) {
        let pairs = EnergyCalibrationEngine.recording(pair, into: pairs(in: defaults))
        guard let data = try? JSONEncoder().encode(pairs) else { return }
        defaults.set(data, forKey: key)
    }
}
