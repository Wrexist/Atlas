import Foundation

/// Whether today's workout should be a short, light one: after a shift
/// that got the user home late, a short night, low recovery in Health
/// (HRV, resting heart rate, overnight vitals), or a mild sign in Health
/// that a low check-in or a run of hard workouts backs up. How the user
/// feels never lightens a day on its own. The one answer the Now card,
/// the session builder and the workout's lowered loads all read, so they
/// never disagree about the day. The day stays a training day, so a short
/// session still keeps the streak and the minimum day.
enum LighterDayEngine {
    enum Reason: Equatable, Sendable {
        case lateShift, shortSleep, lowRecovery, lowEnergy
        /// Felt stressed most of the last days and the body shows it: a
        /// shorter session at the usual weights.
        case highStress
        /// At least two overnight signals up on the user's baseline
        /// (`IllnessWatchEngine`), named in `Signal.allCases` order.
        case illness([IllnessWatchEngine.Signal])
        /// The same, two nights in a row: a rest or walk day.
        case illnessRest([IllnessWatchEngine.Signal])

        /// A rest or walk day: no workout is asked for, so nothing should
        /// ring for one or count it as missed.
        var advisesRest: Bool {
            if case .illnessRest = self { true } else { false }
        }
    }

    /// Home after this, commute included, was a late shift.
    static let lateHomeMinute = 22 * 60
    /// Less sleep than this was a short night. Readiness's threshold, so
    /// the night that lowers the loads also shortens the session.
    static let shortSleepMinutes = Int(ReadinessEngine.shortSleepHours * 60)
    /// Felt stress and measured stress, for `.highStress`. Felt stress
    /// alone never lightens a day; neither does one tense afternoon.
    struct Stress: Equatable, Sendable {
        /// Days of the last `stressWindowDays` with felt stress, as
        /// `feltStressDays` counts them.
        var feltDays = 0
        /// Today's check-in mood is 1.
        var feltVeryStressedToday = false
        /// Minutes in High stress yesterday while still.
        var highMinutesYesterday: Int?

        static let none = Stress()
    }

    static let stressWindowDays = 5
    static let feltStressDaysNeeded = 3
    /// Yesterday's High minutes that back up felt stress.
    static let highStressMinutesNeeded = 60

    /// The session length offered on a lighter day.
    static let sessionMinutes = 30

    /// `yesterday` is the shift worked the day before; a night shift
    /// ends this morning, so it always counts. One that leaves under
    /// 11 h before `today`'s shift counts too, home before 22:00 or not
    /// (see `WorkScheduleEngine.isShortRest`). `asleepMinutes` is the
    /// night that ended today; zero means Health had no asleep data.
    /// `readiness` is today's assessment from Health; a low one counts
    /// alone, a mild sign only with at least one signal from `feel`.
    /// `afterNightShift` (see `isAfterNightShift`) takes a low HRV alone
    /// off that list: the shift itself lowers it. Signals rising together
    /// overnight (`readiness.illness`) come straight after a late shift,
    /// which already moved the night they would be read from.
    static func reason(
        yesterday: WorkSchedule.Shift?,
        today: WorkSchedule.Shift? = nil,
        commuteMinutes: Int,
        asleepMinutes: Int?,
        feel: ReadinessEngine.Feel = .none,
        readiness: ReadinessEngine.Assessment = .unknown,
        afterNightShift: Bool = false,
        stress: Stress = .none
    ) -> Reason? {
        if let yesterday, yesterday.endOnStartDay + commuteMinutes > lateHomeMinute
            || WorkScheduleEngine.isShortRest(after: yesterday, before: today) {
            return .lateShift
        }
        if let watch = IllnessWatchEngine.watch(readiness.illness, afterNightShift: afterNightShift) {
            return watch.twoNights ? .illnessRest(watch.signals) : .illness(watch.signals)
        }
        if let asleep = asleepMinutes, asleep > 0, asleep < shortSleepMinutes {
            return .shortSleep
        }
        if readiness.level == .low, !(afterNightShift && isHRVAlone(readiness)) {
            return readiness.reason == .shortSleep ? .shortSleep : .lowRecovery
        }
        if readiness.mildSignal == true, ReadinessEngine.subjectiveSignals(feel) > 0 {
            return feel.isLowEnergy ? .lowEnergy : .lowRecovery
        }
        // Stress that lasts over days slows recovery from training
        // (Stults-Kolehmainen et al. 2014), so the session gets shorter,
        // but the weights stay: one stressful day changes nothing.
        let felt = stress.feltDays >= feltStressDaysNeeded || stress.feltVeryStressedToday
        let body = (stress.highMinutesYesterday ?? 0) >= highStressMinutesNeeded || readiness.reason == .hrvBelowBaseline
        if felt, body { return .highStress }
        return nil
    }

    /// Days of the last `stressWindowDays` up to `now` with a check-in
    /// mood of 2 or less, a stressed or anxious State of Mind in Health
    /// (`healthStressedDays`), or "Stressed" named in the check-in. Of
    /// the check-in's words only that one matches Health's stress labels.
    /// A day named by more than one source counts once.
    static func feltStressDays(
        checkIns: [OutcomeEntry],
        healthStressedDays: Set<Date>,
        journal: [HealthJournalEntry],
        now: Date,
        calendar: Calendar
    ) -> Int {
        let today = calendar.startOfDay(for: now)
        guard let windowStart = calendar.date(byAdding: .day, value: -(stressWindowDays - 1), to: today) else { return 0 }
        let lowMood = checkIns.filter { $0.mood <= 2 }.map(\.date)
        let namedStress = journal.filter { Feeling.decoded($0.feelings).contains(.stressed) }.map(\.day)
        let days = (lowMood + Array(healthStressedDays) + namedStress).map { calendar.startOfDay(for: $0) }
        return Set(days.filter { $0 >= windowStart && $0 <= today }).count
    }

    /// Whether a night shift ended the morning before: the next readings
    /// still carry it. One that ended this morning needs no check here: it
    /// gets home past `lateHomeMinute`, so `reason` returns `.lateShift`
    /// before it reads readiness.
    static func isAfterNightShift(dayBefore: WorkSchedule.Shift?) -> Bool {
        dayBefore?.isOvernight ?? false
    }

    /// A low HRV with no resting heart rate rise of 5 bpm to back it up.
    /// No resting heart rate reading counts as HRV alone too: nothing
    /// backs the low HRV up. A short night already made the day lighter
    /// before this is asked.
    private static func isHRVAlone(_ readiness: ReadinessEngine.Assessment) -> Bool {
        readiness.reason == .hrvBelowBaseline && readiness.restingHeartRateRose != true
    }
}
