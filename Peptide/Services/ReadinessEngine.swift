import Foundation

/// Whether today's suggested loads should change, from last night's sleep
/// and HRV / resting heart rate against the user's own baseline. Reads the
/// same `RecoveryScoreEngine.Inputs` as the Today screen's Recovery %, so
/// the workout and the dashboard look at the same numbers. Missing data
/// never counts against the user: no reading means a normal day.
enum ReadinessEngine {

    enum Level: String, Codable, Equatable, Sendable {
        case ready, normal, low
    }

    enum Reason: String, Codable, Equatable, Sendable {
        case hrvBelowBaseline
        case restingHeartRateAboveBaseline
        case shortSleep
        case vitalsOutsideRange
        case hrvAboveBaseline
        case typical
        case noData
    }

    struct Assessment: Codable, Equatable, Sendable {
        let level: Level
        let reason: Reason
        /// On a normal day, an objective hint too small to change the day
        /// alone: one overnight vital out of range, or a night between
        /// short and rested. With a low check-in or hard sessions it makes
        /// a lighter day. Optional so readings saved before it still load.
        var mildSignal: Bool?
        /// With a low HRV: whether resting heart rate is also
        /// `nightShiftRestingRiseBpm` or more over baseline. Nil without
        /// resting heart rate data.
        var restingHeartRateRose: Bool?
        /// Overnight signals up together last night and the night before
        /// (`IllnessWatchEngine`). Nil when fewer than two rose last night.
        var illness: IllnessWatchEngine.Nights?

        static let unknown = Assessment(level: .normal, reason: .noData)
    }

    /// How the user says they feel: today's check-in and the effort of
    /// the last two workouts. Subjective, so it never lightens a day on
    /// its own. Nil fields are missing data and count as neutral.
    struct Feel: Equatable, Sendable {
        var energy: Int?
        var sleepQuality: Int?
        var recovery: Int?
        /// `perceivedEffort` of the latest workout, finished yesterday.
        var lastEffort: Int?
        /// `perceivedEffort` of the workout before it.
        var effortBefore: Int?

        static let none = Feel()

        var isLowEnergy: Bool { energy.map { $0 <= ReadinessEngine.lowCheckIn } ?? false }
    }

    /// A check-in answer at or below this, on its 1-5 scale, is low.
    static let lowCheckIn = 2
    /// The latest workout at this effort, after one at `hardEffortBefore`
    /// or more, is a run of hard sessions.
    static let hardEffort = 5
    static let hardEffortBefore = 4

    /// HRV this far under baseline is a recovery deficit, not day-to-day noise.
    static let lowHRVRatio = 0.85
    static let highHRVRatio = 1.05
    /// Resting heart rate moves less than HRV, so a smaller rise counts.
    static let highRHRRatio = 1.07
    static let shortSleepHours = 6.0
    /// A night within this of the sleep target counts as rested: 7 h on
    /// the default 8 h target.
    static let restedSleepMargin = 1.0
    /// Resting heart rate this far over baseline backs up a low HRV after
    /// a night shift, when HRV alone runs low from the shift itself.
    static let nightShiftRestingRiseBpm = 5.0
    /// Overnight vitals outside their range at once that make a low day.
    /// One alone is too often a warm bedroom.
    static let strainSignalsForLow = 2

    /// The first deficit found decides the reason; HRV leads because it's
    /// the strongest of the three signals.
    static func assess(_ inputs: RecoveryScoreEngine.Inputs) -> Assessment {
        let hrv = ratio(inputs.recentHRV, to: inputs.baselineHRV)
        let rhr = ratio(inputs.recentRHR, to: inputs.baselineRHR)
        let sleep = inputs.lastSleepHours.flatMap { $0 > 0 ? $0 : nil }
        // One vital out of range says nothing on its own; with no HRV, resting
        // heart rate or sleep to weigh it against, the day stays unknown.
        if hrv == nil, rhr == nil, sleep == nil, inputs.strainSignals.count < strainSignalsForLow { return .unknown }

        if let hrv, hrv < lowHRVRatio {
            let rose = restingRise(inputs).map { $0 >= nightShiftRestingRiseBpm }
            return Assessment(level: .low, reason: .hrvBelowBaseline, restingHeartRateRose: rose)
        }
        if let rhr, rhr > highRHRRatio { return Assessment(level: .low, reason: .restingHeartRateAboveBaseline) }
        if let sleep, sleep < shortSleepHours { return Assessment(level: .low, reason: .shortSleep) }
        if inputs.strainSignals.count >= strainSignalsForLow {
            return Assessment(level: .low, reason: .vitalsOutsideRange)
        }
        if let hrv, hrv >= highHRVRatio, sleep.map({ $0 >= restedSleepHours(target: inputs.sleepTargetHours) }) ?? true,
           inputs.strainSignals.isEmpty {
            return Assessment(level: .ready, reason: .hrvAboveBaseline)
        }
        let shortOfRested = sleep.map { $0 < restedSleepHours(target: inputs.sleepTargetHours) } ?? false
        let mild = inputs.strainSignals.count == 1 || shortOfRested
        return Assessment(level: .normal, reason: .typical, mildSignal: mild ? true : nil)
    }

    /// Subjective signals in `feel`, 0 to 2: a low check-in (energy, sleep
    /// quality or recovery) and a run of hard sessions count one each.
    static func subjectiveSignals(_ feel: Feel) -> Int {
        let checkIn = [feel.energy, feel.sleepQuality, feel.recovery].contains { ($0 ?? Int.max) <= lowCheckIn }
        let hardRun = (feel.lastEffort ?? 0) >= hardEffort && (feel.effortBefore ?? 0) >= hardEffortBefore
        return (checkIn ? 1 : 0) + (hardRun ? 1 : 0)
    }

    /// Today's check-in and the efforts of the latest workout, when it
    /// finished yesterday, and the one before it. `history` is newest first.
    static func feel(checkIn: OutcomeEntry?, history: [WorkoutSession], now: Date, calendar: Calendar) -> Feel {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let finished = history.filter { $0.finishedAt.map { $0 < calendar.startOfDay(for: now) } ?? false }
        let latest = finished.first.flatMap { session in
            session.finishedAt.map { calendar.isDate($0, inSameDayAs: yesterday) } == true ? session : nil
        }
        return Feel(
            energy: checkIn?.energy,
            sleepQuality: checkIn?.sleepQuality,
            recovery: checkIn?.recovery,
            lastEffort: latest?.perceivedEffort,
            effortBefore: latest == nil ? nil : finished.dropFirst().first?.perceivedEffort
        )
    }

    /// An assessment that came from real Health data, and when.
    struct Reading: Codable, Equatable, Sendable {
        let assessment: Assessment
        let measuredAt: Date
    }

    /// Keep-last-good: Health answers every read with nothing while the
    /// device is locked, which `assess` turns into `.unknown`. An empty read
    /// therefore never replaces a reading taken earlier the same day; a
    /// reading from an earlier day is not today's readiness and is dropped.
    static func retained(fresh: Assessment, last: Reading?, now: Date, calendar: Calendar) -> Assessment {
        guard fresh.reason == .noData, let last, calendar.isDate(last.measuredAt, inSameDayAs: now) else {
            return fresh
        }
        return last.assessment
    }

    /// Sleep that counts as rested against the user's target, never
    /// below a short night.
    static func restedSleepHours(target: Double) -> Double {
        max(shortSleepHours, target - restedSleepMargin)
    }

    private static func restingRise(_ inputs: RecoveryScoreEngine.Inputs) -> Double? {
        guard let recent = inputs.recentRHR, let baseline = inputs.baselineRHR, recent > 0, baseline > 0 else { return nil }
        return recent - baseline
    }

    private static func ratio(_ recent: Double?, to baseline: Double?) -> Double? {
        guard let recent, let baseline, recent > 0, baseline > 0 else { return nil }
        return recent / baseline
    }
}
