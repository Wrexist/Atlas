import Foundation

/// The days Apple Health had a workout on (any type, from any app or
/// the Watch), as of the last read that succeeded. Lets a caller tell
/// "Health had nothing" from "Health wasn't read yet".
struct ExternalWorkoutRead: Equatable, Sendable {
    /// Start of each day a workout started or ended on.
    var days: Set<Date>
    /// When the read finished.
    var at: Date

    init(days: Set<Date>, at: Date) {
        self.days = days
        self.at = at
    }

    init(_ workouts: [ImportedCardioWorkout], at: Date, calendar: Calendar) {
        self.init(
            days: Set(workouts.flatMap { [calendar.startOfDay(for: $0.start), calendar.startOfDay(for: $0.end)] }),
            at: at
        )
    }

    /// Read since the start of `now`'s day, so yesterday is in it whole.
    func isFresh(now: Date, calendar: Calendar) -> Bool {
        at >= calendar.startOfDay(for: now)
    }
}
