import Foundation

/// One day in the health journal: how the user felt, and in their own
/// words why. Kept beside the Health data it explains, so Ask Atlas can
/// connect "slept badly, stressful week" to a dip in HRV.
struct HealthJournalEntry: Codable, Equatable, Identifiable, Sendable {
    enum Mood: Int, Codable, CaseIterable, Comparable, Sendable {
        case awful = 1, low, okay, good, great

        static func < (lhs: Mood, rhs: Mood) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    let id: UUID
    /// Start of the day the entry is about. One entry per day.
    var day: Date
    /// That day as the calendar named it where it was written
    /// ("2025-10-9"). Entries are matched on this, not on `day`: after a
    /// time-zone change the stored midnight is another instant, and an
    /// instant match would lose today's entry and write a second one.
    let dayKey: String
    var mood: Mood
    var note: String
    /// Up to two `Feeling` words named in the day's check-in, by raw
    /// value. Nil when none were named, and on entries written before.
    var feelings: [String]?

    init(
        id: UUID = UUID(),
        day: Date,
        mood: Mood,
        note: String = "",
        feelings: [String]? = nil,
        calendar: Calendar = .current
    ) {
        self.id = id
        self.day = day
        self.dayKey = Self.dayKey(for: day, calendar: calendar)
        self.mood = mood
        self.note = note
        self.feelings = feelings
    }

    /// Year, month and day of `date` in `calendar`, zone-independent once
    /// written.
    static func dayKey(for date: Date, calendar: Calendar) -> String {
        DayKey.unpadded(date, calendar: calendar)
    }

    private enum CodingKeys: String, CodingKey {
        case id, day, dayKey, mood, note, feelings
    }

    /// Entries written before `dayKey` existed take it from `day` in the
    /// current calendar, which is how they were matched until now.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        day = try container.decode(Date.self, forKey: .day)
        dayKey = try container.decodeIfPresent(String.self, forKey: .dayKey)
            ?? Self.dayKey(for: day, calendar: .current)
        mood = try container.decode(Mood.self, forKey: .mood)
        note = try container.decode(String.self, forKey: .note)
        feelings = try container.decodeIfPresent([String].self, forKey: .feelings)
    }
}

extension HealthJournalEntry.Mood {
    /// A daily check-in's 1–5 mood rating; out-of-range values are clamped.
    init(checkInScore score: Int) {
        self = Self(rawValue: min(5, max(1, score))) ?? .okay
    }
}

extension HealthJournalEntry {
    /// Journal days with each day's mood read from that day's check-in,
    /// the one place a day's mood is kept. A journal entry's own mood
    /// stands only on days without a check-in (entries written before the
    /// two were joined). With `addingCheckInDays`, days that have a
    /// check-in but no journal entry join with an empty note. Newest first.
    static func withCheckInMoods(
        _ entries: [HealthJournalEntry],
        outcomes: [OutcomeEntry],
        addingCheckInDays: Bool,
        calendar: Calendar = .current
    ) -> [HealthJournalEntry] {
        var moodByDay: [String: Mood] = [:]
        for outcome in outcomes {
            moodByDay[dayKey(for: outcome.date, calendar: calendar)] = Mood(checkInScore: outcome.mood)
        }
        var merged = entries.map { original -> HealthJournalEntry in
            var entry = original
            if let mood = moodByDay[entry.dayKey] { entry.mood = mood }
            return entry
        }
        if addingCheckInDays {
            let journalDays = Set(entries.map(\.dayKey))
            for outcome in outcomes where !journalDays.contains(dayKey(for: outcome.date, calendar: calendar)) {
                merged.append(HealthJournalEntry(
                    id: outcome.id,
                    day: calendar.startOfDay(for: outcome.date),
                    mood: Mood(checkInScore: outcome.mood),
                    calendar: calendar
                ))
            }
        }
        return merged.sorted { $0.day > $1.day }
    }
}
