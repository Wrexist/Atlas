import Foundation

/// Fits the energy model to the user: each daily check-in's "how
/// energetic are you right now" rating is set against what the model said
/// at that moment, and the gap, recent days weighing most, becomes a
/// personal offset. After a month the spread is fitted too, for someone
/// whose good and bad days differ more, or less, than the model's. Few
/// days move it little, so one odd day can't swing the ring. Pure;
/// `EnergyCalibrationLedger` keeps the pairs.
enum EnergyCalibrationEngine {

    /// How a model reading becomes the user's:
    /// `reading + offset + (slope - 1) * (reading - pivot)`.
    struct Personal: Equatable, Sendable {
        var offset = 0.0
        var slope = 1.0
        /// The model's average across the fitted days, so the slope
        /// stretches readings around the user's usual level.
        var pivot = 50.0

        static let identity = Personal()

        /// Points added to a model reading.
        func adjustment(_ reading: Double) -> Double {
            offset + (slope - 1) * (reading - pivot)
        }

        /// The model reading behind a personal one, the inverse of
        /// `reading + adjustment(reading)`.
        func modelReading(_ personal: Double) -> Double {
            (personal - offset + (slope - 1) * pivot) / slope
        }
    }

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
    /// The spread is fitted from this many check-ins, held within
    /// `slopeRange` and shrunk towards 1 the same way.
    static let minimumPairsForSlope = 30
    static let slopeShrink = 30.0
    static let slopeRange = 0.6...1.4

    /// Points to add to the model, or 0 until enough check-ins agree.
    static func offset(_ pairs: [Pair]) -> Double {
        personal(pairs).offset
    }

    /// The fit for these check-ins: an offset from 7 of them, a slope
    /// from 30, both shrunk towards no change while they are few.
    static func personal(_ pairs: [Pair]) -> Personal {
        let points = pairs.compactMap { pair in ratingEnergy[pair.rating].map { (x: pair.modelled, y: $0) } }
        let n = Double(points.count)
        guard points.count >= minimumPairs else { return .identity }
        let weights = points.indices.map { pow(0.5, Double(points.count - 1 - $0) / halfLife) }
        let total = weights.reduce(0, +)
        let meanX = zip(points, weights).reduce(0) { $0 + $1.0.x * $1.1 } / total
        let meanY = zip(points, weights).reduce(0) { $0 + $1.0.y * $1.1 } / total
        let offset = min(maxOffset, max(-maxOffset, (meanY - meanX) * n / (n + shrink)))
        var slope = 1.0
        let spread = zip(points, weights).reduce(0) { $0 + $1.1 * pow($1.0.x - meanX, 2) }
        if points.count >= minimumPairsForSlope, spread > 0 {
            let covariance = zip(points, weights).reduce(0) { $0 + $1.1 * ($1.0.x - meanX) * ($1.0.y - meanY) }
            let fitted = min(slopeRange.upperBound, max(slopeRange.lowerBound, covariance / spread))
            slope = 1 + (fitted - 1) * n / (n + slopeShrink)
        }
        return Personal(offset: offset, slope: slope, pivot: meanX)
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

    /// What the model said at `date`, before the user's own fit: the
    /// reading at or just before it, since the check-in asks how
    /// energetic the user is right now. Nil before waking, or when the
    /// reading sat at empty or full, where the fit can't be taken back
    /// off exactly.
    static func modelled(_ day: BodyEnergyEngine.Day, at date: Date) -> Double? {
        guard let reading = day.curve.last(where: { $0.date <= date }), reading.value > 0, reading.value < 100 else { return nil }
        return day.personal.modelReading(reading.value)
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

    static func erase(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}
