import Foundation
import HealthKit

/// Reads what `StressEngine` needs from Apple Health. The baseline (two
/// weeks of 5-minute heart rate, steps and active energy, four weeks of
/// HRV) is built from history once per day, so stress shows from the
/// first day instead of after a week of calibrating; each refresh only
/// reads today since waking.
@MainActor
final class StressService {
    static let shared = StressService()

    private var baselineCache: (day: Date, task: Task<StressEngine.Baseline?, Never>)?
    /// The newest day read, for synchronous readers like the Now card.
    private(set) var latest: StressEngine.Day?

    private init() {}

    /// Today's stress from waking to `now`. `extraWorkouts` adds sessions
    /// Health doesn't hold yet, such as one running in Atlas right now.
    func today(now: Date = .now, extraWorkouts: [StressEngine.Workout] = []) async -> StressEngine.Day {
        let kit = HealthKitService.shared
        let segments = await kit.recentSleepSegments()
        let night = SleepScoreEngine.lastNight(from: segments, now: now)
        let wake = night?.end ?? BodyEnergyEngine.assumedWake(now: now, calendar: .current)

        async let baseline = baseline(now: now)
        async let heartRate = kit.stressBuckets(.heartRate, unit: Self.bpm, options: .discreteAverage, from: wake, to: now)
        async let steps = kit.stressBuckets(.stepCount, unit: .count(), options: .cumulativeSum, from: wake, to: now)
        async let energy = kit.stressBuckets(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: wake, to: now)
        async let hrv = kit.hrvReadings(days: 1)
        async let workouts = kit.trainingLoadWorkouts(since: wake.addingTimeInterval(-StressEngine.hardAfterglow))

        var inputs = StressEngine.Inputs(wake: wake, now: now)
        inputs.baseline = await baseline
        inputs.heartRate = await heartRate
        inputs.steps = await steps
        inputs.activeEnergy = await energy
        inputs.hrv = await hrv.filter { $0.date >= wake }
        inputs.workouts = await workouts.map(Self.workout) + extraWorkouts
        inputs.sleep = Self.asleep(segments).filter { $0.start >= wake }
        let day = StressEngine.day(inputs)
        latest = day
        return day
    }

    /// Built from days before today, so today never shifts its own normal.
    func baseline(now: Date = .now) async -> StressEngine.Baseline? {
        let day = Calendar.current.startOfDay(for: now)
        if let cache = baselineCache, cache.day == day { return await cache.task.value }
        let task = Task { await self.loadBaseline(before: day) }
        baselineCache = (day, task)
        return await task.value
    }

    private func loadBaseline(before end: Date) async -> StressEngine.Baseline? {
        let kit = HealthKitService.shared
        let calendar = Calendar.current
        guard let start = calendar.date(byAdding: .day, value: -StressEngine.heartRateBaselineDays, to: end) else { return nil }
        async let heartRate = kit.stressBuckets(.heartRate, unit: Self.bpm, options: .discreteAverage, from: start, to: end)
        async let steps = kit.stressBuckets(.stepCount, unit: .count(), options: .cumulativeSum, from: start, to: end)
        async let energy = kit.stressBuckets(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: start, to: end)
        async let hrv = kit.hrvReadings(days: StressEngine.hrvBaselineDays + 1)
        async let segments = kit.sleepSegments(nights: StressEngine.hrvBaselineDays + 1)
        async let workouts = kit.trainingLoadWorkouts(since: start.addingTimeInterval(-StressEngine.hardAfterglow))

        return await StressEngine.baseline(
            heartRate: heartRate,
            steps: steps,
            activeEnergy: energy,
            hrv: hrv.filter { $0.date < end },
            workouts: workouts.map(Self.workout),
            sleep: Self.asleep(segments),
            calendar: calendar
        )
    }

    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    private static func workout(_ load: TrainingLoadEngine.Workout) -> StressEngine.Workout {
        StressEngine.Workout(start: load.start, end: load.start.addingTimeInterval(load.minutes * 60), effort: load.effort)
    }

    private static func asleep(_ segments: [SleepScoreEngine.Segment]) -> [DateInterval] {
        segments
            .filter { $0.stage != .awake && $0.end > $0.start }
            .map { DateInterval(start: $0.start, end: $0.end) }
    }
}
