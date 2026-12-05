import Foundation

/// Whether today's workout should be a short, light one: after a shift
/// that got the user home late, a short night, or a low-energy check-in.
/// Only the suggestion shrinks. The day stays a training day, so a short
/// session still keeps the streak and the minimum day.
enum LighterDayEngine {
    enum Reason: Equatable, Sendable {
        case lateShift, shortSleep, lowEnergy
    }

    /// Home after this, commute included, was a late shift.
    static let lateHomeMinute = 22 * 60
    /// Less sleep than this was a short night.
    static let shortSleepMinutes = 5 * 60
    /// A check-in energy at or below this, on its 1-5 scale, is low.
    static let lowEnergy = 2
    /// The session length offered on a lighter day.
    static let sessionMinutes = 30

    /// `yesterday` is the shift worked the day before; a night shift
    /// ends this morning, so it always counts. `asleepMinutes` is the
    /// night that ended today; zero means Health had no asleep data.
    static func reason(
        yesterday: WorkSchedule.Shift?,
        commuteMinutes: Int,
        asleepMinutes: Int?,
        energy: Int?
    ) -> Reason? {
        if let yesterday, yesterday.endOnStartDay + commuteMinutes > lateHomeMinute {
            return .lateShift
        }
        if let asleep = asleepMinutes, asleep > 0, asleep < shortSleepMinutes {
            return .shortSleep
        }
        if let energy, energy <= lowEnergy {
            return .lowEnergy
        }
        return nil
    }
}
