import Foundation

/// One day of the wins journal: the wins the user added, the evening's
/// "one good thing", what felt best after a workout, and the day's result
/// from the close. A day only exists
/// once the user wrote something into it, so a skipped close or prompt
/// leaves no record.
struct WinsDay: Codable, Equatable, Identifiable, Sendable {
    struct AddedWin: Codable, Equatable, Identifiable, Sendable {
        let id: UUID
        var text: String
        let addedAt: Date

        init(id: UUID = UUID(), text: String, addedAt: Date = .now) {
            self.id = id
            self.text = text
            self.addedAt = addedAt
        }
    }

    /// The answer to "What felt best?" on the workout recap.
    enum Savor: String, Codable, CaseIterable, Identifiable, Sendable {
        case strength, pump, focus, energy, finishing

        var id: String { rawValue }

        var title: String {
            switch self {
            case .strength: String(localized: "Strength")
            case .pump: String(localized: "Pump")
            case .focus: String(localized: "Focus")
            case .energy: String(localized: "Energy")
            case .finishing: String(localized: "Finishing it")
            }
        }
    }

    let id: UUID
    /// Start of the day the record is about.
    var day: Date
    /// The day as the calendar named it where it was written; matched on
    /// this, as `HealthJournalEntry` is, so a time-zone change finds it.
    let dayKey: String
    var added: [AddedWin] = []
    var oneGoodThing: String?
    var savors: [Savor] = []
    /// Set when the day was closed with a score.
    var dayResult: DayResult?
    /// The comeback points this day's close earned, once.
    var comebackPoints: Int?

    init(id: UUID = UUID(), day: Date, calendar: Calendar = .current) {
        self.id = id
        self.day = day
        self.dayKey = HealthJournalEntry.dayKey(for: day, calendar: calendar)
    }

    /// Nothing left in it: the store drops such a day.
    var isEmpty: Bool {
        added.isEmpty && (oneGoodThing ?? "").isEmpty && savors.isEmpty && dayResult == nil && comebackPoints == nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, day, dayKey, added, oneGoodThing, savors, dayResult, comebackPoints
    }

    /// Missing-key tolerant, so a day written by a newer build still reads;
    /// keys it doesn't know, such as an older build's `closedAt`, are
    /// ignored.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        day = try c.decode(Date.self, forKey: .day)
        dayKey = try c.decodeIfPresent(String.self, forKey: .dayKey)
            ?? HealthJournalEntry.dayKey(for: day, calendar: .current)
        added = try c.decodeIfPresent([AddedWin].self, forKey: .added) ?? []
        oneGoodThing = try c.decodeIfPresent(String.self, forKey: .oneGoodThing)
        savors = (try? c.decodeIfPresent([Savor].self, forKey: .savors)) ?? []
        // A result a newer build can't be read by this one drops alone.
        dayResult = try? c.decodeIfPresent(DayResult.self, forKey: .dayResult)
        comebackPoints = try? c.decodeIfPresent(Int.self, forKey: .comebackPoints)
    }
}
