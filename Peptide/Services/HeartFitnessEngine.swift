import Foundation

/// The heart's fitness signals Apple Watch records outside sleep: cardio
/// fitness (VO2 max, placed against the user's age group), heart rate
/// recovery one minute after a workout, and the average heart rate while
/// walking. VO2 max is the strongest single predictor of lifespan the
/// watch measures; recovery and walking rate move with it week to week,
/// long before a new VO2 max estimate arrives.
/// Pure value-in / value-out so it tests without HealthKit.
enum HeartFitnessEngine {

    typealias Daily = [(date: Date, value: Double)]

    struct CardioFitness: Equatable, Sendable {
        /// ml/kg/min.
        let latest: Double
        let date: Date
        /// Change against the oldest estimate in the window; nil with one.
        let change: Double?
        /// Date of the estimate `change` is measured from.
        let changeSince: Date?
        /// Share of the user's age and sex group they beat; nil without an age.
        let betterThan: Int?
    }

    struct Recovery: Equatable, Sendable {
        /// Median drop (bpm) over the last `recoveryWorkouts` workouts:
        /// one workout's cool-down says little on its own.
        let typicalDrop: Double
        let workouts: Int
    }

    struct WalkingRate: Equatable, Sendable {
        /// Mean of the last `walkingRecentDays` days with a value, bpm.
        let recent: Double
        /// `recent` minus the mean of the days before them; negative is
        /// a fitter heart. Nil without earlier days.
        let change: Double?
    }

    struct Summary: Equatable, Sendable {
        let cardioFitness: CardioFitness?
        let recovery: Recovery?
        let walking: WalkingRate?

        var isEmpty: Bool { cardioFitness == nil && recovery == nil && walking == nil }
    }

    static let readDays = 90
    static let recoveryWorkouts = 5
    static let walkingRecentDays = 7
    /// A drop at or above this a minute after hard effort is a healthy
    /// recovery; below 12 is the classic warning line.
    static let goodRecoveryDrop: Double = 20

    static func summary(
        vo2Max: Daily,
        recoveryDrops: Daily,
        walkingHeartRate: Daily,
        age: Int?,
        sex: BiologicalSex
    ) -> Summary? {
        let summary = Summary(
            cardioFitness: cardioFitness(vo2Max, age: age, sex: sex),
            recovery: recovery(recoveryDrops),
            walking: walking(walkingHeartRate)
        )
        return summary.isEmpty ? nil : summary
    }

    static func cardioFitness(_ daily: Daily, age: Int?, sex: BiologicalSex) -> CardioFitness? {
        let sorted = daily.sorted { $0.date < $1.date }
        guard let newest = sorted.last else { return nil }
        let oldest = sorted.first
        return CardioFitness(
            latest: newest.value,
            date: newest.date,
            change: sorted.count > 1 ? newest.value - (oldest?.value ?? newest.value) : nil,
            changeSince: sorted.count > 1 ? oldest?.date : nil,
            betterThan: age.flatMap { AgeGroupPercentileEngine.betterThan(.vo2Max, value: newest.value, age: $0, sex: sex) }
        )
    }

    static func recovery(_ drops: Daily) -> Recovery? {
        let recent = drops.sorted { $0.date < $1.date }.suffix(recoveryWorkouts).map { $0.value }
        guard let median = median(recent) else { return nil }
        return Recovery(typicalDrop: median, workouts: recent.count)
    }

    static func walking(_ daily: Daily) -> WalkingRate? {
        let sorted = daily.sorted { $0.date < $1.date }
        let recent = sorted.suffix(walkingRecentDays).map { $0.value }
        guard !recent.isEmpty else { return nil }
        let earlier = sorted.dropLast(recent.count).map { $0.value }
        let recentMean = mean(recent)
        return WalkingRate(recent: recentMean, change: earlier.isEmpty ? nil : recentMean - mean(earlier))
    }

    // MARK: - Private

    private static func mean(_ values: [Double]) -> Double {
        values.reduce(0, +) / Double(values.count)
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }
}
