import Foundation

/// The days Apple Health had a workout on (any type, from any app or
/// the Watch), as of the last read that succeeded. Lets a caller tell
/// "Health had nothing" from "Health wasn't read yet".
struct ExternalWorkoutRead: Equatable, Sendable {
    /// Start of each day a workout started or ended on.
    var days: Set<Date>
    /// Start of each day a training workout started on: everything but a
    /// walk or a cool-down, which are movement, not a session. What the
    /// weekly check-in and summary count beside Atlas's own sessions.
    var trainingDays: Set<Date>
    /// When the read finished.
    var at: Date

    init(days: Set<Date>, trainingDays: Set<Date>? = nil, at: Date) {
        self.days = days
        self.trainingDays = trainingDays ?? days
        self.at = at
    }

    init(_ workouts: [ImportedCardioWorkout], at: Date, calendar: Calendar) {
        self.init(
            days: Set(workouts.flatMap { [calendar.startOfDay(for: $0.start), calendar.startOfDay(for: $0.end)] }),
            trainingDays: Set(workouts.filter { !Self.notTraining.contains($0.activity) }.map { calendar.startOfDay(for: $0.start) }),
            at: at
        )
    }

    static let notTraining: Set<CardioActivity> = [.walking, .cooldown]

    /// Same workouts, read again: nothing to store.
    func sameDays(as other: ExternalWorkoutRead) -> Bool {
        days == other.days && trainingDays == other.trainingDays
    }

    /// Read since the start of `now`'s day, so yesterday is in it whole.
    func isFresh(now: Date, calendar: Calendar) -> Bool {
        at >= calendar.startOfDay(for: now)
    }
}
