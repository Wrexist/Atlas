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

        let base = await baseline(now: now)
        let usesRMSSD = base?.usesRMSSD == true
        let heartRate = await kit.stressBuckets(.heartRate, unit: Self.bpm, options: .discreteAverage, from: wake, to: now)
        let steps = await kit.stressBuckets(.stepCount, unit: .count(), options: .cumulativeSum, from: wake, to: now)
        let energy = await kit.stressBuckets(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: wake, to: now)
        let sdnn = await kit.hrvReadings(days: 1)
        let samples = await kit.heartRateReadings(from: wake.addingTimeInterval(-StressEngine.slotSeconds), to: now)
        let mindful = await kit.mindfulSessions(from: wake, to: now)
        let workouts = await kit.trainingLoadWorkouts(since: wake.addingTimeInterval(-StressEngine.hardAfterglow))
        let heat = await kit.heatCandidates(from: wake.addingTimeInterval(-StressEngine.heatTail), to: now)
        let drinks = await kit.alcoholReadings(from: wake.addingTimeInterval(-StressEngine.alcoholLookback), to: now)

        var inputs = StressEngine.Inputs(wake: wake, now: now)
        inputs.baseline = base
        inputs.heartRate = heartRate
        inputs.steps = steps
        inputs.activeEnergy = energy
        // Beat-to-beat series cost one query each: read them only when the
        // normal is RMSSD.
        let sdnnToday = sdnn
        if usesRMSSD {
            inputs.hrv = await kit.rmssdReadings(from: wake, to: now)
        } else {
            inputs.hrv = sdnnToday.filter { $0.date >= wake }
        }
        let readings = samples
        inputs.readingCounts = Dictionary(readings.map { (StressEngine.key($0.date), 1) }, uniquingKeysWith: +)
        let mindfulToday = mindful
        inputs.mindful = mindfulToday
        inputs.workouts = workouts.map(Self.workout) + extraWorkouts
        inputs.sleep = Self.asleep(segments).filter { $0.start >= wake }
        if let explained = self.explained, Calendar.current.isDate(explained.day, inSameDayAs: now) {
            inputs.explained = explained.value
        }
        // Heat, and drinks logged in Health by other apps; overlap with
        // Atlas's own drinks only repeats the same left-out slots.
        let heatToday = heat
        let drinksToday = Self.doses(drinks)
        inputs.explained += StressEngine.healthExplanations(heat: heatToday, drinks: drinksToday, from: wake, to: now)
        var day = StressEngine.day(inputs)
        // Atlas's own sessions, plus Breathe or other mindfulness apps that
        // logged to Health, without counting one session twice.
        let own = BreathingLog.sessions().filter { $0.start >= wake }
        let others = mindfulToday.filter { session in !own.contains { $0.intersects(session) } }
        day.breathing = BreathingEffectEngine.sessions((own + others).sorted { $0.start < $1.start }, readings: readings)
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

    /// Reads what `lighterDayStress` needs without scoring today, so a
    /// lighter day from stress is known before Today has run: opening
    /// Train or the session builder first sees it too.
    func refreshLighterDayInputs(now: Date = .now) async {
        await refreshHistory(now: now)
    }

    /// One read at a time: Today's refresh and readiness's both ask, and
    /// the second waits for the first instead of repeating its queries.
    private var historyRead: Task<Void, Never>?

    /// Recent stressed moods on every refresh; yesterday's High minutes once a day.
    private func refreshHistory(now: Date) async {
        if let running = historyRead {
            await running.value
            return
        }
        let read = Task { await readHistory(now: now) }
        historyRead = read
        await read.value
        historyRead = nil
    }

    private func readHistory(now: Date) async {
        let calendar = Calendar.current
        let kit = HealthKitService.shared
        let today = calendar.startOfDay(for: now)
        let moods = await kit.statesOfMind(days: LighterDayEngine.stressWindowDays)
        stressedMoodDays = Set(moods.filter(\.feelsStressed).map { calendar.startOfDay(for: $0.date) })
        guard yesterday?.day != today, let start = calendar.date(byAdding: .day, value: -1, to: today) else { return }
        let base = await baseline(now: now)
        let heartRate = await kit.stressBuckets(.heartRate, unit: Self.bpm, options: .discreteAverage, from: start, to: today)
        let steps = await kit.stressBuckets(.stepCount, unit: .count(), options: .cumulativeSum, from: start, to: today)
        let energy = await kit.stressBuckets(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: start, to: today)
        let hrv = await kit.hrvReadings(days: 2)
        let segments = await kit.sleepSegments(nights: 2)
        let workouts = await kit.trainingLoadWorkouts(since: start.addingTimeInterval(-StressEngine.hardAfterglow))
        let heat = await kit.heatCandidates(from: start.addingTimeInterval(-StressEngine.heatTail), to: today)
        let drinks = await kit.alcoholReadings(from: start.addingTimeInterval(-StressEngine.alcoholLookback), to: today)

        var inputs = StressEngine.Inputs(wake: start, now: today)
        // Yesterday is read as SDNN, so an RMSSD normal drops its HRV part.
        inputs.baseline = base.map { $0.usesRMSSD ? $0.withoutHRV : $0 }
        inputs.heartRate = heartRate
        inputs.steps = steps
        inputs.activeEnergy = energy
        inputs.hrv = hrv.filter { $0.date >= start && $0.date < today }
        inputs.workouts = workouts.map(Self.workout)
        inputs.sleep = Self.asleep(segments)
        let heatYesterday = heat
        let drinksYesterday = Self.doses(drinks)
        inputs.explained = StressEngine.healthExplanations(heat: heatYesterday, drinks: drinksYesterday, from: start, to: today)
        let day = StressEngine.day(inputs)
        // Without a baseline yet, try again on the next refresh.
        guard inputs.baseline != nil else { return }
        yesterday = (today, day.hasData ? day.minutes[.high] ?? 0 : nil)
    }

    /// The last `StressTrendEngine.windowDays` full days, each scored
    /// against the normal as it stood that day (today's when a day has
    /// too little history before it), with the days that followed a long night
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
        guard let start = calendar.date(byAdding: .day, value: -StressTrendEngine.windowDays, to: end),
              let readFrom = calendar.date(byAdding: .day, value: -StressEngine.heartRateBaselineDays, to: start)
        else { return ([], .init()) }
        let base = await baseline(now: now)
        let heartRate = await kit.stressBuckets(.heartRate, unit: Self.bpm, options: .discreteAverage, from: readFrom, to: end)
        let steps = await kit.stressBuckets(.stepCount, unit: .count(), options: .cumulativeSum, from: readFrom, to: end)
        let energy = await kit.stressBuckets(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: readFrom, to: end)
        let hrv = await kit.hrvReadings(days: StressTrendEngine.windowDays + StressEngine.hrvBaselineDays + 1)
        let segments = await kit.sleepSegments(nights: StressTrendEngine.windowDays + StressEngine.hrvBaselineDays + 1)
        let loads = await kit.trainingLoadWorkouts(since: readFrom.addingTimeInterval(-StressEngine.hardAfterglow))
        let heat = await kit.heatCandidates(from: start.addingTimeInterval(-StressEngine.heatTail), to: end)
        let drinks = await kit.alcoholReadings(from: start.addingTimeInterval(-StressEngine.alcoholLookback), to: end)

        guard let baseline = base else { return ([], .init()) }
        let all = StressHistoryInputs(
            heartRate: heartRate,
            steps: steps,
            activeEnergy: energy,
            hrv: hrv,
            workouts: loads.map(Self.workout),
            sleep: Self.asleep(segments),
            heat: heat,
            drinks: Self.doses(drinks)
        )
        let nights = SleepScoreEngine.nights(from: segments, calendar: calendar)
        // A month of slots is real work; keep it off the main actor.
        let days = await Task.detached(priority: .utility) {
            all.days(from: start, to: end, baseline: baseline, calendar: calendar)
        }.value
        var marks = StressTrendEngine.Marks()
        marks.trainingDays = Set(all.workouts.filter { $0.start >= start }.map { calendar.startOfDay(for: $0.start) })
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
        let heartRate = await kit.stressBuckets(.heartRate, unit: Self.bpm, options: .discreteAverage, from: start, to: end)
        let steps = await kit.stressBuckets(.stepCount, unit: .count(), options: .cumulativeSum, from: start, to: end)
        let energy = await kit.stressBuckets(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, from: start, to: end)
        let hrvStart = calendar.date(byAdding: .day, value: -StressEngine.hrvBaselineDays, to: end) ?? start
        let sdnn = await kit.hrvReadings(days: StressEngine.hrvBaselineDays + 1)
        let rmssd = await kit.rmssdReadings(from: hrvStart, to: end)
        let mindful = await kit.mindfulSessions(from: hrvStart, to: end)
        let segments = await kit.sleepSegments(nights: StressEngine.hrvBaselineDays + 1)
        let workouts = await kit.trainingLoadWorkouts(since: start.addingTimeInterval(-StressEngine.hardAfterglow))

        // RMSSD once the watch has left enough beat-to-beat series;
        // Health's SDNN until then.
        let beatToBeat = rmssd
        let usesRMSSD = beatToBeat.count >= StressEngine.minRMSSDReadings
        let sdnnHistory = sdnn
        var baseline = StressEngine.baseline(
            heartRate: heartRate,
            steps: steps,
            activeEnergy: energy,
            hrv: usesRMSSD ? beatToBeat : sdnnHistory.filter { $0.date < end },
            workouts: workouts.map(Self.workout),
            sleep: Self.asleep(segments),
            mindful: mindful,
            calendar: calendar
        )
        let hasHRV = baseline?.lnHRV != nil
        baseline?.usesRMSSD = usesRMSSD && hasHRV
        return baseline
    }

    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    private static func workout(_ load: TrainingLoadEngine.Workout) -> StressEngine.Workout {
        StressEngine.Workout(start: load.start, end: load.start.addingTimeInterval(load.minutes * 60), effort: load.effort)
    }

    private static func doses(_ drinks: [NightlyVitalsEngine.Reading]) -> [AlcoholEngine.Dose] {
        drinks.map { AlcoholEngine.Dose(date: $0.date, grams: $0.value * AlcoholEngine.standardDrinkGrams) }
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
    let heat: [StressEngine.HeatCandidate]
    let drinks: [AlcoholEngine.Dose]

    /// With no sleep recorded, the day is taken to start at 06:00 so a
    /// night in bed isn't scored as rest.
    static let assumedWakeHour = 6

    func days(from start: Date, to end: Date, baseline: StressEngine.Baseline, calendar: Calendar) -> [StressTrendEngine.DaySummary] {
        var days: [StressTrendEngine.DaySummary] = []
        var day = start
        while day < end, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            // History scores HRV as SDNN; a fallback normal in RMSSD drops its HRV part.
            let fallback = baseline.usesRMSSD ? baseline.withoutHRV : baseline
            let normal = baselineBefore(day, calendar: calendar).flatMap { $0.isReady ? $0 : nil } ?? fallback
            if let summary = StressTrendEngine.daySummary(StressEngine.day(inputs(day, next, normal, calendar)), date: day) {
                days.append(summary)
            }
            day = next
        }
        return days
    }

    /// The normal as it stood on `day`: the same windows `StressService`
    /// uses for today, ending the day before. Keeps a slow drift in heart
    /// rate from tilting old days against new ones.
    func baselineBefore(_ day: Date, calendar: Calendar) -> StressEngine.Baseline? {
        guard let from = calendar.date(byAdding: .day, value: -StressEngine.heartRateBaselineDays, to: day),
              let hrvFrom = calendar.date(byAdding: .day, value: -StressEngine.hrvBaselineDays, to: day)
        else { return nil }
        let inWindow: (StressEngine.Bucket) -> Bool = { $0.start >= from && $0.start < day }
        return StressEngine.baseline(
            heartRate: heartRate.filter(inWindow),
            steps: steps.filter(inWindow),
            activeEnergy: activeEnergy.filter(inWindow),
            hrv: hrv.filter { $0.date >= hrvFrom && $0.date < day },
            workouts: workouts.filter { $0.end > from.addingTimeInterval(-StressEngine.hardAfterglow) && $0.start < day },
            sleep: sleep.filter { $0.end > hrvFrom && $0.start < day },
            calendar: calendar
        )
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
        inputs.explained = StressEngine.healthExplanations(heat: heat, drinks: drinks, from: day, to: next)
        return inputs
    }
}
