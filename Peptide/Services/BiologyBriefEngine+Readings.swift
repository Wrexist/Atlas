import Foundation

/// The rest of what the Biology tab shows from Apple Health, so Ask Atlas
/// can answer "why was my recovery low?" with last night's vitals, sleep,
/// heart, movement, training load, late-meal nights and recovery patterns in hand rather than the Biological Age signals alone.
extension BiologyBriefEngine {

    struct Readings: Sendable {
        var vitals: NightlyVitalsEngine.Summary?
        var sleep: SleepInsightsEngine.Insights?
        var daylight: DaylightEngine.Summary?
        var heart: HeartFitnessEngine.Summary?
        var movement: MovementEngine.Summary?
        var trainingLoad: TrainingLoadEngine.Summary?
        /// Stress while still: the last two weeks and today so far.
        var stressTrend: StressTrendEngine.Summary?
        var stressToday: StressEngine.Day?
        var lateMeal: LateMealSleepEngine.Result?
        var recoveryPatterns: RecoveryDriversEngine.Result?
        /// What the rest of the app plans for today, so an answer about
        /// recovery knows about the shift, the workout and the food.
        var today: Today?
        /// Labs, waist, training period and diet phase.
        var longTerm = LongTerm()
    }

    /// Today as the Now card, the workout and Meals see it.
    struct Today: Sendable {
        var isTrainingDay: Bool
        var lighterDay: LighterDayEngine.Reason?
        var readiness: ReadinessEngine.Assessment
        var shift: WorkSchedule.Shift?
        var caloriesEaten: Int
        var calorieTarget: Int?
        var proteinEatenG: Int
        var proteinTargetG: Int?
        var supplements: [String] = []
        /// Why the user paused their routine, when a pause covers today.
        var pause: RoutinePause.Reason?
    }

    static func readingLines(_ readings: Readings, unit: MeasurementUnit) -> [String] {
        var lines: [String] = []
        if let vitals = readings.vitals, !vitals.vitals.isEmpty {
            let night = vitals.isLastNight ? "last night" : "the night before last"
            lines.append("Overnight vitals, \(night), against the user's own normal range from up to 28 earlier nights:")
            lines += vitals.vitals.map { "- " + vitalLine($0, unit: unit) }
        }
        if let sleep = readings.sleep {
            lines.append(sleepLine(sleep, daylight: readings.daylight))
        } else if let daylight = readings.daylight {
            lines.append(daylightLine(daylight))
        }
        if let heart = readings.heart, !heart.isEmpty {
            lines.append(heartLine(heart))
        }
        if let movement = readings.movement {
            lines.append(movementLine(movement))
        }
        if let trainingLoad = readings.trainingLoad {
            lines.append(trainingLoadLine(trainingLoad))
        }
        lines += stressLines(trend: readings.stressTrend, today: readings.stressToday)
        if let line = readings.lateMeal.flatMap(lateMealLine) {
            lines.append(line)
        }
        if let line = readings.recoveryPatterns.flatMap(recoveryPatternsLine) {
            lines.append(line)
        }
        if let today = readings.today {
            lines += todayLines(today)
        }
        return lines
    }

    static func todayLines(_ today: Today) -> [String] {
        var plan = today.isTrainingDay ? "Today: a training day" : "Today: a rest day"
        if today.isTrainingDay, let lighter = today.lighterDay {
            plan += ", planned short and light (\(lighterReason(lighter)))"
        }
        var lines = [plan + "."]
        if let pause = today.pause {
            lines.append("The user paused their routine today (\(pauseReason(pause))): training and reminders are on hold, so don't push them.")
        }
        if today.readiness.reason != .noData {
            lines.append("Workout readiness from HRV, resting heart rate, sleep and vitals: \(today.readiness.level.rawValue) (\(readinessReason(today.readiness.reason))).")
        }
        if let shift = today.shift {
            let overnight = shift.end <= shift.start ? " (ends the next morning)" : ""
            lines.append("Work today: shift \(clock(shift.start))–\(clock(shift.end))\(overnight).")
        }
        if let target = today.calorieTarget {
            var food = "Eaten so far today: \(today.caloriesEaten) of \(target) kcal"
            if let protein = today.proteinTargetG {
                food += ", protein \(today.proteinEatenG) of \(protein) g"
            }
            lines.append(food + ".")
        }
        if !today.supplements.isEmpty {
            lines.append("Supplements on the user's list: \(today.supplements.joined(separator: ", ")).")
        }
        return lines
    }

    private static func pauseReason(_ reason: RoutinePause.Reason) -> String {
        switch reason {
        case .sick:    "sick"
        case .travel:  "travelling"
        case .timeOff: "time off"
        case .injured: "injured"
        }
    }

    private static func lighterReason(_ reason: LighterDayEngine.Reason) -> String {
        switch reason {
        case .lateShift:   "late shift yesterday"
        case .shortSleep:  "short night"
        case .lowRecovery: "low recovery"
        case .lowEnergy:   "low energy in today's check-in"
        case .highStress:  "felt stressed most of the last days and the watch measured high stress"
        case .illness:     "resting heart rate, wrist temperature or breathing rate up together overnight"
        case .illnessRest: "resting heart rate, wrist temperature or breathing rate up together two nights in a row; rest or a walk suggested"
        }
    }

    private static func readinessReason(_ reason: ReadinessEngine.Reason) -> String {
        switch reason {
        case .hrvBelowBaseline:              "HRV below baseline"
        case .restingHeartRateAboveBaseline: "resting heart rate above baseline"
        case .shortSleep:                    "short sleep"
        case .vitalsOutsideRange:            "several vitals outside range"
        case .hrvAboveBaseline:              "HRV above baseline"
        case .typical:                       "typical"
        case .noData:                        "no data"
        }
    }

    /// 24-hour clock in English, whatever the device's locale: the brief
    /// is English for the model.
    private static func clock(_ minute: Int) -> String {
        let wrapped = ((minute % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", wrapped / 60, wrapped % 60)
    }

    private static func vitalLine(_ vital: NightlyVitalsEngine.Vital, unit: MeasurementUnit) -> String {
        let value = VitalFormat.value(vital, unit: unit)
        switch vital.status {
        case .calibrating(let nights):
            return "\(vital.metric.name): \(value) (still calibrating, \(nights) earlier nights)"
        case .typical, .high, .low:
            let verdict = vital.status == .typical ? "within range" : vital.status == .high ? "above range" : "below range"
            let range = vital.range.map { " (normal " + VitalFormat.range($0, of: vital, unit: unit) + ")" } ?? ""
            return "\(vital.metric.name): \(value)\(range), \(verdict)"
        }
    }

    private static func sleepLine(_ sleep: SleepInsightsEngine.Insights, daylight: DaylightEngine.Summary?) -> String {
        var parts = [
            "average asleep \(hoursAndMinutes(sleep.averageAsleep)) over \(sleep.nightCount) nights",
            "efficiency \(Int((sleep.efficiency * 100).rounded()))%",
            "latest night's sleep score \(sleep.latestScore)/100",
        ]
        if let regularity = sleep.regularity { parts.append("sleep regularity index \(regularity)/100") }
        if let debt = sleep.sleepDebt, debt >= 3600 { parts.append("sleep debt \(hoursAndMinutes(debt)) over the last 7 nights") }
        var line = "Sleep: " + parts.joined(separator: ", ") + "."
        if let daylight { line += " " + daylightLine(daylight) }
        return line
    }

    private static func daylightLine(_ daylight: DaylightEngine.Summary) -> String {
        var line = "Time in daylight so far today: \(Int(daylight.today.rounded())) min"
        if let average = daylight.weekAverage { line += ", 7-day average \(Int(average.rounded())) min" }
        return line + "."
    }

    private static func heartLine(_ heart: HeartFitnessEngine.Summary) -> String {
        var parts: [String] = []
        if let fitness = heart.cardioFitness {
            var part = "VO2 max \(oneDecimal(fitness.latest))"
            if let change = fitness.change, let since = fitness.changeSince {
                part += " (\(signed(change)) over \(daysBetween(since, fitness.date)) days)"
            }
            if let share = fitness.betterThan { part += ", better than \(share)% of the same age and sex" }
            parts.append(part)
        }
        if let recovery = heart.recovery {
            parts.append("heart rate drops \(Int(recovery.typicalDrop.rounded())) bpm in the first minute after workouts (typical of \(recovery.workouts))")
        }
        if let walking = heart.walking {
            var part = "walking heart rate \(Int(walking.recent.rounded())) bpm"
            if let change = walking.change { part += " (last 7 days, \(signed(change)) vs the weeks before)" }
            parts.append(part)
        }
        return "Heart and fitness: " + parts.joined(separator: "; ") + "."
    }

    private static func movementLine(_ movement: MovementEngine.Summary) -> String {
        var line = "Movement (Apple Watch Activity), last \(movement.week.count) days: exercise goal met on \(movement.activeDays) of \(movement.daysWithData) days with data"
        if let average = movement.averageExercise {
            line += ", average \(Int(average.rounded())) exercise minutes a day on finished days"
        }
        if let today = movement.today {
            line += "; today \(Int(today.exerciseMinutes)) of \(Int(today.exerciseGoal)) exercise minutes, stood \(Int(today.standHours)) of \(Int(today.standGoal)) hours"
        }
        return line + "."
    }

    /// Stress is the app's own estimate, so the model is told how it's
    /// made and not to call it a diagnosis.
    static func stressLines(trend: StressTrendEngine.Summary?, today: StressEngine.Day?) -> [String] {
        var lines: [String] = []
        let method = "Stress (0–100, the app's estimate from heart rate and HRV while sitting still, against the user's own normal; 25 rest, 50 calm, 75 raised, above is high; not a diagnosis)"
        if let today, today.hasData, let average = today.average {
            var line = "\(method) today so far: average \(average)"
            if let current = today.current { line += ", latest \(current.level) (\(current.zone.rawValue))" }
            let high = today.minutes[.high] ?? 0
            if high > 0 { line += ", \(high) min high" }
            lines.append(line + ".")
        }
        if let trend {
            let days = trend.days.map { String($0.average) }.joined(separator: ", ")
            var line = "\(today?.hasData == true ? "Stress" : method), daily average, oldest first: \(days); average \(trend.average)"
            for comparison in trend.comparisons {
                line += "; \(stressFactorText(comparison))"
            }
            lines.append(line + ". Differences are associations in the user's data, not causes.")
        }
        return lines
    }

    private static func stressFactorText(_ comparison: StressTrendEngine.Comparison) -> String {
        switch comparison.factor {
        case .work: "workdays \(comparison.with) vs days off \(comparison.without)"
        case .sleep: "after 7 h sleep or more \(comparison.with) vs after shorter nights \(comparison.without)"
        case .training: "training days \(comparison.with) vs rest days \(comparison.without)"
        }
    }

    private static func trainingLoadLine(_ load: TrainingLoadEngine.Summary) -> String {
        let weeks = load.weeks.map { String(Int($0.load.rounded())) }.joined(separator: ", ")
        var line = "Training load (workout minutes × effort 1–10), weekly, oldest first, last is this week so far: \(weeks)"
        if let usual = load.usual { line += "; usual week \(Int(usual.rounded()))" }
        if load.noRatedEfforts {
            line += "; no workout has an effort rating, so each counts as a moderate 5"
        } else if load.estimatedEfforts > 0 {
            line += "; workouts without an effort rating, counted at the user's average effort: \(load.estimatedEfforts)"
        }
        return line + "."
    }

    /// Nil while still learning: too few nights to say anything.
    private static func lateMealLine(_ result: LateMealSleepEngine.Result) -> String? {
        let prefix = "Late meals and sleep (a personal pattern, not causation), last \(LateMealSleepEngine.windowDays) days: nights whose last logged meal came under 3 h before sleep onset vs nights with an earlier last meal"
        switch result {
        case .found(let finding):
            let late: String
            let other: String
            switch finding.metric {
            case .efficiency:
                late = "\(Int(finding.lateMedian.rounded()))%"
                other = "\(Int(finding.otherMedian.rounded()))%"
            case .asleep:
                late = hoursAndMinutes(finding.lateMedian)
                other = hoursAndMinutes(finding.otherMedian)
            }
            let metric = finding.metric == .efficiency ? "sleep efficiency" : "time asleep"
            return prefix + ": median \(metric) \(late) after late meals vs \(other) otherwise (\(finding.lateNights) vs \(finding.otherNights) nights)."
        case .noClearDifference(let lateNights, let otherNights):
            return prefix + ": no clear difference in sleep efficiency or time asleep (\(lateNights) vs \(otherNights) nights)."
        case .learning:
            return nil
        }
    }

    /// Nil while still learning: too few nights on either side to compare.
    private static func recoveryPatternsLine(_ result: RecoveryDriversEngine.Result) -> String? {
        let prefix = "Recovery patterns (personal associations, not causation), last \(RecoveryDriversEngine.windowNights) nights: overnight HRV on nights with each habit vs nights without, as a share of the user's \(RecoveryDriversEngine.baselineNights)-day median HRV"
        switch result {
        case .patterns(let effects, let baseline):
            let parts = effects.map { effect in
                "\(patternName(effect.factor)) \(signedPercent(effect.percent)) (\(signed(effect.deltaMs)) ms; \(effect.withNights) vs \(effect.withoutNights) nights)"
            }
            return prefix + " of \(Int(baseline.rounded())) ms: " + parts.joined(separator: "; ") + "."
        case .noClearPattern(let baseline, let compared):
            let names = compared.map(patternName).joined(separator: "; ")
            var line = prefix + " of \(Int(baseline.rounded())) ms: none of these differed by \(Int(RecoveryDriversEngine.meaningfulPercent))% or more: \(names)."
            if compared.count < RecoveryDriversEngine.Factor.allCases.count {
                line += " Other habits have too few nights to compare yet."
            }
            return line
        case .learning:
            return nil
        }
    }

    private static func patternName(_ factor: RecoveryDriversEngine.Factor) -> String {
        switch factor {
        case .lateMeal: "after a last meal under 3 h before sleep"
        case .hardTraining: "after a hard training day (top third of the user's training days, vs rest days)"
        case .shortSleep: "after a night \(Int(RecoveryDriversEngine.shortSleepMargin / 60)) min or more shorter than the user's median"
        case .lateWorkout: "after a workout ending under \(Int(RecoveryDriversEngine.lateWorkoutGap / 3600)) h before sleep"
        case .lateHome: "after getting home from a work shift at \(RecoveryDriversEngine.lateHomeMinute / 60):00 or later (per the user's work hours)"
        }
    }

    private static func signedPercent(_ value: Double) -> String {
        (value >= 0 ? "+" : "−") + "\(Int(abs(value).rounded()))%"
    }

    private static func daysBetween(_ start: Date, _ end: Date) -> Int {
        max(1, Int((end.timeIntervalSince(start) / 86_400).rounded()))
    }

    private static func hoursAndMinutes(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    private static func oneDecimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    private static func signed(_ value: Double) -> String {
        (value >= 0 ? "+" : "−") + oneDecimal(abs(value))
    }
}
