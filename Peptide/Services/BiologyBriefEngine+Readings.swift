import Foundation

/// The rest of what the Biology tab shows from Apple Health, so Ask Atlas
/// can answer "why was my recovery low?" with last night's vitals, sleep,
/// heart, movement and training load in hand rather than the Biological Age signals alone.
extension BiologyBriefEngine {

    struct Readings: Sendable {
        var vitals: NightlyVitalsEngine.Summary?
        var sleep: SleepInsightsEngine.Insights?
        var daylight: DaylightEngine.Summary?
        var heart: HeartFitnessEngine.Summary?
        var movement: MovementEngine.Summary?
        var trainingLoad: TrainingLoadEngine.Summary?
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
        return lines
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
        if sleep.sleepDebt >= 3600 { parts.append("sleep debt \(hoursAndMinutes(sleep.sleepDebt)) over the last 7 nights") }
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
