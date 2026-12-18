import Foundation

/// The week's plan from the weekly check-in, WOOP style: one process goal
/// (the wish), the inner obstacle most likely to get in its way, and the
/// if-then plan picked for it. One per ISO week, keyed by `weekKey`.
struct WeeklyIntention: Codable, Equatable, Identifiable, Sendable {
    /// A process goal counted in days or sessions, never an outcome.
    struct Wish: Codable, Equatable, Hashable, Sendable {
        enum Kind: String, Codable, CaseIterable, Sendable {
            case sessions, protein, bedtime, steps
        }

        var kind: Kind
        /// Sessions, days or nights in the week.
        var count: Int
        /// `.bedtime` only: minutes after the evening's midnight.
        var bedtimeMinute: Int?
        /// `.steps` only: the day's step goal.
        var stepGoal: Int?
    }

    /// The inner obstacle the user picked: what is in them, not around them.
    enum Obstacle: String, Codable, CaseIterable, Identifiable, Sendable {
        case tooTired, notInMood, phoneScrolling, lowEnergyOrMood

        var id: String { rawValue }

        var title: String {
            switch self {
            case .tooTired: String(localized: "Too tired to start")
            case .notInMood: String(localized: "Not in the mood")
            case .phoneScrolling: String(localized: "Phone scrolling")
            case .lowEnergyOrMood: String(localized: "Low energy or mood")
            }
        }
    }

    /// How the week went, the user's own word, asked at the next check-in.
    enum Outcome: String, Codable, CaseIterable, Identifiable, Sendable {
        case yes, partly, no

        var id: String { rawValue }

        var title: String {
            switch self {
            case .yes: String(localized: "Yes")
            case .partly: String(localized: "Partly")
            case .no: String(localized: "No")
            }
        }
    }

    let id: UUID
    /// ISO week, such as "2026-W51": `WeeklyIntentionEngine.weekKey`.
    let weekKey: String
    /// Monday 00:00 of that week.
    var weekStart: Date
    var wish: Wish
    var obstacle: Obstacle
    /// Which of `WeeklyIntentionEngine.ifThens(for:obstacle:)` was picked.
    var planIndex: Int
    var setAt: Date
    /// Nil until the next check-in asks; plans saved before it have none.
    var outcome: Outcome?

    init(
        id: UUID = UUID(),
        weekKey: String,
        weekStart: Date,
        wish: Wish,
        obstacle: Obstacle,
        planIndex: Int,
        setAt: Date = .now,
        outcome: Outcome? = nil
    ) {
        self.id = id
        self.weekKey = weekKey
        self.weekStart = weekStart
        self.wish = wish
        self.obstacle = obstacle
        self.planIndex = planIndex
        self.setAt = setAt
        self.outcome = outcome
    }
}
