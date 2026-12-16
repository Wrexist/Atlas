import Foundation

/// Does the stress estimate follow how the user says they feel? Body
/// and felt stress agree only loosely in research (Campbell & Ehlert
/// 2012), so the estimate earns trust per person: each day's average
/// stress against that day's logged mood, by rank correlation. A low mood
/// on a high-stress day is agreement, so agreement is a negative rho.
enum StressCalibrationEngine {
    /// Days with both a stress average and a mood before any verdict.
    static let minPairs = 14
    /// Rho at or below this counts as following your mood.
    static let agreeingRho = -0.2

    enum Result: Equatable, Sendable {
        /// Still collecting: `pairs` of `minPairs`.
        case learning(pairs: Int)
        /// Higher stress on the days you felt worse.
        case agrees(pairs: Int)
        /// No clear link yet: read it as one signal among others.
        case unclear(pairs: Int)
    }

    /// Mood per day, 1–5: the check-in first; otherwise a whole-day State
    /// of Mind from Health (valence −1…1 → 1…5), capped at 2 when a
    /// stressed or anxious feeling was picked.
    static func feltByDay(
        checkIns: [OutcomeEntry],
        moods: [HealthMood],
        calendar: Calendar
    ) -> [Date: Double] {
        var felt: [Date: Double] = [:]
        for mood in moods where mood.kind == .daily {
            let day = calendar.startOfDay(for: mood.date)
            let value = 3 + 2 * max(-1, min(1, mood.valence))
            felt[day] = mood.feelsStressed ? min(value, 2) : value
        }
        for checkIn in checkIns {
            felt[calendar.startOfDay(for: checkIn.date)] = Double(checkIn.mood)
        }
        return felt
    }

    static func check(
        days: [StressTrendEngine.DaySummary],
        felt: [Date: Double],
        calendar: Calendar
    ) -> Result {
        let pairs = days.compactMap { day -> (Double, Double)? in
            felt[calendar.startOfDay(for: day.date)].map { (Double(day.average), $0) }
        }
        guard pairs.count >= minPairs else { return .learning(pairs: pairs.count) }
        guard let rho = spearman(pairs.map(\.0), pairs.map(\.1)) else { return .unclear(pairs: pairs.count) }
        return rho <= agreeingRho ? .agrees(pairs: pairs.count) : .unclear(pairs: pairs.count)
    }

    /// Spearman's rho with average ranks for ties; nil when either side
    /// never varies.
    static func spearman(_ xs: [Double], _ ys: [Double]) -> Double? {
        guard xs.count == ys.count, xs.count >= 3 else { return nil }
        let rx = ranks(xs)
        let ry = ranks(ys)
        let mx = rx.reduce(0, +) / Double(rx.count)
        let my = ry.reduce(0, +) / Double(ry.count)
        var covariance = 0.0
        var vx = 0.0
        var vy = 0.0
        for index in rx.indices {
            let dx = rx[index] - mx
            let dy = ry[index] - my
            covariance += dx * dy
            vx += dx * dx
            vy += dy * dy
        }
        guard vx > 0, vy > 0 else { return nil }
        return covariance / (vx * vy).squareRoot()
    }

    private static func ranks(_ values: [Double]) -> [Double] {
        let order = values.indices.sorted { values[$0] < values[$1] }
        var result = [Double](repeating: 0, count: values.count)
        var start = 0
        while start < order.count {
            var end = start
            while end + 1 < order.count, values[order[end + 1]] == values[order[start]] { end += 1 }
            let rank = Double(start + end) / 2 + 1
            for position in start...end { result[order[position]] = rank }
            start = end + 1
        }
        return result
    }
}
