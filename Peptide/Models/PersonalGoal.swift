import Foundation

/// Something the user wants to work on in the time that is left over:
/// learn Spanish, read, finish a side project. Unlike a habit it has no
/// daily check and no streak. It has an amount to reach in a period, and
/// Winday nudges toward it when the day has room.
///
/// Travels with the habits on `UserProfile`, so it syncs with them.
struct PersonalGoal: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var title: String
    /// SF Symbol from `HabitIconCatalog`.
    var iconSymbol: String
    /// Why it matters, in the user's words. Shown on the card.
    var why: String
    var measure: GoalMeasure
    /// What to reach in one period: minutes, sessions or units.
    var target: Int
    /// Name of the unit when `measure` is `.amount` ("pages", "km").
    var unit: String
    var cadence: GoalCadence
    /// How much one quick log adds: the session length for minutes, 1 for
    /// sessions, the user's step for an amount.
    var step: Int
    /// How long a sitting takes, which decides whether a free moment fits.
    var sessionMinutes: Int
    var timeOfDay: GoalTimeOfDay
    /// The days it may be nudged on; empty means any day.
    var days: [HabitWeekday]
    var nudges: GoalNudgeLevel
    /// Leaves days with a work shift alone.
    var skipsWorkdays: Bool
    var priority: GoalPriority
    var startDate: Date?
    /// Only read for `.total` and for the end of a period-less goal.
    var deadline: Date?
    var isPaused: Bool
    let createdAt: Date
    var updatedAt: Date

    static let defaultIcon = "target"
    static let minimumTarget = 1
    static let maximumTarget = 9_999

    init(
        id: UUID = UUID(),
        title: String,
        iconSymbol: String = PersonalGoal.defaultIcon,
        why: String = "",
        measure: GoalMeasure = .minutes,
        target: Int = 90,
        unit: String = "",
        cadence: GoalCadence = .weekly,
        step: Int = 15,
        sessionMinutes: Int = 15,
        timeOfDay: GoalTimeOfDay = .any,
        days: [HabitWeekday] = [],
        nudges: GoalNudgeLevel = .normal,
        skipsWorkdays: Bool = false,
        priority: GoalPriority = .normal,
        startDate: Date? = nil,
        deadline: Date? = nil,
        isPaused: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.iconSymbol = iconSymbol
        self.why = why
        self.measure = measure
        self.target = target
        self.unit = unit
        self.cadence = cadence
        self.step = step
        self.sessionMinutes = sessionMinutes
        self.timeOfDay = timeOfDay
        self.days = days
        self.nudges = nudges
        self.skipsWorkdays = skipsWorkdays
        self.priority = priority
        self.startDate = startDate
        self.deadline = deadline
        self.isPaused = isPaused
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, iconSymbol, why, measure, target, unit, cadence, step, sessionMinutes
        case timeOfDay, days, nudges, skipsWorkdays, priority, startDate, deadline, isPaused
        case createdAt, updatedAt
    }

    /// Every field past the identity tolerates a missing or unknown value,
    /// so a goal written by a later build still reads here.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        iconSymbol = try container.decodeIfPresent(String.self, forKey: .iconSymbol) ?? Self.defaultIcon
        why = try container.decodeIfPresent(String.self, forKey: .why) ?? ""
        measure = (try? container.decodeIfPresent(GoalMeasure.self, forKey: .measure)) ?? .minutes
        target = try container.decodeIfPresent(Int.self, forKey: .target) ?? 90
        unit = try container.decodeIfPresent(String.self, forKey: .unit) ?? ""
        cadence = (try? container.decodeIfPresent(GoalCadence.self, forKey: .cadence)) ?? .weekly
        step = try container.decodeIfPresent(Int.self, forKey: .step) ?? 15
        sessionMinutes = try container.decodeIfPresent(Int.self, forKey: .sessionMinutes) ?? 15
        timeOfDay = (try? container.decodeIfPresent(GoalTimeOfDay.self, forKey: .timeOfDay)) ?? .any
        days = (try? container.decodeIfPresent([HabitWeekday].self, forKey: .days)) ?? []
        nudges = (try? container.decodeIfPresent(GoalNudgeLevel.self, forKey: .nudges)) ?? .normal
        skipsWorkdays = try container.decodeIfPresent(Bool.self, forKey: .skipsWorkdays) ?? false
        priority = (try? container.decodeIfPresent(GoalPriority.self, forKey: .priority)) ?? .normal
        startDate = try container.decodeIfPresent(Date.self, forKey: .startDate)
        deadline = try container.decodeIfPresent(Date.self, forKey: .deadline)
        isPaused = try container.decodeIfPresent(Bool.self, forKey: .isPaused) ?? false
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }
}

/// One logged piece of work toward a goal, in the goal's own measure.
struct PersonalGoalLog: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let goalId: UUID
    var date: Date
    var amount: Int

    init(id: UUID = UUID(), goalId: UUID, date: Date = Date(), amount: Int) {
        self.id = id
        self.goalId = goalId
        self.date = date
        self.amount = amount
    }
}

/// What a goal counts.
enum GoalMeasure: String, Codable, CaseIterable, Identifiable, Sendable {
    case minutes, sessions, amount
    var id: String { rawValue }
}

/// The span a goal's target is reached in.
enum GoalCadence: String, Codable, CaseIterable, Identifiable, Sendable {
    case daily, weekly, monthly
    /// One target for the whole stretch from the start to the deadline.
    case total
    var id: String { rawValue }
}

/// The part of the day a goal is nudged in.
enum GoalTimeOfDay: String, Codable, CaseIterable, Identifiable, Sendable {
    case any, morning, afternoon, evening
    var id: String { rawValue }

    /// The clock span, in minutes after midnight.
    var span: Range<Int> {
        switch self {
        case .any:       return 0..<(24 * 60)
        case .morning:   return (6 * 60)..<(12 * 60)
        case .afternoon: return (12 * 60)..<(17 * 60)
        case .evening:   return (17 * 60)..<(22 * 60 + 30)
        }
    }
}

/// How often Winday may nudge toward a goal.
enum GoalNudgeLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    /// Every other day, and only while the goal is behind.
    case rarely
    /// At most once a day.
    case normal
    /// Up to twice a day.
    case often
    var id: String { rawValue }
}

enum GoalPriority: String, Codable, CaseIterable, Identifiable, Sendable {
    case low, normal, high
    var id: String { rawValue }

    /// Higher goes first.
    var weight: Int {
        switch self {
        case .low:    return 0
        case .normal: return 1
        case .high:   return 2
        }
    }
}
