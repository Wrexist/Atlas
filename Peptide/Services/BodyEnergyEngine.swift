import Foundation

/// The body's energy through the day, like a battery: it wakes at the
/// morning's Recovery score and drains with time awake, training and a
/// heart rate held above resting, recharges with calm rest and naps, and
/// follows food: hunger once the stomach has been empty a while, the
/// calories given back as they are taken up, the dip after a big rise in
/// blood sugar and the drowsy spell after a big meal (see `MealDigestionEngine`), and water.
/// Pure value-in / value-out, so every rule tests without HealthKit.
///
/// The model walks the day in short steps from waking to now. Every
/// change is booked to the factor that caused it, so the detail sheet
/// can say why the number moved rather than only that it did.
enum BodyEnergyEngine {

    enum Factor: String, CaseIterable, Sendable {
        /// The steady cost of being awake.
        case awake
        /// Workouts, by effort (the rating, else heart rate).
        case training
        /// Heart rate held past half its reserve outside a workout: hurried
        /// stairs, a run for the bus, stress. Easy walking doesn't count.
        case strain
        /// Sitting still with stress in Raised or High (see `StressEngine`).
        case stress
        /// Calm stretches near resting heart rate.
        case rest
        /// Sleep after waking.
        case nap
        /// The stomach empty for a while: hunger drains.
        case hunger
        /// Calories being taken up give back what hunger took.
        case food
        /// The dip a couple of hours after a lot of fast carbs.
        case sugar
        /// The drowsy spell after a big meal. Passes on its own.
        case meal
        /// Little water logged by the afternoon.
        case hydration
        /// Coffee, tea, energy drinks and caffeine supplements: a lift
        /// for a few hours that fades as the body clears it, smaller for
        /// a daily habit, and a weight while a habit goes without.
        case caffeine
        /// Drowsiness while alcohol is being cleared, and the morning
        /// after a heavy evening.
        case alcohol
        /// Resting heart rate, temperature and breathing up together last
        /// night: the body fighting something off tires faster.
        case illness
        /// Short nights earlier in the week weigh on top of last night.
        case sleepDebt
        /// Time in daylight in the last hour or so, from the Watch's light sensor.
        case daylight
        /// The body clock: grogginess just after waking, the early
        /// afternoon dip, and the second wind before bed.
        case rhythm
        /// How the user's own check-ins have rated days the model scored.
        case personal
    }

    struct Workout: Equatable, Sendable {
        let start: Date
        let end: Date
        /// Apple's 1–10 effort score, else nil and heart rate decides.
        let effort: Double?
    }

    typealias Meal = MealDigestionEngine.Meal

    struct Inputs: Sendable {
        let wake: Date
        /// The morning's charge, 0…100: the Recovery score.
        let startEnergy: Double
        let now: Date
        var heartRate: [HeartRateZoneEngine.Sample] = []
        var restingHeartRate: Double?
        var maxHeartRate: Double = BodyEnergyEngine.fallbackMaxHeartRate
        var workouts: [Workout] = []
        var naps: [DateInterval] = []
        var meals: [Meal] = []
        /// Hunger only counts for someone who logs food; otherwise an
        /// empty log would read as an empty stomach.
        var tracksFood = false
        var calorieTarget: Int?
        /// Today's water against the goal, 0…; nil when no goal is known.
        var waterShare: Double?
        /// When the user usually goes to bed, for the forecast.
        var bedtime: Date?
        var caffeine: [CaffeineEngine.Dose] = []
        /// Milligrams of caffeine a day over the past week, for tolerance
        /// and withdrawal.
        var caffeineHabit: Double = 0
        /// Drinks since the evening before waking.
        var alcohol: [AlcoholEngine.Dose] = []
        /// Alcohol on board through the day, worked out once by `day`;
        /// leave nil.
        var alcoholLevels: AlcoholEngine.Levels?
        /// Last night's vitals rising together, else nil.
        var illness: IllnessWatchEngine.Watch?
        /// Hours short of the sleep target over the nights before last
        /// night (last night is already in the morning's Recovery).
        var sleepDebtHours: Double = 0
        /// Minutes in daylight per Watch sample, dated at the sample's end.
        var daylight: [Reading] = []
        /// How the user's check-ins have shown the model to run high or
        /// low; see `EnergyCalibrationEngine`.
        var personal: EnergyCalibrationEngine.Personal = .identity
        /// Stress zone of each still 5-minute slot, by `StressEngine.key`.
        /// Movement and workouts aren't in it; they keep the heart-rate rules.
        var stress: [Int: StressEngine.Zone] = [:]
    }

    struct Reading: Equatable, Sendable {
        let date: Date
        let value: Double
    }

    struct Day: Equatable, Sendable {
        let wake: Date
        /// The morning's charge, before grogginess and other passing
        /// effects, so the first point of the curve can sit below it.
        let start: Int
        let now: Int
        /// One reading per step from waking to now, for the day's curve.
        let curve: [Reading]
        /// Points each factor moved the battery today: negative drains,
        /// positive charges. Factors that moved it less than a point are
        /// left out.
        let factors: [Contribution]
        /// Expected energy at bedtime if the rest of the day is quiet.
        let forecast: Reading?
        /// The expected curve from now to bedtime, a quiet rest of the
        /// day with what's already eaten and drunk still playing out.
        let ahead: [Reading]
        /// A dip coming in that curve, when one is deep enough to plan
        /// around.
        let dip: Dip?
        /// The latest a usual coffee still leaves sleep alone; nil without
        /// a bedtime or once it is too late for one.
        let lastCup: Date?
        /// Calories still being taken up, and until when.
        let digesting: Digesting?
        /// Milligrams of caffeine still in the body at bedtime, when
        /// enough to make sleep lighter.
        let caffeineAtBedtime: Int?
        /// How the user's check-ins adjust every reading.
        let personal: EnergyCalibrationEngine.Personal
        /// Last night's vitals rising together, which made today drain
        /// faster; nil on an ordinary day.
        let illness: IllnessWatchEngine.Watch?
    }

    struct Dip: Equatable, Sendable {
        /// The bottom of the dip.
        let date: Date
        /// Points the passing effects pull below where they are now.
        let depth: Int
        /// What mostly causes it.
        let cause: Factor
    }

    struct Digesting: Equatable, Sendable {
        let calories: Int
        let until: Date
    }

    struct Contribution: Equatable, Sendable {
        let factor: Factor
        let points: Int
    }

    // MARK: - Tuning
    //
    // Calibrated so a quiet 16-hour day costs about 35 points and an hour
    // at effort 7 about 20. Consumer "body battery" scores land in the
    // same ranges.

    static let step: TimeInterval = 5 * 60
    /// Being awake: felt alertness holds fairly steady through the day,
    /// helped by the body clock's evening wake-maintenance zone, and falls
    /// away once that support withdraws around habitual bedtime (two-
    /// process model; Borbély 1982; Åkerstedt & Folkard 1997). So the
    /// drain is steady until an hour before usual bedtime (15 hours awake
    /// when it isn't known), then steepens by a point an hour each hour,
    /// up to a cap.
    static let awakeDrainPerHour = 2.0
    static let lateDrainBeforeBed: TimeInterval = 3600
    static let lateDrainFallbackHours = 15.0
    static let lateDrainSlope = 1.0
    static let maxAwakeDrainPerHour = 5.0
    /// Workout drain per minute is `trainingBase + trainingScale * (effort/10)^1.5`;
    /// light sessions (effort up to `lightEffort`) skip the base.
    /// The base fades in between effort 4 and 5.
    static let trainingBase = 0.05
    static let lightEffort = 4.0
    /// Half of a workout's cost comes back over the hours after it, as
    /// post-exercise tiredness passes; the rest stays until sleep.
    static let trainingRecoveryShare = 0.5
    static let trainingRecoveryTime: TimeInterval = 2 * 3600
    static let trainingScale = 0.5
    /// A workout with neither a rating nor heart rate counts as this effort.
    static let defaultEffort = 5.0
    /// Heart rate past this share of its reserve (resting to max), outside
    /// a workout, starts to cost. Light activity like walking lifts felt
    /// energy rather than draining it (Loy, O'Connor & Dishman 2013,
    /// Fatigue 1:223), so it is left out.
    static let strainReserveShare = 0.5
    /// Extra points per minute for each beat over the strain threshold.
    static let strainPerBeatMinute = 0.004
    static let maxStrainPerMinute = 0.25
    /// Heart rate within this of resting counts as calm rest.
    static let calmBand = 6.0
    /// Calm rest slows the awake drain but doesn't reverse it: only sleep
    /// clears sleep pressure.
    static let restChargePerHour = 1.0
    /// Sitting still under stress tires: Raised and High drain on top of
    /// time awake. Bevel's Energy Bank works the same way; the amounts are
    /// a judgement call, High about doubling the hour's drain.
    static let raisedStressPerHour = 1.5
    static let highStressPerHour = 4.0
    static let napChargePerHour = 9.0
    /// A reading this old no longer describes the current step.
    static let heartRateMaxAge: TimeInterval = 15 * 60
    /// Hunger: starts a while after the last real meal has been taken up
    /// (longer after a bigger one), or three hours after waking, which
    /// follows the night's fast. It drains gently and levels off: a day of
    /// fasting tires people only modestly.
    static let hungerResetCalories = 100
    static let hungerGraceMinutesPerKcal = 0.1
    static let hungerGraceAfterMeal: ClosedRange<TimeInterval> = (20 * 60)...(90 * 60)
    static let hungerGraceAfterWaking: TimeInterval = 3 * 3600
    static let hungerDrainPerHour = 1.5
    static let maxHunger = 12.0
    /// Calories taken up give back one point per this many, but only what
    /// hunger took: food refuels, it doesn't add sleep's charge.
    static let caloriesPerPoint = 100.0
    /// Water: the share of the goal expected by each waking hour.
    static let drinkingDayHours = 13.0
    /// Sleep debt: past an hour's slack for measurement noise, each hour
    /// short over the week adds to the hourly drain, up to a cap. Function
    /// falls steadily under repeated short nights while felt sleepiness
    /// levels off, so the cap is modest (Van Dongen et al. 2003, Sleep 26:117).
    static let sleepDebtFreeHours = 1.0
    static let sleepDebtDrainPerHourOwed = 0.1
    static let maxSleepDebtDrain = 0.8
    /// Daylight: a point per 20 minutes, up to 2, fading over the hour
    /// after. Bright light's daytime lift is small and short-lived (Lok et
    /// al. 2018, J Biol Rhythms 33:589).
    static let daylightMinutesPerPoint = 20.0
    static let maxDaylight = 2.0
    static let daylightFade: TimeInterval = 60 * 60
    /// Illness: when two of last night's vitals rose together, each
    /// waking hour costs this much more, more with all three or a second
    /// night. People fighting an infection tire sooner even before they
    /// feel ill (Dantzer et al. 2008, Nat Rev Neurosci 9:46); the lower
    /// morning charge is already in Recovery.
    /// Mild, since a two-signal flag is often a false alarm and Recovery
    /// already reads the resting heart rate and other vitals behind it.
    static let illnessDrainPerHour = 0.5
    static let severeIllnessDrainPerHour = 0.8
    /// A dip worth planning around: passing effects pulling at least
    /// `dipDepth` below where they are now, with at least
    /// `dipBeyondRhythm` of that from a meal, sugar or alcohol (the
    /// afternoon low alone is every day's, not news), between half an
    /// hour from now and two hours before bed. Caffeine and withdrawal are
    /// left out: a cup wearing off only takes back its own lift, and the
    /// heads-up shouldn't send a habit for another coffee.
    static let dipDepth = 4.0
    static let dipBeyondRhythm = 1.5
    static let dipEarliest: TimeInterval = 30 * 60
    static let dipLatestBeforeBed: TimeInterval = 2 * 3600
    static let aheadStep: TimeInterval = 15 * 60
    /// Light and moderate workouts (effort up to 6) leave people feeling
    /// more energetic for about an hour afterwards (Loy, O'Connor &
    /// Dishman 2013, Fatigue 1:223): most after the lightest, so an easy
    /// session ends about where it started.
    static let exerciseLiftLight = 8.0
    static let exerciseLiftModerate = 4.0
    static let exerciseLiftMaxEffort = 6.0
    static let exerciseLiftLightestEffort = 3.0
    static let exerciseLiftFade: TimeInterval = 60 * 60
    /// Body clock. Grogginess on waking fades within about half an hour
    /// (Tassi & Muzet 2000, Sleep Med Rev 4:341). Alertness dips in the
    /// early afternoon with or without lunch (Monk 2005, Clin Sports Med 24:e15),
    /// and lifts again in the hours before habitual bedtime, the "wake
    /// maintenance zone" (Strogatz et al. 1987; Lavie 1986).
    static let wakeGrogginess = 4.0
    static let grogginessFade: TimeInterval = 20 * 60
    static let afternoonDip = 3.0
    static let afternoonDipCentre: TimeInterval = 7.5 * 3600
    static let afternoonDipHalfWidth: TimeInterval = 2 * 3600
    static let eveningLift = 2.0
    static let eveningLiftBeforeBed: TimeInterval = 3 * 3600
    static let eveningLiftHalfWidth: TimeInterval = 2 * 3600
    /// Water: past this many hours awake, being this far behind the
    /// goal's even pace costs a flat few points.
    static let hydrationGraceHours = 6.0
    static let hydrationShortfall = 0.35
    static let hydrationPenalty = 3.0
    static let fallbackMaxHeartRate = 190.0

    /// Tanaka's 208 − 0.7 × age, the closest of the simple formulas.
    static func maxHeartRate(age: Int?) -> Double {
        guard let age, age > 0 else { return fallbackMaxHeartRate }
        return 208 - 0.7 * Double(age)
    }

    // MARK: - Public

    /// Naps after waking as whole bouts: one source's sleep (the one with
    /// most of it, so a second tracker doesn't double it), with stages a
    /// few minutes apart joined into one nap.
    static func napBouts(_ segments: [SleepScoreEngine.Segment], from wake: Date, to now: Date) -> [DateInterval] {
        let asleep = segments.filter { $0.stage != .awake && $0.start >= wake && $0.start <= now }
        let bySource = Dictionary(grouping: asleep, by: \.source)
        let totals = bySource.mapValues { $0.reduce(0) { $0 + $1.duration } }
        // Ties go to the source name, so a refresh never swaps them.
        guard let mainSource = totals.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value })?.key,
              let main = bySource[mainSource]
        else { return [] }
        var bouts: [DateInterval] = []
        for segment in main.sorted(by: { $0.start < $1.start }) {
            if let last = bouts.last, segment.start.timeIntervalSince(last.end) < napJoinGap {
                bouts[bouts.count - 1] = DateInterval(start: last.start, end: max(last.end, min(segment.end, now)))
            } else {
                bouts.append(DateInterval(start: segment.start, end: max(segment.start, min(segment.end, now))))
            }
        }
        return bouts
    }

    static let napJoinGap: TimeInterval = 5 * 60

    /// Hours short of `targetHours` over the six nights before last night.
    /// Last night is already in the morning's Recovery, so it isn't
    /// counted twice; nights without a record count as nothing owed.
    static func sleepDebtHours(nights: [SleepScoreEngine.Night], lastNight: SleepScoreEngine.Night?, targetHours: Double) -> Double {
        guard let lastEnd = lastNight?.end else { return 0 }
        let earlier = nights.filter {
            $0.end < lastEnd.addingTimeInterval(-6 * 3600) && $0.end > lastEnd.addingTimeInterval(-6.5 * 86_400)
        }
        return SleepInsightsEngine.sleepDebt(asleep: earlier.map(\.asleep), targetHours: targetHours) / 3600
    }

    /// Without a recorded night the day is taken to start at 07:00, or now
    /// if earlier, so the ring still drains from the morning's Recovery.
    static func assumedWake(now: Date, calendar: Calendar) -> Date {
        let seven = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: now) ?? now
        return min(seven, now)
    }

    /// A believable day for the screenshot demo: woke at 78, a hard hour
    /// at the gym, lunch, an afternoon on the go.
    static func demo(now: Date = .now) -> Day {
        let wake = now.addingTimeInterval(-7 * 3600)
        func at(_ hours: Double) -> Date { wake.addingTimeInterval(hours * 3600) }
        let calm = stride(from: 0.0, to: 1.5, by: 1.0 / 12).map { HeartRateZoneEngine.Sample(date: at($0), bpm: 58) }
        let busy = stride(from: 4.0, to: 7.0, by: 1.0 / 12).map { HeartRateZoneEngine.Sample(date: at($0), bpm: 82) }
        var inputs = Inputs(
            wake: wake,
            startEnergy: 78,
            now: now,
            heartRate: calm + busy,
            restingHeartRate: 55,
            workouts: [Workout(start: at(1.5), end: at(2.6), effort: 7)],
            meals: [
                Meal(date: at(0.5), calories: 550, carbsG: 60, proteinG: 35, fatG: 18),
                Meal(date: at(5.8), calories: 950, carbsG: 95, proteinG: 45, fatG: 40, fiberG: 8),
            ],
            tracksFood: true,
            calorieTarget: 2700,
            waterShare: 0.45,
            bedtime: at(16.5),
            caffeine: [CaffeineEngine.Dose(date: at(0.6), milligrams: 80), CaffeineEngine.Dose(date: at(6.5), milligrams: 80)],
            caffeineHabit: 160,
            sleepDebtHours: 4,
            daylight: [Reading(date: at(2.9), value: 20), Reading(date: at(6.6), value: 15)]
        )
        inputs.stress = StressEngine.demo(now: now).zonesBySlot
        return day(inputs)
    }

    static func day(_ given: Inputs) -> Day {
        var inputs = given
        inputs.meals = given.meals.filter(MealDigestionEngine.isFood)
        if !inputs.alcohol.isEmpty {
            inputs.alcoholLevels = AlcoholEngine.Levels(inputs.alcohol, until: max(inputs.now, inputs.bedtime ?? inputs.now))
        }
        let start = clamp(inputs.startEnergy)
        var battery = start
        var booked: [Factor: Double] = [:]
        var hungerDebt = 0.0
        var curve = [Reading(date: inputs.wake, value: personal(battery + passing(at: inputs.wake, inputs: inputs).total, inputs))]
        let heartRate = inputs.heartRate.sorted { $0.date < $1.date }
        var cursor = 0
        // Points each workout cost, by its index, for the recovery after it.
        var spent: [Int: Double] = [:]

        var time = inputs.wake
        while time < inputs.now {
            let end = min(time.addingTimeInterval(step), inputs.now)
            let minutes = end.timeIntervalSince(time) / 60
            let bpm = latestHeartRate(heartRate, cursor: &cursor, at: end)
            var stepChanges = changes(in: time..<end, minutes: minutes, bpm: bpm, battery: battery, inputs: inputs)
            stepChanges += foodChanges(in: time..<end, hungerDebt: hungerDebt, inputs: inputs)
            let workout = inputs.workouts.firstIndex { $0.start <= time && time < $0.end }
            for (factor, delta) in stepChanges {
                let applied = clamp(battery + delta) - battery
                battery += applied
                booked[factor, default: 0] += applied
                if factor == .training, let workout { spent[workout, default: 0] -= applied }
                if factor == .hunger { hungerDebt -= applied }
                if factor == .food { hungerDebt = max(0, hungerDebt - applied) }
            }
            let recovered = recovery(at: end, spent: spent, inputs: inputs)
            curve.append(Reading(date: end, value: personal(battery + recovered + passing(at: end, inputs: inputs).total, inputs)))
            time = end
        }

        let passingNow = passing(at: inputs.now, inputs: inputs)
        if passingNow.dip != 0 { booked[.sugar] = passingNow.dip }
        if passingNow.slump != 0 { booked[.meal] = passingNow.slump }
        if passingNow.caffeine + passingNow.withdrawal != 0 { booked[.caffeine] = passingNow.caffeine + passingNow.withdrawal }
        if passingNow.alcohol != 0 { booked[.alcohol] = passingNow.alcohol }
        if passingNow.rhythm != 0 { booked[.rhythm] = passingNow.rhythm }
        if passingNow.daylight != 0 { booked[.daylight] = passingNow.daylight }
        let recovered = recovery(at: inputs.now, spent: spent, inputs: inputs)
        if passingNow.exercise + recovered != 0 { booked[.training, default: 0] += passingNow.exercise + recovered }
        let thirst = thirstPenalty(inputs)
        if thirst > 0 { booked[.hydration] = -thirst }
        let carried = battery - thirst
        let raw = clamp(carried + recovered + passingNow.total)
        let adjustment = inputs.personal.adjustment(raw)
        if adjustment != 0 { booked[.personal] = adjustment }
        let now = clamp(raw + adjustment)
        if let last = curve.indices.last { curve[last] = Reading(date: curve[last].date, value: now) }

        let ahead = Self.ahead(from: carried, hungerDebt: hungerDebt, inputs: inputs) { recovery(at: $0, spent: spent, inputs: inputs) }
        let bedtime = inputs.bedtime.flatMap { $0 > inputs.now ? $0 : nil }
        let doses = inputs.caffeine.filter { $0.date <= inputs.now }
        return Day(
            wake: inputs.wake,
            start: Int(start.rounded()),
            now: Int(now.rounded()),
            curve: curve,
            factors: ordered(booked),
            forecast: ahead.last.flatMap { $0.date == bedtime ? $0 : nil },
            ahead: ahead,
            dip: Self.dip(in: ahead, inputs: inputs),
            lastCup: CaffeineEngine.lastCup(doses, now: inputs.now, bedtime: bedtime),
            digesting: digesting(inputs),
            caffeineAtBedtime: CaffeineEngine.leftAtBedtime(doses, bedtime: bedtime),
            personal: inputs.personal,
            illness: inputs.illness
        )
    }

    /// A model reading with the user's own fit applied, held to 0…100.
    private static func personal(_ raw: Double, _ inputs: Inputs) -> Double {
        let held = clamp(raw)
        return clamp(held + inputs.personal.adjustment(held))
    }

    /// The expected curve from now to bedtime, in quarter hours, ending
    /// exactly at bedtime. The rest of the day costs the awake drain plus
    /// any sleep debt or illness; food still being taken up gives back
    /// what hunger took; what is already eaten, drunk or trained keeps
    /// playing out (dips, caffeine, alcohol, the tiredness that passes),
    /// and so does the body clock. Hunger to come isn't counted: the user
    /// will likely eat. Empty without a bedtime still to come.
    static func ahead(from battery: Double, hungerDebt: Double, inputs: Inputs, recovered: (Date) -> Double) -> [Reading] {
        guard let bedtime = inputs.bedtime, bedtime > inputs.now else { return [] }
        let awake = inputs.now.timeIntervalSince(inputs.wake) / 3600
        let lateAfter = lateDrainStart(inputs)
        let steady = sleepDebtDrain(inputs) + illnessDrain(inputs)
        // On the clock's quarter hours, so a refresh five minutes later
        // finds the same points and the same dip.
        let first = (inputs.now.timeIntervalSinceReferenceDate / aheadStep).rounded(.down) * aheadStep + aheadStep
        var times = Array(stride(from: Date(timeIntervalSinceReferenceDate: first), to: bedtime, by: aheadStep))
        times.append(bedtime)
        return times.map { time in
            let hours = time.timeIntervalSince(inputs.now) / 3600
            let absorbed = inputs.meals.reduce(0) { $0 + MealDigestionEngine.absorbedCalories($1, in: inputs.now..<time) }
            let refuel = min(hungerDebt, absorbed / caloriesPerPoint)
            let drain = awakeCost(fromHours: awake, toHours: awake + hours, lateAfter: lateAfter) + hours * steady
            let raw = battery + recovered(time) + refuel - drain + passing(at: time, inputs: inputs).total
            return Reading(date: time, value: personal(raw, inputs))
        }
    }

    /// The point ahead where passing effects (a meal's dip or drowsy
    /// spell or alcohol, deepened by the afternoon low) pull
    /// hardest below where they are now, when that is deep enough and a
    /// meal, sugar or alcohol carries it, while there's still time to act
    /// on it. The
    /// day's steady running down is not a dip.
    static func dip(in ahead: [Reading], inputs: Inputs) -> Dip? {
        guard let bedtime = inputs.bedtime else { return nil }
        let earliest = inputs.now.addingTimeInterval(dipEarliest)
        let latest = bedtime.addingTimeInterval(-dipLatestBeforeBed)
        guard earliest < latest else { return nil }
        let passingNow = passing(at: inputs.now, inputs: inputs)
        let candidates = ahead.filter { $0.date >= earliest && $0.date <= latest }.map { reading in
            (date: reading.date, passing: passing(at: reading.date, inputs: inputs))
        }
        guard let bottom = candidates.min(by: { $0.passing.forDip < $1.passing.forDip }) else { return nil }
        let then = bottom.passing
        let depth = passingNow.forDip - then.forDip
        // The body clock deepens a dip but never carries one alone: a
        // meal, sugar or alcohol has to, and the dip is named for it.
        let drops: [(Factor, Double)] = [
            (.sugar, then.dip - passingNow.dip),
            (.meal, then.slump - passingNow.slump),
            (.alcohol, then.alcohol - passingNow.alcohol),
        ]
        let carried = drops.reduce(0) { $0 + min(0, $1.1) }
        guard depth >= dipDepth, carried <= -dipBeyondRhythm,
              let cause = drops.min(by: { $0.1 < $1.1 }), cause.1 < 0
        else { return nil }
        return Dip(date: bottom.date, depth: Int(depth.rounded()), cause: cause.0)
    }

    /// Workout cost given back by `date`: a share of each, returning over
    /// the hours after it ends.
    private static func recovery(at date: Date, spent: [Int: Double], inputs: Inputs) -> Double {
        spent.reduce(0) { total, item in
            let since = date.timeIntervalSince(inputs.workouts[item.key].end)
            guard since > 0 else { return total }
            return total + trainingRecoveryShare * item.value * (1 - exp(-since / trainingRecoveryTime))
        }
    }

    /// Hours after waking when the drain starts to steepen.
    static func lateDrainStart(_ inputs: Inputs) -> Double {
        guard let bedtime = inputs.bedtime, bedtime > inputs.wake else { return lateDrainFallbackHours }
        return bedtime.addingTimeInterval(-lateDrainBeforeBed).timeIntervalSince(inputs.wake) / 3600
    }

    /// Points an hour for being awake, `hours` after waking.
    static func awakeDrain(hoursAwake hours: Double, lateAfter: Double = lateDrainFallbackHours) -> Double {
        min(maxAwakeDrainPerHour, awakeDrainPerHour + lateDrainSlope * max(0, hours - lateAfter))
    }

    /// Points being awake costs between two times, in hours after waking,
    /// summed in the model's own steps.
    static func awakeCost(fromHours start: Double, toHours end: Double, lateAfter: Double = lateDrainFallbackHours) -> Double {
        let stepHours = step / 3600
        var total = 0.0
        var hour = start
        while hour < end {
            let next = min(hour + stepHours, end)
            total += awakeDrain(hoursAwake: (hour + next) / 2, lateAfter: lateAfter) * (next - hour)
            hour = next
        }
        return total
    }

    // MARK: - Food

    /// Hunger once the stomach has been empty past its grace, and the
    /// calories taken up this step paying that hunger back.
    private static func foodChanges(in window: Range<Date>, hungerDebt: Double, inputs: Inputs) -> [(Factor, Double)] {
        let minutes = window.upperBound.timeIntervalSince(window.lowerBound) / 60
        let absorbed = inputs.meals.reduce(0) { $0 + MealDigestionEngine.absorbedCalories($1, in: window) }
        var result: [(Factor, Double)] = []
        if absorbed > 0, hungerDebt > 0 {
            result.append((.food, min(hungerDebt, absorbed / caloriesPerPoint)))
        }
        // The night's fast gives at least the morning grace, even after a
        // snack logged just before the watch saw waking.
        let awakeLongEnough = window.lowerBound.timeIntervalSince(inputs.wake) >= hungerGraceAfterWaking
        if inputs.tracksFood, awakeLongEnough, hungerDebt < maxHunger, let empty = emptyFor(at: window.lowerBound, inputs: inputs),
           empty.duration >= empty.grace {
            result.append((.hunger, -min(maxHunger - hungerDebt, hungerDrainPerHour * minutes / 60)))
        }
        return result
    }

    /// How long the stomach has been empty of a real meal at `date`, and
    /// the grace before that turns to hunger; nil while one is still in
    /// it. Snacks pay hunger back as they are taken up but don't reset it.
    private static func emptyFor(at date: Date, inputs: Inputs) -> (duration: TimeInterval, grace: TimeInterval)? {
        let meals = inputs.meals.filter { $0.date <= date && $0.calories >= hungerResetCalories }
        let ends = meals.map { (end: MealDigestionEngine.absorption($0).end, calories: $0.calories) }
        if ends.contains(where: { date < $0.end }) { return nil }
        guard let last = ends.max(by: { $0.end < $1.end }) else {
            return (date.timeIntervalSince(inputs.wake), hungerGraceAfterWaking)
        }
        let grace = Double(last.calories) * hungerGraceMinutesPerKcal * 60
        return (date.timeIntervalSince(last.end), min(hungerGraceAfterMeal.upperBound, max(hungerGraceAfterMeal.lowerBound, grace)))
    }

    struct Passing {
        var dip = 0.0, slump = 0.0, caffeine = 0.0, withdrawal = 0.0, alcohol = 0.0, rhythm = 0.0, exercise = 0.0, daylight = 0.0
        var total: Double { dip + slump + caffeine + withdrawal + alcohol + rhythm + exercise + daylight }
        /// What a dip heads-up looks at: all but caffeine. A cup wearing
        /// off only takes back its own lift, and withdrawal is a slow ache,
        /// not a dip.
        var forDip: Double { total - withdrawal - caffeine }
    }

    /// What lifts or weighs on energy only for a while and leaves the
    /// battery as it was: the sugar dip and drowsy spell of meals (each
    /// capped at one meal's worst when meals overlap), caffeine (and its
    /// absence for a daily drinker), alcohol, a workout's afterglow,
    /// daylight and the body clock.
    private static func passing(at date: Date, inputs: Inputs) -> Passing {
        var dip = 0.0, slump = 0.0
        for meal in inputs.meals where meal.date < date {
            dip += MealDigestionEngine.sugarDip(meal, at: date)
            slump += MealDigestionEngine.slump(meal, at: date, calorieTarget: inputs.calorieTarget)
        }
        return Passing(
            dip: -min(MealDigestionEngine.maxDip, dip),
            slump: -min(MealDigestionEngine.maxSlump, slump),
            caffeine: CaffeineEngine.lift(inputs.caffeine, at: date, habit: inputs.caffeineHabit),
            withdrawal: CaffeineEngine.withdrawal(inputs.caffeine, at: date, wake: inputs.wake, habit: inputs.caffeineHabit),
            alcohol: alcohol(at: date, inputs: inputs),
            rhythm: rhythm(at: date, inputs: inputs),
            exercise: afterglow(at: date, inputs: inputs),
            daylight: daylight(at: date, inputs: inputs)
        )
    }

    /// The lift after the latest rated light or moderate workout, fading
    /// over the hour after it. Hard sessions, and unrated ones such as a
    /// session still running, only cost.
    private static func afterglow(at date: Date, inputs: Inputs) -> Double {
        let finished = inputs.workouts.filter {
            $0.end < date && ($0.effort.map { $0 <= exerciseLiftMaxEffort } ?? false)
        }
        guard let latest = finished.max(by: { $0.end < $1.end }), let effort = latest.effort else { return 0 }
        let lightness = min(1, max(0, (exerciseLiftMaxEffort - effort) / (exerciseLiftMaxEffort - exerciseLiftLightestEffort)))
        let lift = exerciseLiftModerate + (exerciseLiftLight - exerciseLiftModerate) * lightness
        return lift * exp(-date.timeIntervalSince(latest.end) / exerciseLiftFade)
    }

    /// The body clock's pull at `date`, timed from waking and bedtime, and
    /// the grogginess after a nap, more after a longer one.
    static func rhythm(at date: Date, inputs: Inputs) -> Double {
        let sinceWake = date.timeIntervalSince(inputs.wake)
        guard sinceWake >= 0 else { return 0 }
        var value = -wakeGrogginess * exp(-sinceWake / grogginessFade)
        for nap in inputs.naps where nap.end <= date {
            let depth = min(1, nap.duration / 3600)
            value -= wakeGrogginess * depth * exp(-date.timeIntervalSince(nap.end) / grogginessFade)
        }
        value -= afternoonDip * bell(sinceWake, centre: afternoonDipCentre, halfWidth: afternoonDipHalfWidth)
        if let bedtime = inputs.bedtime {
            let untilBed = bedtime.timeIntervalSince(date)
            value += eveningLift * bell(untilBed, centre: eveningLiftBeforeBed, halfWidth: eveningLiftHalfWidth)
        }
        return value
    }

    private static func sleepDebtDrain(_ inputs: Inputs) -> Double {
        min(maxSleepDebtDrain, max(0, inputs.sleepDebtHours - sleepDebtFreeHours) * sleepDebtDrainPerHourOwed)
    }

    private static func illnessDrain(_ inputs: Inputs) -> Double {
        guard let illness = inputs.illness else { return 0 }
        return illness.signals.count >= 3 || illness.twoNights ? severeIllnessDrainPerHour : illnessDrainPerHour
    }

    /// Daylight's lift at `date`: each sample's minutes, fading over the
    /// hour after it ended.
    private static func daylight(at date: Date, inputs: Inputs) -> Double {
        let points = inputs.daylight.reduce(0) { total, sample in
            let since = date.timeIntervalSince(sample.date)
            guard since >= 0 else { return total }
            return total + sample.value / daylightMinutesPerPoint * exp(-since / daylightFade)
        }
        return min(maxDaylight, points)
    }

    /// Drowsiness from alcohol still on board plus a heavy evening's
    /// morning after.
    private static func alcohol(at date: Date, inputs: Inputs) -> Double {
        guard !inputs.alcohol.isEmpty else { return 0 }
        let onBoard = inputs.alcoholLevels?.at(date) ?? AlcoholEngine.grams(inputs.alcohol, at: date)
        return AlcoholEngine.drowsiness(grams: onBoard) + AlcoholEngine.hangover(inputs.alcohol, wake: inputs.wake, at: date)
    }

    /// A smooth hump: 1 at `centre`, 0 from `halfWidth` either side.
    private static func bell(_ x: Double, centre: Double, halfWidth: Double) -> Double {
        let distance = abs(x - centre)
        guard distance < halfWidth else { return 0 }
        return (1 + cos(distance / halfWidth * .pi)) / 2
    }

    private static func digesting(_ inputs: Inputs) -> Digesting? {
        let open = inputs.meals.filter { $0.date <= inputs.now && MealDigestionEngine.absorption($0).end > inputs.now }
        guard let until = open.map({ MealDigestionEngine.absorption($0).end }).max() else { return nil }
        let calories = open.reduce(0) { $0 + MealDigestionEngine.remainingCalories($1, after: inputs.now) }
        return Digesting(calories: Int(calories.rounded()), until: until)
    }

    // MARK: - Steps

    private static func changes(
        in window: Range<Date>,
        minutes: Double,
        bpm: Double?,
        battery: Double,
        inputs: Inputs
    ) -> [(Factor, Double)] {
        // Half-open: DateInterval.contains includes the end, which would
        // credit the step starting the moment the nap ends.
        if inputs.naps.contains(where: { $0.start <= window.lowerBound && window.lowerBound < $0.end }) {
            return [(.nap, napChargePerHour * minutes / 60)]
        }
        if let workout = inputs.workouts.first(where: { $0.start <= window.lowerBound && window.lowerBound < $0.end }) {
            let effort = workout.effort ?? bpm.flatMap { effortFromHeartRate($0, inputs: inputs) } ?? defaultEffort
            let base = trainingBase * min(1, max(0, effort - lightEffort))
            let perMinute = base + trainingScale * pow(min(10, max(1, effort)) / 10, 1.5)
            return [(.training, -perMinute * minutes)]
        }
        let midpoint = window.lowerBound.addingTimeInterval(minutes * 30).timeIntervalSince(inputs.wake) / 3600
        var result: [(Factor, Double)] = [(.awake, -awakeDrain(hoursAwake: midpoint, lateAfter: lateDrainStart(inputs)) * minutes / 60)]
        let debt = sleepDebtDrain(inputs)
        if debt > 0 { result.append((.sleepDebt, -debt * minutes / 60)) }
        let illness = illnessDrain(inputs)
        if illness > 0 { result.append((.illness, -illness * minutes / 60)) }
        let slot = StressEngine.key(window.lowerBound.addingTimeInterval(minutes * 30))
        // While fighting something off, a raised still heart rate is the
        // illness the drain above already charges, not stress on top.
        let fightingIllness = illness > 0
        switch inputs.stress[slot] {
        case .high:
            if !fightingIllness { result.append((.stress, -highStressPerHour * minutes / 60)) }
            return result
        case .raised:
            if !fightingIllness { result.append((.stress, -raisedStressPerHour * minutes / 60)) }
            return result
        case .rest:
            result.append((.rest, restChargePerHour * minutes / 60))
            return result
        case .calm, nil:
            break
        }
        if let bpm, let resting = inputs.restingHeartRate {
            let threshold = resting + strainReserveShare * max(0, inputs.maxHeartRate - resting)
            if bpm > threshold {
                let perMinute = min(maxStrainPerMinute, strainPerBeatMinute * (bpm - threshold))
                result.append((.strain, -perMinute * minutes))
            } else if bpm - resting <= calmBand {
                result.append((.rest, restChargePerHour * minutes / 60))
            }
        }
        return result
    }

    /// Effort 1–10 from where heart rate sits between resting and max.
    private static func effortFromHeartRate(_ bpm: Double, inputs: Inputs) -> Double? {
        guard let resting = inputs.restingHeartRate, inputs.maxHeartRate > resting else { return nil }
        let reserve = (bpm - resting) / (inputs.maxHeartRate - resting)
        return min(10, max(1, reserve * 10))
    }

    /// The newest reading at or before `date`, if recent enough. `cursor`
    /// walks forward with the steps, so the whole day reads each sample once.
    private static func latestHeartRate(_ samples: [HeartRateZoneEngine.Sample], cursor: inout Int, at date: Date) -> Double? {
        while cursor < samples.count, samples[cursor].date <= date { cursor += 1 }
        guard cursor > 0 else { return nil }
        let sample = samples[cursor - 1]
        return date.timeIntervalSince(sample.date) <= heartRateMaxAge ? sample.bpm : nil
    }

    private static func thirstPenalty(_ inputs: Inputs) -> Double {
        guard let share = inputs.waterShare else { return 0 }
        let hours = inputs.now.timeIntervalSince(inputs.wake) / 3600
        guard hours >= hydrationGraceHours else { return 0 }
        let expected = min(1, (hours - 1) / drinkingDayHours)
        return share < expected - hydrationShortfall ? hydrationPenalty : 0
    }

    private static func ordered(_ booked: [Factor: Double]) -> [Contribution] {
        booked
            .map { Contribution(factor: $0.key, points: Int($0.value.rounded())) }
            .filter { $0.points != 0 }
            .sorted { abs($0.points) == abs($1.points) ? $0.factor.rawValue < $1.factor.rawValue : abs($0.points) > abs($1.points) }
    }

    private static func clamp(_ value: Double) -> Double {
        min(100, max(0, value))
    }
}
