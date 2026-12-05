import Foundation

/// Folds Apple Health's State of Mind into the health journal, so a mood
/// logged on the Watch doesn't have to be logged again in Atlas. Merged
/// at read time only: nothing is written to Health or to the journal.
/// A day the user already answered in Atlas keeps Atlas's mood; Health
/// only fills the gaps.
enum StateOfMindEngine {

    enum Source: Equatable, Sendable {
        case atlas
        case health
    }

    struct Day: Equatable, Sendable {
        /// Start of the calendar day.
        let date: Date
        let mood: HealthJournalEntry.Mood
        /// Health's feeling names; empty for an Atlas day.
        let labels: [String]
        let source: Source
    }

    /// How far back Health is read for the journal.
    static let windowDays = 28

    /// Upper bounds on Apple's −1…1 valence for each journal step.
    static let awfulCeiling = -0.6
    static let lowCeiling = -0.2
    static let okayBelow = 0.2
    static let goodBelow = 0.6

    static func mood(valence: Double) -> HealthJournalEntry.Mood {
        if valence <= awfulCeiling { return .awful }
        if valence <= lowCeiling { return .low }
        if valence < okayBelow { return .okay }
        if valence < goodBelow { return .good }
        return .great
    }

    /// Every day either source knows, keyed by start of day. `atlas` is
    /// the journal with its check-in moods already applied.
    static func days(atlas: [HealthJournalEntry], health: [HealthMood], calendar: Calendar) -> [Date: Day] {
        var result: [Date: Day] = [:]
        for day in healthFilledDays(atlas: atlas, health: health, calendar: calendar) {
            result[day.date] = day
        }
        for entry in atlas {
            let date = calendar.startOfDay(for: entry.day)
            result[date] = Day(date: date, mood: entry.mood, labels: [], source: .atlas)
        }
        return result
    }

    /// Days only Health has a mood for, oldest first.
    static func healthFilledDays(atlas: [HealthJournalEntry], health: [HealthMood], calendar: Calendar) -> [Day] {
        let answered = Set(atlas.map(\.dayKey))
        let byDay = Dictionary(grouping: health) { calendar.startOfDay(for: $0.date) }
        return byDay.compactMap { entry -> Day? in
            guard !answered.contains(HealthJournalEntry.dayKey(for: entry.key, calendar: calendar)) else { return nil }
            return day(date: entry.key, moods: entry.value)
        }
        .sorted { $0.date < $1.date }
    }

    /// The day's own mood when one was logged, the newest if several;
    /// otherwise the mean of its momentary feelings.
    private static func day(date: Date, moods: [HealthMood]) -> Day? {
        let ordered = moods.sorted { $0.date < $1.date }
        if let daily = ordered.last(where: { $0.kind == .daily }) {
            return Day(date: date, mood: mood(valence: daily.valence), labels: daily.labels, source: .health)
        }
        guard !ordered.isEmpty else { return nil }
        let mean = ordered.reduce(0) { $0 + $1.valence } / Double(ordered.count)
        var labels: [String] = []
        for label in ordered.flatMap(\.labels) where !labels.contains(label) {
            labels.append(label)
        }
        return Day(date: date, mood: mood(valence: mean), labels: labels, source: .health)
    }
}
