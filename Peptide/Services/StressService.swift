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
    /// Yesterday's minutes in High, read once a day.
    private var yesterday: (day: Date, highMinutes: Int?)?
    /// Days with a stressed or anxious State of Mind in Health lately.
    private var stressedMoodDays: Set<Date> = []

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
        await refreshHistory(now: now)
        return day
    }

    /// Felt and measured stress for `LighterDayEngine`, from what the last
    /// refresh read. Felt days count a check-in mood of 2 or less or a
    /// stressed State of Mind.
    func lighterDayStress(checkIns: [OutcomeEntry], now: Date, calendar: Calendar) -> LighterDayEngine.Stress {
        let today = calendar.startOfDay(for: now)
        guard let windowStart = calendar.date(byAdding: .day, value: -(LighterDayEngine.stressWindowDays - 1), to: today) else { return .none }
        let lowMoodDays = checkIns
            .filter { $0.date >= windowStart && $0.mood <= 2 }
            .map { calendar.startOfDay(for: $0.date) }
        let felt = Set(lowMoodDays).union(stressedMoodDays.filter { $0 >= windowStart })
        return LighterDayEngine.Stress(
            feltDays: felt.count,
            feltVeryStressedToday: checkIns.contains { calendar.isDate($0.date, inSameDayAs: now) && $0.mood <= 1 },
            highMinutesYesterday: yesterday?.day == today ? yesterday?.highMinutes : nil
        )
    }

    /// Recent stressed moods on every refresh; yesterday's High minutes once a day.
    private func refreshHistory(now: Date) async {
        let calendar = Calendar.current
        let kit = HealthKitService.shared
        let today = calendar.startOfDay(for: now)
        let moods = await kit.statesOfMind(days: LighterDayEngine.stressWindowDays)
        stressedMoodDays = Set(moods.filter(\.feelsStressed).map { calendar.startOfDay(for: $0.date) })
        guard yesterday?.day != today, let start = calendar.date(byAdding: .day, value: -1, to: today) else { return }
        async let baseline = baseline(now: now)
        async let heartRate = kit.stressBuckets(.heartRate, unit: Self.bpm, options: .discreteAverage, from: start, to: today)
        async let steps = kit.stressBuckets(.stepCount, unit: .count(), options: .cumulativeSum, from: start, to: today)
        async let energy = kit.stressBuckets(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: start, to: today)
        async let hrv = kit.hrvReadings(days: 2)
        async let segments = kit.sleepSegments(nights: 2)
        async let workouts = kit.trainingLoadWorkouts(since: start.addingTimeInterval(-StressEngine.hardAfterglow))

        var inputs = StressEngine.Inputs(wake: start, now: today)
        inputs.baseline = await baseline
        inputs.heartRate = await heartRate
        inputs.steps = await steps
        inputs.activeEnergy = await energy
        inputs.hrv = await hrv.filter { $0.date >= start && $0.date < today }
        inputs.workouts = await workouts.map(Self.workout)
        inputs.sleep = Self.asleep(await segments)
        let day = StressEngine.day(inputs)
        yesterday = (today, day.hasData ? day.minutes[.high] ?? 0 : nil)
    }

    /// The last `StressTrendEngine.windowDays` full days, each scored
    /// against today's baseline, with the days that followed a long night
    /// and the days with a workout in Health. Work days come from the
    /// caller's schedule.
    func history(now: Date = .now) async -> (days: [StressTrendEngine.DaySummary], marks: StressTrendEngine.Marks) {
        let kit = HealthKitService.shared
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -StressTrendEngine.windowDays, to: end) else { return ([], .init()) }
        async let baseline = baseline(now: now)
        async let heartRate = kit.stressBuckets(.heartRate, unit: Self.bpm, options: .discreteAverage, from: start, to: end)
        async let steps = kit.stressBuckets(.stepCount, unit: .count(), options: .cumulativeSum, from: start, to: end)
        async let energy = kit.stressBuckets(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: start, to: end)
        async let hrv = kit.hrvReadings(days: StressTrendEngine.windowDays + 1)
        async let segments = kit.sleepSegments(nights: StressTrendEngine.windowDays + 1)
        async let loads = kit.trainingLoadWorkouts(since: start.addingTimeInterval(-StressEngine.hardAfterglow))

        guard let base = await baseline else { return ([], .init()) }
        let workouts = await loads.map(Self.workout)
        let allSegments = await segments
        var shared = StressEngine.Inputs(wake: start, now: end)
        shared.baseline = base
        shared.heartRate = await heartRate
        shared.steps = await steps
        shared.activeEnergy = await energy
        shared.hrv = await hrv
        shared.workouts = workouts
        shared.sleep = Self.asleep(allSegments)

        let template = shared
        // A month of slots is real work; keep it off the main actor.
        let days = await Task.detached(priority: .utility) {
            var days: [StressTrendEngine.DaySummary] = []
            var day = start
            while day < end, let next = calendar.date(byAdding: .day, value: 1, to: day) {
                var inputs = template
                inputs.wake = day
                inputs.now = next
                if let summary = StressTrendEngine.daySummary(StressEngine.day(inputs), date: day) {
                    days.append(summary)
                }
                day = next
            }
            return days
        }.value
        var marks = StressTrendEngine.Marks()
        marks.trainingDays = Set(workouts.map { calendar.startOfDay(for: $0.start) })
        marks.wellSlept = Set(
            SleepScoreEngine.nights(from: allSegments, calendar: calendar)
                .filter { $0.asleep >= StressTrendEngine.wellSleptHours * 3600 }
                .map { calendar.startOfDay(for: $0.end) }
        )
        return (days, marks)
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
