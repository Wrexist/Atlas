import Foundation

/// What the user keeps for the long run, so Ask Atlas can answer "is my
/// ferritin okay with this much training?": the latest lab value per
/// marker against its general reference range, the latest waist, where
/// today sits in the training period and the diet phase, and whether the
/// week is working: day scores, habits, the week's plan, weight change and
/// the top lift. Each line is left out when there is nothing to say.
extension BiologyBriefEngine {

    struct LongTerm: Sendable {
        var labs: [LabValue] = []
        /// Picks the reference range on sex-specific panels.
        var sex: BiologicalSex = .unspecified
        /// The latest waist reading from Health, in cm.
        var waist: BodyCurveEngine.Reading?
        var program: ProgramPlan?
        var dietPhase: DietPhase?
        var thisWeek: WeeklyBehaviorEngine.Facts?
        /// The display name of `thisWeek`'s top lift.
        var topLiftName: String?
    }

    static func longTermLines(_ longTerm: LongTerm, unit: MeasurementUnit, now: Date, calendar: Calendar) -> [String] {
        var lines = labLines(longTerm.labs, sex: longTerm.sex, calendar: calendar)
        if let waist = longTerm.waist {
            lines.append(waistLine(waist, unit: unit, calendar: calendar))
        }
        if let line = longTerm.program.flatMap({ programLine($0, now: now, calendar: calendar) }) {
            lines.append(line)
        }
        if let phase = longTerm.dietPhase {
            lines.append(dietPhaseLine(phase))
        }
        if let week = longTerm.thisWeek {
            lines += behaviorLines(week, liftName: longTerm.topLiftName, unit: unit)
        }
        return lines
    }

    /// "Is it working?" for the week so far, one short line per fact.
    static func behaviorLines(_ week: WeeklyBehaviorEngine.Facts, liftName: String?, unit: MeasurementUnit) -> [String] {
        var lines: [String] = []
        if let score = week.dayScore {
            let days = score.closedDays == 1 ? "1 closed day" : "\(score.closedDays) closed days"
            var line = "Day score this week (0-100, how much of the user's own daily plan they did): average \(score.average) over \(days)"
            if let previous = score.previousAverage {
                line += "; last week \(previous)"
            }
            lines.append(line + ".")
        }
        if let habits = week.habitsDone {
            lines.append("Habits this week: \(Int((habits * 100).rounded()))% of due habit days done.")
        }
        if let plan = week.plan {
            lines.append(planLine(plan))
        }
        if let change = week.weightChangeKg {
            lines.append(weightChangeLine(change, unit: unit))
        }
        if let lift = week.topLift {
            lines.append(liftLine(lift, name: liftName, unit: unit))
        }
        return lines
    }

    private static func planLine(_ plan: WeeklyBehaviorEngine.Plan) -> String {
        let goal = switch plan.kind {
        case .sessions: "\(plan.target) training sessions"
        case .protein: "protein target reached on \(plan.target) days"
        case .bedtime: "in bed by the planned time on \(plan.target) nights"
        case .steps: "step goal reached on \(plan.target) days"
        }
        guard let done = plan.done else { return "This week's plan (the user's own goal): \(goal)." }
        let progress = done >= plan.target ? "goal reached" : "\(done) of \(plan.target) so far"
        return "This week's plan (the user's own goal): \(goal); \(progress)."
    }

    private static func weightChangeLine(_ kg: Double, unit: MeasurementUnit) -> String {
        let amount = (unit.weightForDisplay(abs(kg)) * 10).rounded() / 10
        guard amount > 0 else { return "Weight: last 7 days' average unchanged from the 7 days before." }
        let way = kg > 0 ? "higher" : "lower"
        return "Weight: last 7 days' average \(labNumber(amount)) \(unit.weightSuffix) \(way) than the 7 days before."
    }

    private static func liftLine(_ lift: WeeklyBehaviorEngine.Lift, name: String?, unit: MeasurementUnit) -> String {
        let latest = (unit.weightForDisplay(lift.latestKg) * 10).rounded() / 10
        let change = (unit.weightForDisplay(lift.changeKg) * 10).rounded() / 10
        let sign = change > 0 ? "+" : ""
        let lifted = name.map { "\($0), " } ?? ""
        return "Most-trained lift, last \(WeeklyBehaviorEngine.liftWeeks) weeks: \(lifted)estimated 1-rep max \(labNumber(latest)) \(unit.weightSuffix), \(sign)\(labNumber(change)) \(unit.weightSuffix) since the first of those workouts."
    }

    /// The newest draw of each marker, in the Labs list's order, with the
    /// draw before it so a question about change has an answer.
    static func labLines(_ labs: [LabValue], sex: BiologicalSex, calendar: Calendar) -> [String] {
        let byPanel = Dictionary(grouping: labs.filter { $0.panel != .other }, by: \.panel)
        let rows = LabPanel.allCases.compactMap { panel -> String? in
            let draws = (byPanel[panel] ?? []).sorted { $0.date > $1.date }
            guard let latest = draws.first else { return nil }
            return labLine(latest, previous: draws.dropFirst().first, range: panel.typicalRange(for: sex), calendar: calendar)
        }
        guard !rows.isEmpty else { return [] }
        return ["Lab results, latest per marker (general adult reference ranges; the user's own lab's ranges may differ):"]
            + rows.map { "- " + $0 }
    }

    /// Where `value` sits against `range`, worded for the model.
    static func labFlag(_ value: Double, range: ClosedRange<Double>) -> String {
        if value > range.upperBound { return "HIGH, above range" }
        if value < range.lowerBound { return "LOW, below range" }
        return "within range"
    }

    private static func labLine(_ value: LabValue, previous: LabValue?, range: ClosedRange<Double>?, calendar: Calendar) -> String {
        let unit = value.panel.canonicalUnit
        let format = dayFormat(calendar)
        var line = "\(value.panel.displayName): \(labNumber(value.value)) \(unit) on \(value.date.formatted(format))"
        if let range {
            line += " (reference \(labNumber(range.lowerBound))–\(labNumber(range.upperBound)) \(unit)), " + labFlag(value.value, range: range)
        } else {
            line += " (no general reference range)"
        }
        if let previous {
            line += "; previous \(labNumber(previous.value)) \(unit) on \(previous.date.formatted(format))"
        }
        return line
    }

    private static func waistLine(_ waist: BodyCurveEngine.Reading, unit: MeasurementUnit, calendar: Calendar) -> String {
        let value = Biomarker.waist.displayValue(waist.value, for: unit)
        let symbol = unit == .imperial ? "in" : "cm"
        return "Waist: \(labNumber((value * 10).rounded() / 10)) \(symbol) on \(waist.date.formatted(dayFormat(calendar)))."
    }

    /// Only while the period runs: before day 1 or after the last day
    /// there is no day to be on.
    static func programLine(_ plan: ProgramPlan, now: Date, calendar: Calendar) -> String? {
        guard case .running(let day, let length) = ProgramDayEngine.status(of: plan, on: now, calendar: calendar) else { return nil }
        return "Training period: day \(day) of \(length)."
    }

    static func dietPhaseLine(_ phase: DietPhase) -> String {
        let rate = labNumber(Double(phase.weeklyBasisPoints) / 100)
        switch phase.direction {
        case .lose:     return "Diet phase: losing weight, planned \(rate)% of body weight a week."
        case .maintain: return "Diet phase: maintaining weight."
        case .gain:     return "Diet phase: gaining weight, planned \(rate)% of body weight a week."
        }
    }

    /// Up to two decimals, no grouping, in English whatever the device's
    /// locale: the brief is English for the model.
    private static func labNumber(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }
}
