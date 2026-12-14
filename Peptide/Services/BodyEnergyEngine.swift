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
        /// Heart rate held well above resting outside a workout: walking,
        /// stairs, stress, caffeine. Health can't tell them apart.
        case strain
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
        /// Local time decides the early-afternoon dip.
        var calendar: Calendar = .current
    }

    struct Reading: Equatable, Sendable {
        let date: Date
        let value: Double
    }

    struct Day: Equatable, Sendable {
        let wake: Date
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
        /// Calories still being taken up, and until when.
        let digesting: Digesting?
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
    // Calibrated so a quiet 16-hour day costs about 35 points, an hour at
    // effort 7 about 20, and a calm afternoon slows the drain to near
    // flat. Consumer "body battery" scores land in the same ranges.

    static let step: TimeInterval = 5 * 60
    /// Points per hour for simply being awake.
    static let awakeDrainPerHour = 2.2
    /// Workout drain per minute is `trainingBase + trainingScale * (effort/10)^1.5`.
    static let trainingBase = 0.05
    static let trainingScale = 0.5
    /// A workout with neither a rating nor heart rate counts as this effort.
    static let defaultEffort = 5.0
    /// Heart rate this far over resting, outside a workout, starts to cost.
    static let strainThreshold = 15.0
    /// Extra points per minute for each beat over the strain threshold.
    static let strainPerBeatMinute = 0.004
    static let maxStrainPerMinute = 0.25
    /// Heart rate within this of resting counts as calm rest.
    static let calmBand = 6.0
    static let restChargePerHour = 3.0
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
        return day(Inputs(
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
            bedtime: at(16.5)
        ))
    }

    static func day(_ given: Inputs) -> Day {
        var inputs = given
        inputs.meals = given.meals.filter(MealDigestionEngine.isFood)
        let start = clamp(inputs.startEnergy)
        var battery = start
        var booked: [Factor: Double] = [:]
        var hungerDebt = 0.0
        var curve = [Reading(date: inputs.wake, value: start)]
        let heartRate = inputs.heartRate.sorted { $0.date < $1.date }
        var cursor = 0

        var time = inputs.wake
        while time < inputs.now {
            let end = min(time.addingTimeInterval(step), inputs.now)
            let minutes = end.timeIntervalSince(time) / 60
            let bpm = latestHeartRate(heartRate, cursor: &cursor, at: end)
            var stepChanges = changes(in: time..<end, minutes: minutes, bpm: bpm, battery: battery, inputs: inputs)
            stepChanges += foodChanges(in: time..<end, hungerDebt: hungerDebt, inputs: inputs)
            for (factor, delta) in stepChanges {
                let applied = clamp(battery + delta) - battery
                battery += applied
                booked[factor, default: 0] += applied
                if factor == .hunger { hungerDebt -= applied }
                if factor == .food { hungerDebt = max(0, hungerDebt - applied) }
            }
            curve.append(Reading(date: end, value: clamp(battery + passing(at: end, inputs: inputs).total)))
            time = end
        }

        let passingNow = passing(at: inputs.now, inputs: inputs)
        if passingNow.dip != 0 { booked[.sugar] = passingNow.dip }
        if passingNow.slump != 0 { booked[.meal] = passingNow.slump }
        let thirst = thirstPenalty(inputs)
        if thirst > 0 { booked[.hydration] = -thirst }
        let now = clamp(battery + passingNow.total - thirst)
        if let last = curve.indices.last { curve[last] = Reading(date: curve[last].date, value: now) }

        return Day(
            wake: inputs.wake,
            start: Int(start.rounded()),
            now: Int(now.rounded()),
            curve: curve,
            factors: ordered(booked),
            forecast: forecast(from: battery - thirst, hungerDebt: hungerDebt, inputs: inputs),
            digesting: digesting(inputs)
        )
    }

    /// Energy carried into the forecast: a meal's sugar dip and drowsy
    /// spell pass, so they are left out; food still being taken up gives
    /// back what hunger took, and the rest of the day costs the awake
    /// drain. Hunger to come isn't counted: the user will likely eat.
    static func forecast(from battery: Double, hungerDebt: Double, inputs: Inputs) -> Reading? {
        guard let bedtime = inputs.bedtime, bedtime > inputs.now else { return nil }
        let hours = bedtime.timeIntervalSince(inputs.now) / 3600
        let pending = inputs.meals.reduce(0) { $0 + MealDigestionEngine.remainingCalories($1, after: inputs.now) }
        let refuel = min(hungerDebt, pending / caloriesPerPoint)
        return Reading(date: bedtime, value: clamp(battery + refuel - hours * awakeDrainPerHour))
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

    /// The parts of today's meals that pass on their own: the sugar dip
    /// and the drowsy spell, in points taken (negative). Overlapping meals
    /// stack only up to one meal's worst.
    private static func passing(at date: Date, inputs: Inputs) -> (dip: Double, slump: Double, total: Double) {
        var dip = 0.0, slump = 0.0
        for meal in inputs.meals where meal.date < date {
            dip += MealDigestionEngine.sugarDip(meal, at: date)
            slump += MealDigestionEngine.slump(meal, at: date, calorieTarget: inputs.calorieTarget, calendar: inputs.calendar)
        }
        dip = -min(MealDigestionEngine.maxDip, dip)
        slump = -min(MealDigestionEngine.maxSlump, slump)
        return (dip, slump, dip + slump)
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
            let perMinute = trainingBase + trainingScale * pow(min(10, max(1, effort)) / 10, 1.5)
            return [(.training, -perMinute * minutes)]
        }
        var result: [(Factor, Double)] = [(.awake, -awakeDrainPerHour * minutes / 60)]
        if let bpm, let resting = inputs.restingHeartRate {
            let over = bpm - resting
            if over > strainThreshold {
                let perMinute = min(maxStrainPerMinute, strainPerBeatMinute * (over - strainThreshold))
                result.append((.strain, -perMinute * minutes))
            } else if over <= calmBand {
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
