import Foundation

/// Fits the energy model to the user: each daily check-in's energy rating
/// is set against what the model said at the time of the check-in, and
/// the average gap becomes a personal offset. Few days move it little,
/// so one odd day can't swing the ring. Pure; `EnergyCalibrationLedger`
/// keeps the pairs.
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

    /// Ratings 1–5 read as these energy levels.
    static let ratingEnergy: [Int: Double] = [1: 15, 2: 35, 3: 55, 4: 72, 5: 88]
    /// No offset before this many check-ins.
    static let minimumPairs = 7
    /// Shrinks the offset towards zero: with `n` pairs it keeps
    /// `n / (n + shrink)` of the average gap.
    static let shrink = 7.0
    static let maxOffset = 15.0
    /// Pairs older than this many are dropped.
    static let keep = 60

    /// Points to add to the model, or 0 until enough check-ins agree.
    static func offset(_ pairs: [Pair]) -> Double {
        let gaps = pairs.compactMap { pair in ratingEnergy[pair.rating].map { $0 - pair.modelled } }
        guard gaps.count >= minimumPairs else { return 0 }
        let mean = gaps.reduce(0, +) / Double(gaps.count)
        let weight = Double(gaps.count) / (Double(gaps.count) + shrink)
        return min(maxOffset, max(-maxOffset, mean * weight))
    }

    /// The pairs with today's replaced and the oldest dropped.
    static func recording(_ pair: Pair, into pairs: [Pair]) -> [Pair] {
        (pairs.filter { $0.day != pair.day } + [pair]).suffix(keep).map { $0 }
    }

    /// The model's reading at `date` from a day's curve, without the
    /// personal offset already in it.
    static func modelled(_ day: BodyEnergyEngine.Day, at date: Date) -> Double? {
        let reading = day.curve.last { $0.date <= date } ?? day.curve.first
        guard let reading else { return nil }
        let offset = day.factors.first { $0.factor == .personal }.map { Double($0.points) } ?? 0
        return reading.value - offset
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
