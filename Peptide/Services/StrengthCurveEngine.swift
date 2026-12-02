import Foundation

/// One lift's best per workout over time, and how far it has moved since
/// day 1 of the training period: "142 kg e1RM, +6 kg since day 1".
/// Uses the same e1RM as the PR list (`SetEntry.estimatedOneRepMaxKg`:
/// up to 12 reps, no warm-ups); bodyweight lifts count reps instead.
enum StrengthCurveEngine {
    enum Metric: Equatable { case oneRepMax, reps }

    struct Point: Equatable, Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    struct Curve: Equatable {
        let metric: Metric
        /// Oldest first.
        let points: [Point]
        /// The point the change is measured from: the first workout on or
        /// after day 1, else the first ever.
        let baseline: Point
        /// Whether `baseline` falls in the training period's first week, so
        /// it can be called day 1. A lift first done weeks into the period
        /// is measured from that first workout instead.
        let fromDayOne: Bool

        var latest: Point { points[points.count - 1] }
        /// Nil while the latest workout is the baseline itself.
        var change: Double? { latest == baseline ? nil : latest.value - baseline.value }
    }

    /// A curve needs a few points before it says anything.
    static let minimumWorkouts = 3

    static func curve(
        _ sessions: [WorkoutSession],
        exerciseID: String,
        isBodyweight: Bool,
        programStart: Date?,
        calendar: Calendar = .current
    ) -> Curve? {
        let metric: Metric = isBodyweight ? .reps : .oneRepMax
        let points = points(sessions, exerciseID: exerciseID, metric: metric)
        guard points.count >= minimumWorkouts else { return nil }
        let sinceStart = programStart.flatMap { start in points.first { $0.date >= start } }
        let firstWeekEnd = programStart.flatMap {
            calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: $0))
        }
        let fromDayOne = sinceStart.map { baseline in firstWeekEnd.map { baseline.date < $0 } ?? false } ?? false
        return Curve(metric: metric, points: points, baseline: sinceStart ?? points[0], fromDayOne: fromDayOne)
    }

    /// The best set of each finished workout that logged the lift, oldest first.
    static func points(_ sessions: [WorkoutSession], exerciseID: String, metric: Metric) -> [Point] {
        sessions
            .compactMap { session -> Point? in
                guard let finished = session.finishedAt else { return nil }
                let sets = session.exercises.filter { $0.exerciseID == exerciseID }.flatMap(\.sets)
                guard let best = best(of: sets, metric: metric) else { return nil }
                return Point(date: finished, value: best)
            }
            .sorted { $0.date < $1.date }
    }

    private static func best(of sets: [SetEntry], metric: Metric) -> Double? {
        switch metric {
        case .oneRepMax:
            return sets.compactMap(\.estimatedOneRepMaxKg).max()
        case .reps:
            return sets
                .filter { set in
                    // Timed or distance sets keep their value in `reps` too.
                    let countsReps = set.measurement == nil
                        || set.measurement?.kind == .repetitions || set.measurement?.kind == .bodyweight
                    return set.completed && !set.isWarmup && set.reps > 0 && countsReps
                }
                .map { Double($0.reps) }
                .max()
        }
    }
}
