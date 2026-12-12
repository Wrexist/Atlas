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
    }

    /// Home after this, commute included, was a late shift.
    static let lateHomeMinute = 22 * 60
    /// Less sleep than this was a short night. Readiness's threshold, so
    /// the night that lowers the loads also shortens the session.
    static let shortSleepMinutes = Int(ReadinessEngine.shortSleepHours * 60)
    /// The session length offered on a lighter day.
    static let sessionMinutes = 30

    /// `yesterday` is the shift worked the day before; a night shift
    /// ends this morning, so it always counts. `asleepMinutes` is the
    /// night that ended today; zero means Health had no asleep data.
    /// `readiness` is today's assessment from Health; a low one counts
    /// alone, a mild sign only with at least one signal from `feel`.
    static func reason(
        yesterday: WorkSchedule.Shift?,
        commuteMinutes: Int,
        asleepMinutes: Int?,
        feel: ReadinessEngine.Feel = .none,
        readiness: ReadinessEngine.Assessment = .unknown
    ) -> Reason? {
        if let yesterday, yesterday.endOnStartDay + commuteMinutes > lateHomeMinute {
            return .lateShift
        }
        if let asleep = asleepMinutes, asleep > 0, asleep < shortSleepMinutes {
            return .shortSleep
        }
        if readiness.level == .low {
            return readiness.reason == .shortSleep ? .shortSleep : .lowRecovery
        }
        if readiness.mildSignal == true, ReadinessEngine.subjectiveSignals(feel) > 0 {
            return feel.isLowEnergy ? .lowEnergy : .lowRecovery
        }
        return nil
    }
}
