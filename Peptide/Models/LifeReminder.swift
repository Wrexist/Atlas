import Foundation

/// Something the user has to remember outside their habits: pick up a
/// parcel, change the bed sheets, pay the bills. A reminder rings at
/// `dueAt` and is ticked off; it never keeps a streak or adds to a score,
/// because a chore done late is still done.
///
/// Travels with the habits on `UserProfile`, so it syncs with them.
struct LifeReminder: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var title: String
    /// SF Symbol from `HabitIconCatalog`.
    var iconSymbol: String
    /// When it next rings or is due. Its clock time is kept across repeats.
    var dueAt: Date
    /// Nil for a one-off reminder.
    var repeatRule: LifeReminderRepeat?
    let createdAt: Date
    var updatedAt: Date
    /// When a repeating reminder was last ticked off.
    var lastDoneAt: Date?
    /// When a one-off reminder was ticked off; it leaves the list then.
    var completedAt: Date?
    /// The clock time, in minutes after midnight, a repeating reminder
    /// comes back at. Kept apart from `dueAt` so an "In 1 hour" snooze
    /// moves only this ring, not every later one. Nil on reminders saved
    /// before it was kept; they read the time off `dueAt`.
    var timeOfDay: Int?

    static let defaultIcon = "checkmark.circle.fill"

    init(
        id: UUID = UUID(),
        title: String,
        iconSymbol: String = LifeReminder.defaultIcon,
        dueAt: Date,
        repeatRule: LifeReminderRepeat? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastDoneAt: Date? = nil,
        completedAt: Date? = nil,
        timeOfDay: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.iconSymbol = iconSymbol
        self.dueAt = dueAt
        self.repeatRule = repeatRule
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastDoneAt = lastDoneAt
        self.completedAt = completedAt
        self.timeOfDay = timeOfDay
    }

    /// A one-off reminder that was ticked off. Repeating ones never finish.
    var isFinished: Bool { completedAt != nil }

    private enum CodingKeys: String, CodingKey {
        case id, title, iconSymbol, dueAt, repeatRule, createdAt, updatedAt, lastDoneAt, completedAt, timeOfDay
    }

    /// Every field past the identity tolerates a missing key, so a
    /// reminder written by a later build still reads here.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        iconSymbol = try container.decodeIfPresent(String.self, forKey: .iconSymbol) ?? Self.defaultIcon
        dueAt = try container.decode(Date.self, forKey: .dueAt)
        repeatRule = try? container.decodeIfPresent(LifeReminderRepeat.self, forKey: .repeatRule)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? dueAt
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        lastDoneAt = try container.decodeIfPresent(Date.self, forKey: .lastDoneAt)
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        timeOfDay = try container.decodeIfPresent(Int.self, forKey: .timeOfDay)
    }
}

/// How a reminder comes back after it is ticked off.
enum LifeReminderRepeat: Codable, Hashable, Sendable {
    /// N days after it was last done, so a late chore doesn't come back early.
    case everyDays(Int)
    case weekly(HabitWeekday)
    /// Day 1...28 of the month, or `LifeReminderRepeat.lastDayOfMonth`.
    case monthly(day: Int)

    /// Stands for the month's last day, whatever its length.
    static let lastDayOfMonth = 31

    /// "Every 14 days", "Every Monday", "Monthly on day 25".
    var displayName: String {
        switch self {
        case .everyDays(let days):
            return days == 1
                ? String(localized: "Every day")
                : String(localized: "Every \(days) days")
        case .weekly(let weekday):
            // The calendar's own name, lower-case where the language
            // writes it so mid-sentence ("Varje måndag").
            let name = Calendar.current.weekdaySymbols[weekday.rawValue - 1]
            return String(localized: "Every \(name)")
        case .monthly(let day):
            if day >= Self.lastDayOfMonth { return String(localized: "Monthly on the last day") }
            return String(localized: "Monthly on day \(day)")
        }
    }
}
