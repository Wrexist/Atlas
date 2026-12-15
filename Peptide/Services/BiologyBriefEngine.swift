import Foundation

/// The Biology summary Ask Atlas attaches, with the user's consent: the
/// estimate, its trend, and each signal's reading, reference and pull.
/// Signals are worded with the same presentation the drivers card uses,
/// so the model reads what the user sees, in the user's language and units.
/// The last two weeks of the health journal ride along, with each day's
/// mood from the daily check-in, or from Apple Health's State of Mind on
/// days Atlas has none, so the chat can connect how the user felt to what
/// the signals did.
enum BiologyBriefEngine {

    static let journalDays = 14
    /// Long notes are cut so one entry can't crowd out the rest.
    static let journalNoteLimit = 280

    static func brief(
        _ resolved: BioAgeStateResolver.Resolved,
        unit: MeasurementUnit,
        journal: [HealthJournalEntry] = [],
        outcomes: [OutcomeEntry] = [],
        healthMoods: [HealthMood] = [],
        readings: Readings = .init(),
        now: Date = .now,
        calendar: Calendar = .current
    ) -> String {
        var lines = [headline(resolved)]
        if let trend = trendLine(resolved.trend, calendar: calendar) {
            lines.append(trend)
        }
        let drivers = signals(resolved)
        if !drivers.isEmpty {
            lines.append("Signals (30-day readings; years each adds + or removes −):")
            lines += drivers.map { "- " + driverLine($0, unit: unit) }
        }
        let present = Set(drivers.map(\.kind))
        let missing = BiologicalAgeEngine.Driver.Kind.allCases.filter { !present.contains($0) }
        if !missing.isEmpty {
            lines.append("Not available: " + missing.map(\.displayName).joined(separator: ", ") + ".")
        }
        lines += readingLines(readings, unit: unit)
        lines += longTermLines(readings.longTerm, unit: unit, now: now, calendar: calendar)
        let recent = recentJournal(journal: journal, outcomes: outcomes, now: now, calendar: calendar)
            .map { (day: $0.day, line: journalLine($0, calendar: calendar)) }
        let fromHealth = recentHealthDays(journal: journal, outcomes: outcomes, healthMoods: healthMoods, now: now, calendar: calendar)
            .map { (day: $0.date, line: healthLine($0, calendar: calendar)) }
        let days = (recent + fromHealth).sorted { $0.day < $1.day }
        if !days.isEmpty {
            lines.append("Health journal (mood 1–5 from the daily check-in, or from Apple Health's State of Mind where marked; notes in the user's own words):")
            lines += days.map { $0.line }
        }
        return lines.joined(separator: "\n")
    }

    /// The journal days the brief carries: noted days and check-in days
    /// from the last `journalDays`, oldest first. The Biology card gates
    /// "Find patterns" on this too, so it never offers an empty journal.
    static func recentJournal(
        journal: [HealthJournalEntry],
        outcomes: [OutcomeEntry],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [HealthJournalEntry] {
        HealthJournalEntry.withCheckInMoods(journal, outcomes: outcomes, addingCheckInDays: true, calendar: calendar)
            .filter { now.timeIntervalSince($0.day) < Double(journalDays) * 86_400 }
            .sorted { $0.day < $1.day }
    }

    /// Days in the same window that only Apple Health's State of Mind
    /// covers: a day with an Atlas entry or check-in keeps Atlas's mood.
    static func recentHealthDays(
        journal: [HealthJournalEntry],
        outcomes: [OutcomeEntry],
        healthMoods: [HealthMood],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [StateOfMindEngine.Day] {
        let atlas = HealthJournalEntry.withCheckInMoods(journal, outcomes: outcomes, addingCheckInDays: true, calendar: calendar)
        return StateOfMindEngine.healthFilledDays(atlas: atlas, health: healthMoods, calendar: calendar)
            .filter { now.timeIntervalSince($0.date) < Double(journalDays) * 86_400 }
    }

    private static func healthLine(_ day: StateOfMindEngine.Day, calendar: Calendar) -> String {
        var line = "- \(day.date.formatted(dayFormat(calendar))): mood \(day.mood.rawValue)/5 from Apple Health State of Mind"
        if !day.labels.isEmpty {
            line += " (" + day.labels.joined(separator: ", ") + ")"
        }
        return line
    }

    private static func journalLine(_ entry: HealthJournalEntry, calendar: Calendar) -> String {
        let day = entry.day.formatted(dayFormat(calendar))
        var line = "- \(day): mood \(entry.mood.rawValue)/5"
        if !entry.note.isEmpty {
            line += " — \"" + String(entry.note.prefix(journalNoteLimit)) + "\""
        }
        return line
    }

    private static func headline(_ resolved: BioAgeStateResolver.Resolved) -> String {
        let age = resolved.chronologicalAge
        switch resolved.state {
        case .unlocked(let estimate):
            let confidence = Int((estimate.confidence * 100).rounded())
            return "Biological Age: \(BioAgeFormat.age(estimate.biologicalAge)), chronological age \(age), confidence \(confidence)%."
        case .building(let days, let requiredDays?):
            return "No Biological Age yet: \(min(days, requiredDays)) of \(requiredDays) days needed for a first estimate. Chronological age \(age)."
        case .building(let days, nil):
            return "No Biological Age yet: more signals are needed for a first estimate (\(days) days of heart and sleep data so far). Chronological age \(age)."
        case .locked, .needsAge:
            return "No Biological Age available."
        }
    }

    /// Oldest and newest weekly points, so "how has it moved" has an answer.
    private static func trendLine(_ trend: [BiologicalAgeEngine.TrendPoint], calendar: Calendar) -> String? {
        guard trend.count > 1, let first = trend.first, let last = trend.last else { return nil }
        let format = dayFormat(calendar)
        return "Trend: \(BioAgeFormat.age(first.biologicalAge)) on \(first.date.formatted(format)), "
            + "\(BioAgeFormat.age(last.biologicalAge)) on \(last.date.formatted(format))."
    }

    /// yyyy-MM-dd in the user's zone: points sit at local midnight, which
    /// the default GMT style would print as the day before east of UTC.
    static func dayFormat(_ calendar: Calendar) -> Date.ISO8601FormatStyle {
        Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day()
    }

    /// The estimate's drivers once unlocked; while building, the same
    /// signals scored from the inputs, so the chat can still say what's
    /// there and what's missing.
    private static func signals(_ resolved: BioAgeStateResolver.Resolved) -> [BiologicalAgeEngine.Driver] {
        if case .unlocked(let estimate) = resolved.state { return estimate.drivers }
        return resolved.inputs.map(BiologicalAgeEngine.drivers(for:)) ?? []
    }

    private static func driverLine(_ driver: BiologicalAgeEngine.Driver, unit: MeasurementUnit) -> String {
        var line = driver.kind.displayName
        if let value = driver.value {
            line += ": " + driver.kind.formattedValue(value, unit: unit)
        }
        if let reference = driver.reference {
            line += " (" + driver.kind.formattedReference(reference, unit: unit) + ")"
        }
        return line + " → " + BioAgeFormat.years(driver.deltaYears)
    }
}
