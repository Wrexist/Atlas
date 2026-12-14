import Foundation

/// What the user keeps for the long run, so Ask Atlas can answer "is my
/// ferritin okay with this much training?": the latest lab value per
/// marker against its general reference range, the latest waist, and
/// where today sits in the training period and the diet phase. Each line
/// is left out when there is nothing to say.
extension BiologyBriefEngine {

    struct LongTerm: Sendable {
        var labs: [LabValue] = []
        /// Picks the reference range on sex-specific panels.
        var sex: BiologicalSex = .unspecified
        /// The latest waist reading from Health, in cm.
        var waist: BodyCurveEngine.Reading?
        var program: ProgramPlan?
        var dietPhase: DietPhase?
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
        return lines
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
