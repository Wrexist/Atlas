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
    private var newest: (day: Date, value: StressEngine.Day)?
    private var historyCache: (day: Date, task: Task<(days: [StressTrendEngine.DaySummary], marks: StressTrendEngine.Marks), Never>)?

    /// The newest day read, for synchronous readers like the Now card;
    /// nil once it's from an earlier day.
    var latest: StressEngine.Day? {
        guard let newest, Calendar.current.isDateInToday(newest.day) else { return nil }
        return newest.value
    }
    /// Yesterday's minutes in High, read once a day.
    private var yesterday: (day: Date, highMinutes: Int?)?
    /// Days with a stressed or anxious State of Mind in Health lately.
    private var stressedMoodDays: Set<Date> = []
    /// Big meals and alcohol from the last caller that knew them (Today),
    /// kept so readers without the food log (Watch, Now card) score the
    /// same slots the same way.
    private var explained: (day: Date, value: [StressEngine.Explanation])?

    private init() {}

    /// Today's stress from waking to `now`. `extraWorkouts` adds sessions
    /// Health doesn't hold yet, such as one running in Atlas right now.
    /// `explained` (big meals, alcohol) is remembered for later callers
    /// that pass nil.
    func today(
        now: Date = .now,
        extraWorkouts: [StressEngine.Workout] = [],
        explained: [StressEngine.Explanation]? = nil
    ) async -> StressEngine.Day {
        if let explained {
            self.explained = (now, explained)
        }
        let kit = HealthKitService.shared
        let segments = await kit.recentSleepSegments()
        let night = SleepScoreEngine.lastNight(from: segments, now: now)
        let wake = night?.end ?? BodyEnergyEngine.assumedWake(now: now, calendar: .current)

        async let base = baseline(now: now)
        async let heartRate = kit.stressBuckets(.heartRate, unit: Self.bpm, options: .discreteAverage, from: wake, to: now)
        async let steps = kit.stressBuckets(.stepCount, unit: .count(), options: .cumulativeSum, from: wake, to: now)
        async let energy = kit.stressBuckets(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: wake, to: now)
        async let hrv = kit.hrvReadings(days: 1)
        async let workouts = kit.trainingLoadWorkouts(since: wake.addingTimeInterval(-StressEngine.hardAfterglow))

        var inputs = StressEngine.Inputs(wake: wake, now: now)
        inputs.baseline = await base
        inputs.heartRate = await heartRate
        inputs.steps = await steps
        inputs.activeEnergy = await energy
        inputs.hrv = await hrv.filter { $0.date >= wake }
        inputs.workouts = await workouts.map(Self.workout) + extraWorkouts
        inputs.sleep = Self.asleep(segments).filter { $0.start >= wake }
        if let explained = self.explained, Calendar.current.isDate(explained.day, inSameDayAs: now) {
            inputs.explained = explained.value
        }
        let day = StressEngine.day(inputs)
        newest = (now, day)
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
        async let base = baseline(now: now)
        async let heartRate = kit.stressBuckets(.heartRate, unit: Self.bpm, options: .discreteAverage, from: start, to: today)
        async let steps = kit.stressBuckets(.stepCount, unit: .count(), options: .cumulativeSum, from: start, to: today)
        async let energy = kit.stressBuckets(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: start, to: today)
        async let hrv = kit.hrvReadings(days: 2)
        async let segments = kit.sleepSegments(nights: 2)
        async let workouts = kit.trainingLoadWorkouts(since: start.addingTimeInterval(-StressEngine.hardAfterglow))

        var inputs = StressEngine.Inputs(wake: start, now: today)
        inputs.baseline = await base
        inputs.heartRate = await heartRate
        inputs.steps = await steps
        inputs.activeEnergy = await energy
        inputs.hrv = await hrv.filter { $0.date >= start && $0.date < today }
        inputs.workouts = await workouts.map(Self.workout)
        inputs.sleep = Self.asleep(await segments)
        let day = StressEngine.day(inputs)
        // Without a baseline yet, try again on the next refresh.
        guard inputs.baseline != nil else { return }
        yesterday = (today, day.hasData ? day.minutes[.high] ?? 0 : nil)
    }

    /// The last `StressTrendEngine.windowDays` full days, each scored
    /// against today's baseline, with the days that followed a long night
    /// and the days with a workout in Health. Work days come from the
    /// caller's schedule. Read once a day; Biology and the weekly recap
    /// share it.
    func history(now: Date = .now) async -> (days: [StressTrendEngine.DaySummary], marks: StressTrendEngine.Marks) {
        let day = Calendar.current.startOfDay(for: now)
        if let cache = historyCache, cache.day == day { return await cache.task.value }
        let task = Task { await self.loadHistory(now: now) }
        historyCache = (day, task)
        let result = await task.value
        if result.days.isEmpty, historyCache?.day == day { historyCache = nil }
        return result
    }

    private func loadHistory(now: Date) async -> (days: [StressTrendEngine.DaySummary], marks: StressTrendEngine.Marks) {
        let kit = HealthKitService.shared
        let calendar = Calendar.current
        let end = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -StressTrendEngine.windowDays, to: end) else { return ([], .init()) }
        async let base = baseline(now: now)
        async let heartRate = kit.stressBuckets(.heartRate, unit: Self.bpm, options: .discreteAverage, from: start, to: end)
        async let steps = kit.stressBuckets(.stepCount, unit: .count(), options: .cumulativeSum, from: start, to: end)
        async let energy = kit.stressBuckets(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: start, to: end)
        async let hrv = kit.hrvReadings(days: StressTrendEngine.windowDays + 1)
        async let segments = kit.sleepSegments(nights: StressTrendEngine.windowDays + 1)
        async let loads = kit.trainingLoadWorkouts(since: start.addingTimeInterval(-StressEngine.hardAfterglow))

        guard let baseline = await base else { return ([], .init()) }
        let all = StressHistoryInputs(
            heartRate: await heartRate,
            steps: await steps,
            activeEnergy: await energy,
            hrv: await hrv,
            workouts: await loads.map(Self.workout),
            sleep: Self.asleep(await segments)
        )
        let nights = SleepScoreEngine.nights(from: await segments, calendar: calendar)
        // A month of slots is real work; keep it off the main actor.
        let days = await Task.detached(priority: .utility) {
            all.days(from: start, to: end, baseline: baseline, calendar: calendar)
        }.value
        var marks = StressTrendEngine.Marks()
        marks.trainingDays = Set(all.workouts.map { calendar.startOfDay(for: $0.start) })
        marks.wellSlept = Set(
            nights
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
        let baseline = await task.value
        // Health not authorised or synced yet: don't hold the empty answer all day.
        if baseline == nil, baselineCache?.day == day { baselineCache = nil }
        return baseline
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

/// A month of Health data, cut into one day at a time so each
/// `StressEngine.day` run sees only its own slots.
private struct StressHistoryInputs: Sendable {
    let heartRate: [StressEngine.Bucket]
    let steps: [StressEngine.Bucket]
    let activeEnergy: [StressEngine.Bucket]
    let hrv: [NightlyVitalsEngine.Reading]
    let workouts: [StressEngine.Workout]
    let sleep: [DateInterval]

    /// With no sleep recorded, the day is taken to start at 06:00 so a
    /// night in bed isn't scored as rest.
    static let assumedWakeHour = 6

    func days(from start: Date, to end: Date, baseline: StressEngine.Baseline, calendar: Calendar) -> [StressTrendEngine.DaySummary] {
        var days: [StressTrendEngine.DaySummary] = []
        var day = start
        while day < end, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            if let summary = StressTrendEngine.daySummary(StressEngine.day(inputs(day, next, baseline, calendar)), date: day) {
                days.append(summary)
            }
            day = next
        }
        return days
    }

    private func inputs(_ day: Date, _ next: Date, _ baseline: StressEngine.Baseline, _ calendar: Calendar) -> StressEngine.Inputs {
        let sleepToday = sleep.filter { $0.end > day && $0.start < next }
        // The night's last stretch: starts before 10:00, so a lunch nap doesn't count.
        let morning = day.addingTimeInterval(10 * 3600)
        let wake = sleepToday.filter { $0.start < morning }.map(\.end).max()
            ?? calendar.date(bySettingHour: Self.assumedWakeHour, minute: 0, second: 0, of: day) ?? day
        let from = wake.addingTimeInterval(-StressEngine.slotSeconds)
        var inputs = StressEngine.Inputs(wake: wake, now: next)
        inputs.calendar = calendar
        inputs.baseline = baseline
        inputs.heartRate = heartRate.filter { $0.start >= from && $0.start < next }
        inputs.steps = steps.filter { $0.start >= from && $0.start < next }
        inputs.activeEnergy = activeEnergy.filter { $0.start >= from && $0.start < next }
        inputs.hrv = hrv.filter { $0.date >= wake && $0.date < next }
        inputs.workouts = workouts.filter { $0.end > wake.addingTimeInterval(-StressEngine.hardAfterglow) && $0.start < next }
        inputs.sleep = sleepToday
        return inputs
    }
}
