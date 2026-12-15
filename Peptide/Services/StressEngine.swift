import Foundation

/// The body's stress level through the day: how far heart rate sits above
/// the user's own normal while they are still, nudged by HRV when the
/// watch took a reading nearby. It measures physiological arousal, not
/// feelings — a watch can't tell a deadline from a flight of stairs, so
/// anything that looks like movement is left out instead of guessed at.
///
/// - Only still 5-minute slots count: under 40 steps across the slot and
///   the one before, under 4 kcal of active energy, outside workouts and
///   sleep, and not in the 30 minutes after an easy workout or 90 after a
///   hard one (heart rate and HRV take that long to settle).
/// - Heart rate is scored against the median of the user's still slots
///   over two weeks, scaled by their spread (never under 5 bpm, about what
///   standing up adds). HRV is scored in log space against four weeks of
///   daytime readings and weighs less: one ~1-minute SDNN is noisy.
/// - Slots are never interpolated; a gap stays a gap. High needs two
///   slots in a row, so one odd reading can't flag ten minutes.
///
/// Pure value-in / value-out so it tests without HealthKit.
enum StressEngine {

    // MARK: Tuning

    static let slotSeconds: TimeInterval = 5 * 60
    /// Steps across a slot and the one before that still count as sitting.
    static let stillSteps: Double = 40
    /// Active energy in one slot that still counts as sitting.
    static let stillActiveKcal: Double = 4
    /// Above the still median by this much is movement the steps missed
    /// (cycling, lifting, carrying), not stress.
    static let activityCeilingBPM: Double = 30
    static let minimumHeartRateScale: Double = 5
    static let minimumHRVScale: Double = 0.15
    static let maximumHRVZ: Double = 2
    static let heartRateWeight: Double = 0.7
    static let hrvWeight: Double = 0.3
    /// An HRV reading speaks for the slots this close to it.
    static let hrvReach: TimeInterval = 30 * 60
    static let easyAfterglow: TimeInterval = 30 * 60
    static let hardAfterglow: TimeInterval = 90 * 60
    /// Weight of the newest slot in the smoothed score (≈ a 3-slot EMA).
    static let smoothing: Double = 0.5
    /// Baseline windows and the minimum before a level is shown.
    static let heartRateBaselineDays = 14
    static let hrvBaselineDays = 28
    static let minBaselineDays = 5
    static let minBaselineSlots = 150
    static let minHRVReadings = 5
    /// Beat-to-beat series a month needs before RMSSD replaces SDNN.
    static let minRMSSDReadings = 20
    /// Still slots a 3-hour block needs before it gets its own normal
    /// (five hours across the 14 days).
    static let minBlockSlots = 60
    static let blockHours = 3
    /// The current level is shown only if the newest scored slot is this fresh.
    static let currentReach: TimeInterval = 30 * 60
    /// High this long while still earns the Now card's breathing row.
    static let sustainedHighMinutes = 30
    /// A meal this large raises heart rate for a while as it digests
    /// (postprandial rise, about 5–10 bpm), so those slots aren't stress.
    static let largeMealKcal = 500
    static let mealWindow: TimeInterval = 90 * 60
    /// Alcohol raises heart rate and lowers HRV while it clears, and after
    /// two or more drinks for most of the next morning too.
    static let alcoholTailGrams: Double = 24
    static let alcoholTail: TimeInterval = 8 * 3600
    /// How far before a day its drinks are looked for: an evening's
    /// drinks still count the next morning.
    static let alcoholLookback: TimeInterval = 18 * 3600
    /// Heat raises heart rate while the body sheds it: a sauna by roughly
    /// 30–50 bpm, a workout in hot weather well past its end.
    static let heatTail: TimeInterval = 60 * 60
    static let hotWorkoutCelsius: Double = 27
    static let saunaWords = ["sauna", "bastu", "banya", "hammam", "steam room", "ångbastu"]

    // MARK: Types

    /// One 5-minute bucket from Health: average bpm, summed steps or kcal.
    struct Bucket: Equatable, Sendable {
        let start: Date
        let value: Double
    }

    struct Workout: Equatable, Sendable {
        let start: Date
        let end: Date
        /// Health's 1–10 effort, the user's rating first.
        let effort: Double?

        /// Long or rated 7+: heart rate and HRV need longer to settle.
        var isHard: Bool {
            (effort ?? 0) >= 7 || end.timeIntervalSince(start) > 60 * 60
        }

        var settled: Date {
            end.addingTimeInterval(isHard ? StressEngine.hardAfterglow : StressEngine.easyAfterglow)
        }
    }

    struct Baseline: Equatable, Sendable {
        /// Median bpm of still, awake slots.
        let stillHeartRate: Double
        /// 1.4826 × MAD, floored at `minimumHeartRateScale`.
        let heartRateScale: Double
        /// Median of ln(daytime HRV ms); nil with too few readings.
        let lnHRV: Double?
        let lnHRVScale: Double?
        /// Distinct days and slots the heart-rate median came from.
        let days: Int
        let slots: Int
        /// Still median per 3-hour block of the day (0 = 00–03), for
        /// blocks with `minBlockSlots`. Heart rate runs higher in the
        /// afternoon than the morning, so each slot is set against its
        /// own time of day where there's enough history.
        var byBlock: [Int: Double] = [:]
        /// The HRV normal is RMSSD from beat-to-beat series rather than
        /// Health's SDNN; today's readings must be the same kind.
        var usesRMSSD = false

        /// The same normal with no HRV part, for days whose readings are
        /// a different kind.
        var withoutHRV: Baseline {
            Baseline(stillHeartRate: stillHeartRate, heartRateScale: heartRateScale, lnHRV: nil, lnHRVScale: nil,
                     days: days, slots: slots, byBlock: byBlock)
        }

        /// The still normal for a slot starting at `date`.
        func stillHeartRate(at date: Date, calendar: Calendar) -> Double {
            byBlock[StressEngine.block(date, calendar: calendar)] ?? stillHeartRate
        }

        var isReady: Bool {
            days >= StressEngine.minBaselineDays && slots >= StressEngine.minBaselineSlots
        }

        var hrvMedian: Double? { lnHRV.map(exp) }
    }

    enum Zone: String, CaseIterable, Sendable {
        case rest, calm, raised, high

        /// Lowest level in the zone. Level = 35 + 20·score, so the edges
        /// sit at scores −0.5, 0.75 and 2.
        var floor: Int {
            switch self {
            case .rest: 0
            case .calm: 26
            case .raised: 51
            case .high: 76
            }
        }

        static func of(level: Int) -> Zone {
            if level >= Zone.high.floor { return .high }
            if level >= Zone.raised.floor { return .raised }
            if level >= Zone.calm.floor { return .calm }
            return .rest
        }
    }

    enum State: Equatable, Sendable {
        case scored(level: Int, zone: Zone)
        /// Moving, in a workout, or heart rate too high to be anything but activity.
        case active
        /// Settling after a workout; high readings here are expected.
        case recovering
        case asleep
        /// No heart rate from the watch.
        case missing
        /// Still, but heart rate has another known cause (a big meal,
        /// alcohol), so the slot isn't scored as stress.
        case explained(Cause)
    }

    /// Something other than stress that lifts a still heart rate.
    enum Cause: String, Sendable, CaseIterable {
        case meal, alcohol, heat
    }

    /// A workout as Health stored it, for spotting heat: who logged it, any
    /// brand or title it carries, and the weather it was done in.
    struct HeatCandidate: Equatable, Sendable {
        let interval: DateInterval
        let names: [String]
        let celsius: Double?
    }

    /// One beat in a heartbeat series: seconds since the series began, and
    /// whether the watch lost track just before it.
    struct Beat: Equatable, Sendable {
        let time: Double
        let afterGap: Bool
    }

    /// A stretch when heart rate has another known cause.
    struct Explanation: Equatable, Sendable {
        let interval: DateInterval
        let cause: Cause
    }

    struct Slot: Equatable, Sendable {
        let start: Date
        let state: State

        var level: Int? {
            if case .scored(let level, _) = state { return level }
            return nil
        }

        var zone: Zone? {
            if case .scored(_, let zone) = state { return zone }
            return nil
        }
    }

    struct Inputs: Sendable {
        var wake: Date
        var now: Date
        var heartRate: [Bucket] = []
        var steps: [Bucket] = []
        var activeEnergy: [Bucket] = []
        /// Today's HRV readings; ones taken asleep are ignored.
        var hrv: [NightlyVitalsEngine.Reading] = []
        var workouts: [Workout] = []
        /// Naps after waking.
        var sleep: [DateInterval] = []
        var baseline: Baseline?
        var calendar: Calendar = .current
        /// Stretches to leave unscored (see `explanations`).
        var explained: [Explanation] = []
        /// Heart-rate samples per slot by `key`. Empty means unknown and
        /// every slot counts in full; a slot with a single reading moves
        /// the smoothed level only half as far.
        var readingCounts: [Int: Int] = [:]
        /// Mindful sessions: HRV taken during one reflects the breathing,
        /// not the day, so it's left out.
        var mindful: [DateInterval] = []
    }

    enum Status: Equatable, Sendable {
        case ready
        /// Not enough still history yet; `days` of `minBaselineDays`.
        case calibrating(days: Int)
    }

    struct Current: Equatable, Sendable {
        let at: Date
        let level: Int
        let zone: Zone
        /// Heart rate above (or below) the still median, bpm.
        let heartRateAbove: Double
    }

    struct Day: Equatable, Sendable {
        let status: Status
        let slots: [Slot]
        let current: Current?
        /// Average level over scored slots.
        let average: Int?
        /// Minutes in each zone.
        let minutes: [Zone: Int]
        /// Longest unbroken High stretch, minutes.
        let longestHigh: Int
        /// Newest HRV reading today against the daytime median, ms.
        let latestHRV: Double?
        let hrvMedian: Double?
        /// Heart-rate readings behind the scored slots; nil when unknown.
        var stillReadings: Int?
        /// HRV figures are RMSSD from beat-to-beat series, not Health's SDNN.
        var hrvIsRMSSD = false
        /// Slow-breathing sessions today with heart rate before and after
        /// (set by `StressService`).
        var breathing: [BreathingEffectEngine.Session] = []

        var scoredMinutes: Int { minutes.values.reduce(0, +) }

        /// Causes that kept still slots out of the score today.
        var explainedCauses: [Cause] {
            Cause.allCases.filter { cause in slots.contains { $0.state == .explained(cause) } }
        }
        var hasData: Bool { status == .ready && scoredMinutes > 0 }

        /// Scored today, or learning from a watch that has started to
        /// send still heart rate. A phone with no watch shows nothing.
        var isWorthShowing: Bool {
            if case .calibrating(let days) = status { return days > 0 }
            return hasData
        }

        /// Each scored slot's zone by `StressEngine.key`, for the energy model.
        var zonesBySlot: [Int: Zone] {
            Dictionary(slots.compactMap { slot in slot.zone.map { (StressEngine.key(slot.start), $0) } }, uniquingKeysWith: { $1 })
        }

        /// The newest slot's start when the current reading closes an
        /// unbroken High run of `sustainedHighMinutes` or more.
        var sustainedHighSince: Date? {
            guard let current, current.zone == .high else { return nil }
            var run = 0
            for slot in slots.reversed() where slot.state != .missing {
                guard slot.zone == .high else { break }
                run += Int(StressEngine.slotSeconds / 60)
            }
            return run >= StressEngine.sustainedHighMinutes ? current.at : nil
        }

        /// The zone the day spent most scored time in.
        var mostlyZone: Zone? {
            minutes.max { $0.value < $1.value || ($0.value == $1.value && $0.key.floor > $1.key.floor) }?.key
        }
    }

    // MARK: Day

    static func day(_ inputs: Inputs) -> Day {
        guard let baseline = inputs.baseline, baseline.isReady else {
            return Day(
                status: .calibrating(days: inputs.baseline?.days ?? 0),
                slots: [], current: nil, average: nil, minutes: [:],
                longestHigh: 0, latestHRV: nil, hrvMedian: nil
            )
        }
        let grid = Grid(inputs)
        let daytimeHRV = inputs.hrv.filter { reading in
            !inputs.sleep.contains { $0.contains(reading.date) } && !inputs.mindful.contains { $0.contains(reading.date) }
        }

        var raw: [Slot] = []
        var smoothed: Double?
        var lastScored: Date?
        for start in slotStarts(from: inputs.wake, to: inputs.now) {
            let bpm: Double
            let center = baseline.stillHeartRate(at: start, calendar: inputs.calendar)
            switch grid.filter(at: start, inputs: inputs, ceiling: center + activityCeilingBPM) {
            case .skip(let state):
                raw.append(Slot(start: start, state: state))
                continue
            case .still(let still):
                if let explanation = inputs.explained.first(where: { $0.interval.start <= start && start < $0.interval.end }) {
                    raw.append(Slot(start: start, state: .explained(explanation.cause)))
                    continue
                }
                bpm = still
            }
            let score = Self.score(bpm: bpm, hrv: nearest(daytimeHRV, to: start)?.value, baseline: baseline, center: center)
            if let previous = smoothed, let last = lastScored, start.timeIntervalSince(last) <= 3 * slotSeconds {
                let thin = !inputs.readingCounts.isEmpty && (inputs.readingCounts[key(start)] ?? 0) < 2
                smoothed = previous + (thin ? smoothing / 2 : smoothing) * (score - previous)
            } else {
                smoothed = score
            }
            lastScored = start
            let value = Self.level(score: smoothed ?? score)
            raw.append(Slot(start: start, state: .scored(level: value, zone: Zone.of(level: value))))
        }
        let slots = requireHighRuns(raw)
        return summarize(slots, inputs: inputs, baseline: baseline, grid: grid, hrv: daytimeHRV)
    }

    /// 0.7·(heart rate z) − 0.3·(HRV z), or heart rate alone without a
    /// nearby HRV reading.
    static func score(bpm: Double, hrv: Double?, baseline: Baseline, center: Double? = nil) -> Double {
        let heartRateZ = (bpm - (center ?? baseline.stillHeartRate)) / baseline.heartRateScale
        guard let hrv, hrv > 0, let lnMedian = baseline.lnHRV, let lnScale = baseline.lnHRVScale else {
            return heartRateZ
        }
        let hrvZ = min(maximumHRVZ, max(-maximumHRVZ, (log(hrv) - lnMedian) / lnScale))
        return heartRateWeight * heartRateZ - hrvWeight * hrvZ
    }

    static func level(score: Double) -> Int {
        Int(min(100, max(0, (35 + 20 * score).rounded())))
    }

    /// A believable working day for screenshots: calm morning, a tense
    /// late-morning stretch, a walk, a hard session and its afterglow.
    static func demo(now: Date = .now) -> Day {
        let wake = now.addingTimeInterval(-9 * 3600)
        func at(_ hours: Double) -> Date { wake.addingTimeInterval(hours * 3600) }
        func run(_ bpm: Double, _ from: Double, _ to: Double) -> [Bucket] {
            stride(from: from, to: to, by: slotSeconds / 3600).map { Bucket(start: at($0), value: bpm) }
        }
        var inputs = Inputs(wake: wake, now: now)
        inputs.baseline = Baseline(stillHeartRate: 62, heartRateScale: 5, lnHRV: log(48), lnHRVScale: 0.25, days: 14, slots: 1600)
        inputs.heartRate = run(58, 0, 1.2) + run(63, 1.2, 2.5) + run(78, 2.5, 3.4) + run(67, 3.4, 4)
            + run(92, 4, 4.5) + run(64, 4.5, 5) + run(120, 5, 6) + run(70, 6, 7.5) + run(61, 7.5, 9)
        inputs.steps = run(600, 4, 4.5)
        inputs.hrv = [
            NightlyVitalsEngine.Reading(date: at(3), value: 31),
            NightlyVitalsEngine.Reading(date: at(8.2), value: 55),
        ]
        inputs.workouts = [Workout(start: at(5), end: at(6), effort: 8)]
        var demo = day(inputs)
        demo.breathing = [BreathingEffectEngine.Session(
            interval: DateInterval(start: at(3.45), duration: 180), before: 77, after: 69
        )]
        demo.stillReadings = 84
        return demo
    }

    /// Felt and measured stress pointing opposite ways today.
    enum Mismatch: Equatable, Sendable {
        case feltStressedBodyCalm
        case bodyStressedFeltFine
    }

    /// High for an hour or more today against a check-in mood of 4 or 5,
    /// or a mood of 2 or less on a day that was mostly Calm or Rest with
    /// no High at all.
    static func mismatch(_ day: Day, feltMood: Int?) -> Mismatch? {
        guard let feltMood, day.hasData else { return nil }
        let high = day.minutes[.high] ?? 0
        if feltMood >= 4, high >= 60 { return .bodyStressedFeltFine }
        if feltMood <= 2, high == 0, let zone = day.mostlyZone, zone == .calm || zone == .rest { return .feltStressedBodyCalm }
        return nil
    }

    // MARK: Baseline

    /// The user's still heart rate over the last two weeks and daytime HRV
    /// over four, from the same filters the day uses.
    static func baseline(
        heartRate: [Bucket],
        steps: [Bucket],
        activeEnergy: [Bucket],
        hrv: [NightlyVitalsEngine.Reading],
        workouts: [Workout],
        sleep: [DateInterval],
        mindful: [DateInterval] = [],
        calendar: Calendar = .current
    ) -> Baseline? {
        var inputs = Inputs(wake: .distantPast, now: .distantPast)
        inputs.heartRate = heartRate
        inputs.steps = steps
        inputs.activeEnergy = activeEnergy
        inputs.workouts = workouts
        inputs.sleep = sleep
        let grid = Grid(inputs)

        let still = heartRate.filter {
            if case .still = grid.filter(at: $0.start, inputs: inputs, ceiling: .infinity) { return true }
            return false
        }
        guard let firstMedian = median(still.map(\.value)) else { return nil }
        // Drop movement the filters missed, then measure again.
        let kept = still.filter { $0.value <= firstMedian + activityCeilingBPM }
        let values = kept.map(\.value)
        guard let center = median(values) else { return nil }
        let days = Set(kept.map { calendar.startOfDay(for: $0.start) }).count
        let byBlock = Dictionary(grouping: kept) { block($0.start, calendar: calendar) }
            .filter { $0.value.count >= minBlockSlots }
            .compactMapValues { median($0.map(\.value)) }
        // Spread around each slot's own time-of-day normal, so the morning-
        // to-afternoon swing doesn't widen the scale and blunt the score.
        let residuals = kept.map { $0.value - (byBlock[block($0.start, calendar: calendar)] ?? center) }
        guard let spread = mad(residuals, around: median(residuals) ?? 0) else { return nil }

        let daytime = hrv
            .filter { reading in
                reading.value > 0 && !sleep.contains { $0.contains(reading.date) } && !mindful.contains { $0.contains(reading.date) }
            }
            .map { log($0.value) }
        var lnHRV: Double?
        var lnScale: Double?
        if daytime.count >= minHRVReadings, let center = median(daytime), let spread = mad(daytime, around: center) {
            lnHRV = center
            lnScale = max(minimumHRVScale, 1.4826 * spread)
        }
        return Baseline(
            stillHeartRate: center,
            heartRateScale: max(minimumHeartRateScale, 1.4826 * spread),
            lnHRV: lnHRV,
            lnHRVScale: lnScale,
            days: days,
            slots: kept.count,
            byBlock: byBlock
        )
    }

    /// RMSSD in ms from beat times: the root mean square of successive
    /// differences between beat-to-beat intervals, skipping any interval
    /// that spans a gap. Nil with fewer than 10 usable differences.
    static func rmssd(beats: [Beat]) -> Double? {
        var intervals: [Double?] = []
        for index in beats.indices.dropFirst() {
            let beat = beats[index]
            let interval = (beat.time - beats[index - 1].time) * 1000
            // 300–2000 ms: 30–200 bpm; anything else is a missed or extra beat.
            intervals.append(beat.afterGap || interval < 300 || interval > 2000 ? nil : interval)
        }
        var squares: [Double] = []
        for index in intervals.indices.dropFirst() {
            if let current = intervals[index], let previous = intervals[index - 1] {
                squares.append(pow(current - previous, 2))
            }
        }
        guard squares.count >= 10 else { return nil }
        return sqrt(squares.reduce(0, +) / Double(squares.count))
    }

    // MARK: Explanations

    /// Stretches when a still heart rate has a known cause other than
    /// stress: 90 minutes from a meal of `largeMealKcal` or more, and
    /// alcohol from the first drink until it has cleared, plus
    /// `alcoholTail` after two or more drinks.
    static func explanations(
        meals: [(date: Date, calories: Int)],
        alcohol: [AlcoholEngine.Dose]
    ) -> [Explanation] {
        var result = meals
            .filter { $0.calories >= largeMealKcal }
            .map { Explanation(interval: DateInterval(start: $0.date, duration: mealWindow), cause: .meal) }
        if let first = alcohol.map(\.date).min() {
            let cleared = AlcoholEngine.clearedAt(alcohol)
            let total = alcohol.reduce(0) { $0 + $1.grams }
            let end = total >= alcoholTailGrams ? cleared.addingTimeInterval(alcoholTail) : cleared
            if end > first {
                result.append(Explanation(interval: DateInterval(start: first, end: end), cause: .alcohol))
            }
        }
        return result
    }

    /// Sauna sessions (logged as a workout by a sauna app or titled so) and
    /// workouts in hot weather lift heart rate for an hour after they end.
    /// The session itself is already left out as a workout.
    static func heatExplanations(_ candidates: [HeatCandidate]) -> [Explanation] {
        candidates.compactMap { candidate in
            let sauna = candidate.names.contains { name in
                let lowered = name.lowercased()
                return saunaWords.contains { lowered.contains($0) }
            }
            let hot = (candidate.celsius ?? -.infinity) >= hotWorkoutCelsius
            guard sauna || hot else { return nil }
            let interval = DateInterval(start: candidate.interval.start, end: candidate.interval.end.addingTimeInterval(heatTail))
            return Explanation(interval: interval, cause: .heat)
        }
    }

    /// Causes Health holds for `start` to `end`: heat, and drinks logged
    /// in Health from 18 hours before. Meals logged in Atlas aren't in
    /// Health, so past days are scored without them.
    static func healthExplanations(
        heat: [HeatCandidate],
        drinks: [AlcoholEngine.Dose],
        from start: Date,
        to end: Date
    ) -> [Explanation] {
        let dayDrinks = drinks.filter { $0.date >= start.addingTimeInterval(-alcoholLookback) && $0.date < end }
        let dayHeat = heat.filter { $0.interval.end > start.addingTimeInterval(-heatTail) && $0.interval.start < end }
        return explanations(meals: [], alcohol: dayDrinks) + heatExplanations(dayHeat)
    }

    // MARK: Helpers

    static func block(_ date: Date, calendar: Calendar) -> Int {
        calendar.component(.hour, from: date) / blockHours
    }

    /// Slot starts on the 5-minute grid from waking up to now.
    static func slotStarts(from wake: Date, to now: Date) -> [Date] {
        guard now > wake else { return [] }
        var starts: [Date] = []
        var start = Date(timeIntervalSince1970: (wake.timeIntervalSince1970 / slotSeconds).rounded(.down) * slotSeconds)
        while start < now {
            starts.append(start)
            start = start.addingTimeInterval(slotSeconds)
        }
        return starts
    }

    static func key(_ date: Date) -> Int {
        Int((date.timeIntervalSince1970 / slotSeconds).rounded(.down))
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    static func mad(_ values: [Double], around center: Double) -> Double? {
        median(values.map { abs($0 - center) })
    }

    private static func nearest(_ readings: [NightlyVitalsEngine.Reading], to date: Date) -> NightlyVitalsEngine.Reading? {
        readings
            .filter { abs($0.date.timeIntervalSince(date)) <= hrvReach }
            .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// A lone High slot reads as Raised: High needs ten minutes.
    private static func requireHighRuns(_ slots: [Slot]) -> [Slot] {
        slots.indices.map { index in
            let slot = slots[index]
            guard slot.zone == .high, let level = slot.level else { return slot }
            let before = index > 0 && slots[index - 1].zone == .high
            let after = index + 1 < slots.count && slots[index + 1].zone == .high
            guard !before, !after else { return slot }
            let capped = min(level, Zone.high.floor - 1)
            return Slot(start: slot.start, state: .scored(level: capped, zone: .raised))
        }
    }

    private static func summarize(
        _ slots: [Slot],
        inputs: Inputs,
        baseline: Baseline,
        grid: Grid,
        hrv: [NightlyVitalsEngine.Reading]
    ) -> Day {
        let minutesPerSlot = Int(slotSeconds / 60)
        var minutes: [Zone: Int] = [:]
        var longest = 0
        var run = 0
        for slot in slots {
            if let zone = slot.zone { minutes[zone, default: 0] += minutesPerSlot }
            if slot.zone == .high {
                run += minutesPerSlot
                longest = max(longest, run)
            } else if slot.state != .missing {
                run = 0
            }
        }
        let levels = slots.compactMap(\.level)
        let average = levels.isEmpty ? nil : Int((Double(levels.reduce(0, +)) / Double(levels.count)).rounded())

        var current: Current?
        if let last = slots.last(where: { $0.level != nil }),
           inputs.now.timeIntervalSince(last.start) <= currentReach,
           let level = last.level, let zone = last.zone,
           let bpm = grid.heartRate[key(last.start)] {
            current = Current(at: last.start, level: level, zone: zone, heartRateAbove: bpm - baseline.stillHeartRate(at: last.start, calendar: inputs.calendar))
        }
        return Day(
            status: .ready,
            slots: slots,
            current: current,
            average: average,
            minutes: minutes,
            longestHigh: longest,
            latestHRV: hrv.filter { $0.date <= inputs.now }.max { $0.date < $1.date }?.value,
            hrvMedian: baseline.hrvMedian,
            stillReadings: inputs.readingCounts.isEmpty ? nil : slots
                .filter { $0.level != nil }
                .reduce(0) { $0 + (inputs.readingCounts[key($1.start)] ?? 0) },
            hrvIsRMSSD: baseline.usesRMSSD
        )
    }

    private enum Filter {
        case still(bpm: Double)
        case skip(State)
    }

    /// Buckets keyed by slot, and the filters every slot goes through.
    private struct Grid {
        let heartRate: [Int: Double]
        let steps: [Int: Double]
        let activeEnergy: [Int: Double]

        init(_ inputs: Inputs) {
            heartRate = Self.index(inputs.heartRate)
            steps = Self.index(inputs.steps)
            activeEnergy = Self.index(inputs.activeEnergy)
        }

        private static func index(_ buckets: [Bucket]) -> [Int: Double] {
            Dictionary(buckets.map { (StressEngine.key($0.start), $0.value) }, uniquingKeysWith: +)
        }

        func filter(at start: Date, inputs: Inputs, ceiling: Double) -> Filter {
            let end = start.addingTimeInterval(StressEngine.slotSeconds)
            if inputs.sleep.contains(where: { $0.start < end && $0.end > start }) { return .skip(.asleep) }
            if inputs.workouts.contains(where: { $0.start < end && $0.end > start }) { return .skip(.active) }
            if inputs.workouts.contains(where: { $0.end <= start && start < $0.settled }) { return .skip(.recovering) }
            let key = StressEngine.key(start)
            guard let bpm = heartRate[key] else { return .skip(.missing) }
            // Sitting logs no step samples, so no bucket means no steps.
            let recentSteps = (steps[key] ?? 0) + (steps[key - 1] ?? 0)
            if recentSteps >= StressEngine.stillSteps { return .skip(.active) }
            if (activeEnergy[key] ?? 0) >= StressEngine.stillActiveKcal { return .skip(.active) }
            if bpm > ceiling { return .skip(.active) }
            return .still(bpm: bpm)
        }
    }
}
