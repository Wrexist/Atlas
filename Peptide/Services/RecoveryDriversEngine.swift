import Foundation

/// Which habits line up with a higher or lower overnight HRV, from the
/// user's own nights. Each factor splits the last 60 nights into nights
/// with it and nights without, and the two medians of HRV against the
/// user's 28-day median are compared. An association, never a cause: a
/// hard training day, a late dinner or a short night often comes with
/// stress, travel or illness, and any of those could be what HRV reflects.
/// Pure value-in / value-out so it tests without HealthKit.
enum RecoveryDriversEngine {

    enum Factor: String, Hashable, CaseIterable, Codable, Sendable {
        /// The last logged meal came within 3 h of falling asleep.
        case lateMeal
        /// The day before was in the top third of the user's training days;
        /// compared with rest days.
        case hardTraining
        /// Time asleep fell more than 45 min short of the user's median.
        case shortSleep
    }

    struct Effect: Equatable, Sendable {
        let factor: Factor
        /// Median HRV on nights with the factor minus nights without, in ms.
        let deltaMs: Double
        /// `deltaMs` as a percentage of the 28-day median.
        let percent: Double
        let withNights: Int
        let withoutNights: Int
    }

    enum Result: Equatable, Sendable {
        /// Up to `maxEffects`, largest first.
        case patterns([Effect], baseline: Double)
        /// Every factor with enough nights differed by less than
        /// `meaningfulPercent`. `compared` lists those factors, in
        /// `Factor.allCases` order; the rest are still learning.
        case noClearPattern(baseline: Double, compared: [Factor])
        /// No factor has `minimumNights` on both sides yet; `nights` is the
        /// smaller side of the factor closest to it.
        case learning(nights: Int, needed: Int)
    }

    /// Nights looked back over.
    static let windowNights = 60
    /// Nights the user's own HRV baseline is the median of.
    static let baselineNights = 28
    /// Nights needed on each side before a factor is compared.
    static let minimumNights = 8
    /// Smaller differences than this read as ordinary night-to-night wobble.
    static let meaningfulPercent = 5.0
    static let maxEffects = 3
    /// A night this much shorter than the user's median counts as short.
    static let shortSleepMargin: TimeInterval = 45 * 60

    /// `hrv` and every exposure are keyed by the start of the day the night
    /// ended; an exposure is true with the factor, false without, and absent
    /// when unknown. Nil when no HRV night falls in the last
    /// `baselineNights`, so there is nothing to compare with.
    static func result(
        hrv: [Date: Double],
        exposures: [Factor: [Date: Bool]],
        now: Date,
        calendar: Calendar
    ) -> Result? {
        let today = calendar.startOfDay(for: now)
        guard let windowStart = calendar.date(byAdding: .day, value: -windowNights, to: today),
              let baselineStart = calendar.date(byAdding: .day, value: -baselineNights, to: today) else { return nil }
        let inWindow = hrv.filter { $0.key > windowStart && $0.key <= today }
        guard let baseline = median(inWindow.filter { $0.key > baselineStart }.map(\.value)), baseline > 0 else {
            return nil
        }

        var closest = 0
        var compared: [Factor] = []
        var effects: [Effect] = []
        for factor in Factor.allCases {
            var withFactor: [Double] = []
            var withoutFactor: [Double] = []
            for (day, exposed) in exposures[factor] ?? [:] {
                guard let value = inWindow[day] else { continue }
                if exposed { withFactor.append(value - baseline) } else { withoutFactor.append(value - baseline) }
            }
            guard withFactor.count >= minimumNights, withoutFactor.count >= minimumNights,
                  let withMedian = median(withFactor), let withoutMedian = median(withoutFactor) else {
                closest = max(closest, min(withFactor.count, withoutFactor.count))
                continue
            }
            compared.append(factor)
            let delta = withMedian - withoutMedian
            let percent = delta / baseline * 100
            guard abs(percent) >= meaningfulPercent else { continue }
            effects.append(Effect(factor: factor, deltaMs: delta, percent: percent,
                                  withNights: withFactor.count, withoutNights: withoutFactor.count))
        }

        guard !compared.isEmpty else { return .learning(nights: closest, needed: minimumNights) }
        guard !effects.isEmpty else { return .noClearPattern(baseline: baseline, compared: compared) }
        let top = effects.sorted { abs($0.percent) > abs($1.percent) }.prefix(maxEffects)
        return .patterns(Array(top), baseline: baseline)
    }

    // MARK: - Exposures

    /// Nights after a day in the top third of the user's training days (by
    /// minutes × effort) are with; nights after a day with no workout are
    /// without; nights after a moderate day are left out. Empty without a
    /// workout, since rest days can't be told from workouts never recorded.
    static func hardTrainingNights(
        workouts: [TrainingLoadEngine.Workout],
        wakeDays: [Date],
        calendar: Calendar
    ) -> [Date: Bool] {
        guard !workouts.isEmpty else { return [:] }
        let rated = workouts.compactMap(\.effort)
        let fill = rated.isEmpty ? TrainingLoadEngine.fallbackEffort : rated.reduce(0, +) / Double(rated.count)
        let loadByDay = Dictionary(grouping: workouts) { calendar.startOfDay(for: $0.start) }
            .mapValues { $0.reduce(0) { $0 + $1.minutes * ($1.effort ?? fill) } }
        let sorted = loadByDay.values.sorted(by: >)
        let threshold = sorted[(sorted.count + 2) / 3 - 1]

        var nights: [Date: Bool] = [:]
        for wakeDay in wakeDays {
            guard let day = calendar.date(byAdding: .day, value: -1, to: wakeDay) else { continue }
            if let load = loadByDay[day] {
                if load >= threshold { nights[wakeDay] = true }
            } else {
                nights[wakeDay] = false
            }
        }
        return nights
    }

    /// Late or not by `LateMealSleepEngine`'s rule; nights with no meal in
    /// its lookback are left out.
    static func lateMealNights(
        nights: [SleepScoreEngine.Night],
        meals: [Date],
        calendar: Calendar
    ) -> [Date: Bool] {
        var result: [Date: Bool] = [:]
        for night in nights {
            guard let late = LateMealSleepEngine.isLate(night, meals: meals) else { continue }
            result[calendar.startOfDay(for: night.end)] = late
        }
        return result
    }

    /// Short against the user's own median time asleep over these nights.
    static func shortSleepNights(nights: [SleepScoreEngine.Night], calendar: Calendar) -> [Date: Bool] {
        guard let typical = median(nights.map(\.asleep)) else { return [:] }
        var result: [Date: Bool] = [:]
        for night in nights {
            result[calendar.startOfDay(for: night.end)] = night.asleep < typical - shortSleepMargin
        }
        return result
    }

    // MARK: - Private

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
