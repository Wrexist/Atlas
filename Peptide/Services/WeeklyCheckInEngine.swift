import Foundation

/// Builds the weekly check-in: weight trend, calorie and protein adherence,
/// training days and sleep for the last seven days against the seven
/// before, plus one rule-based suggestion for next week. Pure — the caller
/// passes everything in, including the calendar and the current time.
enum WeeklyCheckInEngine {
    /// Week-on-week movement smaller than this reads as standing still.
    static let stallThresholdKg = 0.2
    /// A day hits the calorie target within ±10% of it.
    static let calorieTolerance = 0.10
    /// A day hits the protein target at 90% of it or more.
    static let proteinFloor = 0.90
    /// Losing more than 1% of body weight a week costs muscle.
    static let fastLossFraction = 0.01
    /// Gaining more than 0.5% a week on a lean bulk is mostly fat.
    static let fastGainFraction = 0.005
    /// The size of every calorie nudge.
    static let adjustmentKcal = 150
    /// Below this, a share of days is too noisy to coach on.
    static let minimumLoggedDays = 3
    /// Week 0 ends with today, which nutrition leaves out while it's
    /// still being logged.
    static let daysBeforeToday = 6
    static let poorAdherence = 0.5
    static let sleepFloorHours = 7.0
    static let minimumWeighIns = 3
    /// Weigh-ins each averaged week needs before a stall is called.
    static let minimumStallWeighIns = 2
    /// Days of weigh-in history before the pace gives a verdict.
    static let minimumTrendDays = 14
    /// A week within this much of the planned change, or this share of
    /// it when larger, is on track: weekly averages wobble with water.
    static let paceToleranceKg = 0.15
    static let paceToleranceShare = 0.25

    /// The check-in is surfaced on Today at the turn of the week.
    static func isCheckInDay(_ now: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: now)
        return weekday == 1 || weekday == 2  // Sunday, Monday
    }

    /// Nil when nothing was logged in the last four weeks.
    /// `uncountedIntakeDays` and `uncountedWeighInDays` (`DayKey.compact`)
    /// are left out of the numbers, as `UncountedDaysEngine` decides.
    /// `targetsFollowEstimate` is true while the adaptive estimate moves
    /// the calorie target, so the check-in never adds a nudge of its own.
    static func build(
        weights: [WeightEntry],
        consumption: [DailyConsumption],
        targets: NutritionTargets?,
        goalRaw: String?,
        dietPhase: DietPhase? = nil,
        targetsAreCustom: Bool = false,
        targetsFollowEstimate: Bool = false,
        workoutDates: [Date],
        plannedWorkoutsPerWeek: Int?,
        sleepHours: [(date: Date, value: Double)],
        uncountedIntakeDays: Set<String> = [],
        uncountedWeighInDays: Set<String> = [],
        now: Date,
        calendar: Calendar
    ) -> WeeklyCheckIn? {
        let weeks = (0..<4).compactMap { week($0, before: now, calendar: calendar) }
        guard weeks.count == 4 else { return nil }

        let weights = weights.filter { !UncountedDaysEngine.contains(uncountedWeighInDays, $0.date, calendar: calendar) }
        let trend = WeightTrendEngine.points(weights, since: weeks[3].lowerBound, calendar: calendar)
        let counted = consumption.filter { !UncountedDaysEngine.contains(uncountedIntakeDays, $0.date, calendar: calendar) }
        let weight = weightSection(weights, trend: trend, weeks: weeks, calendar: calendar)
        var nutrition = nutritionSection(counted, targets: targets, weeks: weeks, now: now, calendar: calendar)
        nutrition?.uncountedDays = uncountedDays(uncountedIntakeDays, in: weeks[0], before: now, calendar: calendar)
        let training = trainingSection(workoutDates, planned: plannedWorkoutsPerWeek, weeks: weeks, calendar: calendar)
        let sleep = sleepSection(sleepHours, weeks: weeks)
        guard weight != nil || nutrition != nil || training != nil || sleep != nil else { return nil }

        let intent = dietPhase?.direction.intent ?? NutritionMath.GoalIntent(goalRaw: goalRaw)
        return WeeklyCheckIn(
            weight: weight,
            nutrition: nutrition,
            training: training,
            sleep: sleep,
            suggestion: suggestion(
                weight: weight,
                stalled: isStalled(weights, trend: trend, weeks: weeks, calendar: calendar),
                nutrition: nutrition,
                training: training,
                sleep: sleep,
                intent: intent,
                plannedFraction: dietPhase?.weeklyFraction ?? 0,
                targetsFollowEstimate: targetsFollowEstimate
            ),
            pace: pace(
                weight,
                phase: dietPhase,
                targetsAreCustom: targetsAreCustom,
                trendSettled: trendHasSettled(trend, now: now, calendar: calendar)
            )
        )
    }

    /// Seven whole days; week 0 ends with today.
    static func week(_ weeksBack: Int, before now: Date, calendar: Calendar) -> Range<Date>? {
        let today = calendar.startOfDay(for: now)
        guard
            let end = calendar.date(byAdding: .day, value: 1 - 7 * weeksBack, to: today),
            let start = calendar.date(byAdding: .day, value: -7, to: end)
        else { return nil }
        return start..<end
    }

    // MARK: - Weight

    /// `trend` is `WeightTrendEngine.points` seeded four weeks back, so
    /// the change is the same smoothed one shown everywhere else.
    static func weightSection(
        _ weights: [WeightEntry],
        trend: [WeeklyCheckIn.Point],
        weeks: [Range<Date>],
        calendar: Calendar
    ) -> WeeklyCheckIn.Weight? {
        let thisWeek = weights.filter { weeks[0].contains($0.date) }
        let lastWeek = weights.filter { weeks[1].contains($0.date) }
        let latest = (thisWeek + lastWeek).max { $0.date < $1.date }
        guard let current = average(thisWeek.map(\.kg)) ?? latest?.kg else { return nil }

        let fortnight = weeks[1].lowerBound..<weeks[0].upperBound
        return WeeklyCheckIn.Weight(
            currentKg: current,
            changeKgPerWeek: WeightTrendEngine.weeklyChange(
                trend, thisWeek: weeks[0], lastWeek: weeks[1], calendar: calendar
            ),
            weighInsThisWeek: thisWeek.count,
            trend: trend.filter { fortnight.contains($0.date) }
        )
    }

    /// True when the trend's weekly average has moved less than the
    /// threshold for two weeks running. A week with a single weigh-in is
    /// one day's water, not an average, so it can't show a stall.
    static func isStalled(
        _ weights: [WeightEntry],
        trend: [WeeklyCheckIn.Point],
        weeks: [Range<Date>],
        calendar: Calendar
    ) -> Bool {
        let averages = weeks.prefix(3).map { range -> Double? in
            weights.filter { range.contains($0.date) }.count >= minimumStallWeighIns
                ? WeightTrendEngine.average(trend, in: range, calendar: calendar)
                : nil
        }
        guard let now = averages[0], let last = averages[1], let before = averages[2] else { return false }
        return abs(now - last) < stallThresholdKg && abs(last - before) < stallThresholdKg
    }

    // MARK: - Pace

    /// Custom targets first, since they no longer follow the plan; then
    /// whether the week has enough weigh-ins to compare. No verdict while
    /// the trend is still settling from its first weigh-in.
    static func pace(
        _ weight: WeeklyCheckIn.Weight?,
        phase: DietPhase?,
        targetsAreCustom: Bool,
        trendSettled: Bool = true
    ) -> WeeklyCheckIn.Pace? {
        guard let phase, let weight else { return nil }
        if targetsAreCustom { return .customTargets }
        guard weight.weighInsThisWeek >= minimumWeighIns, let actual = weight.changeKgPerWeek else {
            return .weighInMore
        }
        guard trendSettled else { return nil }
        let planned = phase.weeklyChangeKg(atKg: weight.currentKg)
        return .measured(
            verdict(actualKg: actual, plannedKg: planned, direction: phase.direction),
            plannedKgPerWeek: planned
        )
    }

    /// True once the trend's first weigh-in is `minimumTrendDays` old.
    /// Before that the trend still lags its seed and understates the
    /// week's change, which would read as behind plan.
    static func trendHasSettled(_ trend: [WeeklyCheckIn.Point], now: Date, calendar: Calendar) -> Bool {
        guard let first = trend.first else { return false }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: first.date),
            to: calendar.startOfDay(for: now)
        ).day ?? 0
        return days >= minimumTrendDays
    }

    static func verdict(
        actualKg: Double,
        plannedKg: Double,
        direction: DietPhase.Direction
    ) -> WeeklyCheckIn.Pace.Verdict {
        let tolerance = max(paceToleranceKg, abs(plannedKg) * paceToleranceShare)
        let gap = actualKg - plannedKg
        guard abs(gap) > tolerance else { return .onTrack }
        switch direction {
        case .lose:     return gap < 0 ? .ahead : .behind
        case .gain:     return gap > 0 ? .ahead : .behind
        case .maintain: return .drifting
        }
    }

    // MARK: - Nutrition

    static func nutritionSection(
        _ consumption: [DailyConsumption],
        targets: NutritionTargets?,
        weeks: [Range<Date>],
        now: Date,
        calendar: Calendar
    ) -> WeeklyCheckIn.Nutrition? {
        let byDay = Dictionary(
            consumption.filter { $0.caloriesKcal > 0 }.map { (calendar.startOfDay(for: $0.date), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // Today is still being logged; a breakfast-only day would drag the
        // averages down and read as an off-target day.
        let today = calendar.startOfDay(for: now)
        let thisWeek = byDay.filter { weeks[0].contains($0.key) && $0.key < today }.map(\.value)
        let lastWeek = byDay.filter { weeks[1].contains($0.key) }.map(\.value)
        guard let kcal = average(thisWeek.map { Double($0.caloriesKcal) }),
              let protein = average(thisWeek.map { Double($0.proteinG) }) else { return nil }

        let targetKcal = targets.map(\.calories).flatMap { $0 > 0 ? $0 : nil }
        let targetProtein = targets.map(\.proteinG).flatMap { $0 > 0 ? $0 : nil }
        return WeeklyCheckIn.Nutrition(
            loggedDays: thisWeek.count,
            averageKcal: Int(kcal.rounded()),
            previousAverageKcal: average(lastWeek.map { Double($0.caloriesKcal) }).map { Int($0.rounded()) },
            targetKcal: targetKcal,
            kcalAdherence: targetKcal.map { target in
                share(of: thisWeek) { abs(Double($0.caloriesKcal - target)) <= Double(target) * calorieTolerance }
            },
            averageProteinG: Int(protein.rounded()),
            targetProteinG: targetProtein,
            proteinAdherence: targetProtein.map { target in
                share(of: thisWeek) { Double($0.proteinG) >= Double(target) * proteinFloor }
            }
        )
    }

    /// Days of `week` before today that `keys` leave out.
    static func uncountedDays(_ keys: Set<String>, in week: Range<Date>, before now: Date, calendar: Calendar) -> Int {
        let today = calendar.startOfDay(for: now)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.lowerBound) }
            .filter { $0 < today && UncountedDaysEngine.contains(keys, $0, calendar: calendar) }
            .count
    }

    // MARK: - Training

    static func trainingSection(
        _ workoutDates: [Date],
        planned: Int?,
        weeks: [Range<Date>],
        calendar: Calendar
    ) -> WeeklyCheckIn.Training? {
        let daysPerWeek = weeks.map { range in
            TrainingWeekEngine.trainedDays(dates: workoutDates, in: range, calendar: calendar)
        }
        let usual = Int((Double(daysPerWeek[1...].reduce(0, +)) / 3).rounded())
        var goal: Int?
        var goalSource: WeeklyCheckIn.Training.GoalSource?
        if let planned, planned > 0 {
            goal = planned
            goalSource = .planned
        } else if usual > 0 {
            goal = usual
            goalSource = .usual
        }
        guard goal != nil || daysPerWeek[0] > 0 || daysPerWeek[1] > 0 else { return nil }
        return WeeklyCheckIn.Training(
            days: daysPerWeek[0],
            previousDays: daysPerWeek[1],
            goal: goal,
            goalSource: goalSource
        )
    }

    // MARK: - Sleep

    static func sleepSection(
        _ series: [(date: Date, value: Double)],
        weeks: [Range<Date>]
    ) -> WeeklyCheckIn.Sleep? {
        let nights = series.filter { $0.value > 0 }
        guard let hours = average(nights.filter { weeks[0].contains($0.date) }.map(\.value)) else { return nil }
        return WeeklyCheckIn.Sleep(
            averageHours: hours,
            previousAverageHours: average(nights.filter { weeks[1].contains($0.date) }.map(\.value))
        )
    }

    // MARK: - Suggestion

    static func suggestion(
        weight: WeeklyCheckIn.Weight?,
        stalled: Bool,
        nutrition: WeeklyCheckIn.Nutrition?,
        training: WeeklyCheckIn.Training?,
        sleep: WeeklyCheckIn.Sleep?,
        intent: NutritionMath.GoalIntent,
        plannedFraction: Double,
        targetsFollowEstimate: Bool = false
    ) -> WeeklyCheckIn.Suggestion {
        let coachable = (nutrition?.loggedDays ?? 0) >= minimumLoggedDays
        // A calorie nudge means nothing until the current target is met.
        if coachable, let adherence = nutrition?.kcalAdherence, adherence < poorAdherence {
            return .hitCalorieTarget
        }
        if let weightAdvice = weightSuggestion(weight, stalled: stalled, intent: intent, plannedFraction: plannedFraction) {
            switch weightAdvice {
            // Too fast a change is a warning, not a nudge the target makes.
            case .losingFast, .gainingFast: return weightAdvice
            default: return targetsFollowEstimate ? .targetAdjustsItself : weightAdvice
            }
        }
        if coachable, let adherence = nutrition?.proteinAdherence, adherence < poorAdherence {
            return .prioritizeProtein
        }
        if let training, let goal = training.goal, training.days < goal {
            return .planWorkouts(goal: goal)
        }
        if let sleep, sleep.averageHours < sleepFloorHours {
            return .prioritizeSleep
        }
        let tracksWeight = weight != nil || intent == .deficit || intent == .surplus
        if tracksWeight, (weight?.weighInsThisWeek ?? 0) < minimumWeighIns {
            return .weighInMore
        }
        return .keepGoing
    }

    private static func weightSuggestion(
        _ weight: WeeklyCheckIn.Weight?,
        stalled: Bool,
        intent: NutritionMath.GoalIntent,
        plannedFraction: Double
    ) -> WeeklyCheckIn.Suggestion? {
        // A planned rate past the default limit isn't "fast" while on plan.
        let lossLimit = max(fastLossFraction, plannedFraction)
        let gainLimit = max(fastGainFraction, plannedFraction)
        // Fewer weigh-ins than the pace asks for are day-to-day water:
        // the suggestion falls through to asking for more of them.
        guard let weight, weight.weighInsThisWeek >= minimumWeighIns else { return nil }
        switch intent {
        case .deficit:
            if stalled { return .weightStalledEatLess(kcal: adjustmentKcal) }
            if let change = weight.changeKgPerWeek, change >= stallThresholdKg {
                return .gainingOnCut(kcal: adjustmentKcal)
            }
            if let change = weight.changeKgPerWeek, -change > weight.currentKg * lossLimit {
                return .losingFast(kcal: adjustmentKcal)
            }
        case .surplus:
            if stalled { return .weightStalledEatMore(kcal: adjustmentKcal) }
            if let change = weight.changeKgPerWeek, change <= -stallThresholdKg {
                return .losingOnBulk(kcal: adjustmentKcal)
            }
            if let change = weight.changeKgPerWeek, change > weight.currentKg * gainLimit {
                return .gainingFast(kcal: adjustmentKcal)
            }
        case .recomp, .maintenance:
            break
        }
        return nil
    }

    // MARK: - Helpers

    private static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private static func share<T>(of items: [T], where isHit: (T) -> Bool) -> Double {
        items.isEmpty ? 0 : Double(items.filter(isHit).count) / Double(items.count)
    }
}
