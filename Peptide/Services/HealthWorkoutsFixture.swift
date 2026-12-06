#if DEBUG
import Foundation

/// Screenshot runs only. A simulator has no Apple Watch, so this hands the
/// training history the Health workouts a diver's week produces: two dives
/// Health typed properly, one it left as a plain "Workout", and a run,
/// each with the heart rate a watch records through it.
enum HealthWorkoutsFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--health-workouts-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    static func workouts(now: Date = Date()) -> [ImportedCardioWorkout] {
        let rows: [(UUID, CardioActivity, Double, Double, Double?, Double)] = [
            (UUID(uuidString: "6F1C1D2A-0001-4A61-9C1B-2D5E0A7B1001")!, .diving, 1, 67, nil, 410),
            (UUID(uuidString: "6F1C1D2A-0002-4A61-9C1B-2D5E0A7B1002")!, .other, 2, 94, nil, 520),
            (UUID(uuidString: "6F1C1D2A-0003-4A61-9C1B-2D5E0A7B1003")!, .diving, 3, 102, nil, 560),
            (UUID(uuidString: "6F1C1D2A-0004-4A61-9C1B-2D5E0A7B1004")!, .running, 5, 31, 5_420, 380),
        ]
        return rows.map { id, activity, daysAgo, minutes, meters, kcal in
            let start = now.addingTimeInterval(-daysAgo * 86_400)
            let end = start.addingTimeInterval(minutes * 60)
            let beats = heartRate(activity: activity, from: start, to: end).map(\.bpm)
            return ImportedCardioWorkout(
                id: id,
                activity: activity,
                start: start,
                end: end,
                duration: minutes * 60,
                distanceMeters: meters,
                activeKilocalories: kcal,
                averageHeartRate: beats.reduce(0, +) / Double(beats.count),
                sourceName: "Apple Watch"
            )
        }
    }

    /// A recreational dive to 18 m: descent, a stepped bottom, a slow
    /// ascent and a safety stop at 5 m, in 14 °C water.
    static func dive(for workout: ImportedCardioWorkout) -> DiveEngine.Profile? {
        let shape: [(minute: Double, meters: Double)] = [
            (0, 0), (2, 6), (5, 14), (8, 18.4), (14, 17), (20, 15), (27, 12),
            (33, 9), (38, 6), (40, 5), (43, 5), (45, 0),
        ]
        let span = workout.end.timeIntervalSince(workout.start)
        let points = shape.map { step in
            DiveEngine.Point(date: workout.start.addingTimeInterval(span * step.minute / 45), meters: step.meters)
        }
        return DiveEngine.profile(depths: points, waterTemperatures: [15.2, 14.1, 13.8])
    }

    static func heartRate(for workout: ImportedCardioWorkout) -> [HeartRateZoneEngine.Sample] {
        heartRate(activity: workout.activity, from: workout.start, to: workout.end)
    }

    /// A reading every 5 s: a warm-up, a build to a hard finish and a
    /// cool-down. A run follows it as written; a dive or a plain workout
    /// sits lower, so it fills the easy zones instead.
    private static func heartRate(activity: CardioActivity, from start: Date, to end: Date) -> [HeartRateZoneEngine.Sample] {
        let shape: [(share: Double, bpm: Double)] = [
            (0, 92), (0.08, 128), (0.2, 146), (0.45, 158), (0.6, 166),
            (0.75, 174), (0.85, 181), (0.92, 150), (1, 122),
        ]
        let scale = activity == .running ? 1.0 : 0.68
        let span = end.timeIntervalSince(start)
        return stride(from: 0.0, through: span, by: 5).enumerated().map { step, seconds in
            let share = seconds / span
            let upper = shape.firstIndex { $0.share >= share } ?? shape.count - 1
            let lower = max(0, upper - 1)
            let width = shape[upper].share - shape[lower].share
            let t = width > 0 ? (share - shape[lower].share) / width : 0
            let bpm = shape[lower].bpm + (shape[upper].bpm - shape[lower].bpm) * t
            return HeartRateZoneEngine.Sample(
                date: start.addingTimeInterval(seconds),
                bpm: (bpm + 3 * sin(Double(step) / 7)) * scale
            )
        }
    }
}
#endif
