import Foundation

/// Which Today sections have finished their job for the day, and what
/// one line says about it, so a finished section can shrink to a quiet
/// row. Reads only state Today already computes: the check-in, the
/// day's sessions, steps against the goal, the checklist with its
/// supplements, and the habits due. Doses never shrink: a dose list
/// stays as it is.
enum TodayDoneEngine {
    /// `UserDefaults` key for the "Shrink finished sections" switch in
    /// Edit Today. Absent reads as on.
    static let enabledKey = "atlas.today.collapseDone.v1"

    /// A finished section's result, worded by the row that shows it.
    enum Done: Equatable, Sendable {
        case checkIn(energy: Int, mood: Int)
        case training(sessions: Int, minutes: Int)
        case steps(steps: Int, goal: Int)
        case checklist(done: Int, total: Int)
        case habits(done: Int, total: Int)
    }

    struct Input: Equatable, Sendable {
        var checkIn: OutcomeEntry?
        var sessions = 0
        var trainingMinutes = 0
        /// A gym workout only Health has (Watch, another app).
        var trainedInHealth = false
        /// Nil without Health step data.
        var steps: Double?
        var stepGoal = 0
        /// The checklist as the card shows it, rows covered by other
        /// cards already left out.
        var checklist: TodayChecklistEngine.State?
        var supplementsTaken = 0
        var supplementsTotal = 0
        var habitsDue = 0
        var habitsDone = 0
    }

    /// Nil while `section` still has something to do, has no goal to
    /// finish, or is one that never shrinks.
    static func done(_ section: TodaySection, in input: Input) -> Done? {
        switch section {
        case .wellness: checkIn(input)
        case .movement: training(input)
        case .steps: steps(input)
        case .checklist: checklist(input)
        case .habits: habits(input)
        case .atAGlance, .coaching, .overview, .weeklyRecap, .momentum, .explore, .timeline, .healthMonitor, .doses: nil
        }
    }

    private static func checkIn(_ input: Input) -> Done? {
        input.checkIn.map { .checkIn(energy: $0.energy, mood: $0.mood) }
    }

    /// A finished session, in Atlas or only in Health. A rest day isn't
    /// shrunk: the card is what says the rest is planned.
    private static func training(_ input: Input) -> Done? {
        guard input.sessions > 0 || input.trainedInHealth else { return nil }
        return .training(sessions: input.sessions, minutes: input.trainingMinutes)
    }

    private static func steps(_ input: Input) -> Done? {
        guard let steps = input.steps, StepGoalEngine.isMet(steps: steps, goal: input.stepGoal) else { return nil }
        return .steps(steps: Int(steps), goal: input.stepGoal)
    }

    /// Every row the card shows, supplements included, is done. A water
    /// goal of zero never fills, so the card stays open.
    private static func checklist(_ input: Input) -> Done? {
        guard let state = input.checklist else { return nil }
        let total = state.items.count + input.supplementsTotal
        let done = state.completedCount + input.supplementsTaken
        guard total > 0, done >= total else { return nil }
        return .checklist(done: done, total: total)
    }

    private static func habits(_ input: Input) -> Done? {
        guard input.habitsDue > 0, input.habitsDone >= input.habitsDue else { return nil }
        return .habits(done: input.habitsDone, total: input.habitsDue)
    }

    /// The sections the user opened again by tapping their row. Holds
    /// for the day it was tapped on and empties on the next, so a new
    /// day starts with every finished section shrunk.
    struct Expansion: Equatable, Sendable {
        private(set) var day: Date?
        private(set) var sections: Set<TodaySection> = []

        func isExpanded(_ section: TodaySection, now: Date, calendar: Calendar) -> Bool {
            guard let day, calendar.isDate(day, inSameDayAs: now) else { return false }
            return sections.contains(section)
        }

        mutating func expand(_ section: TodaySection, now: Date, calendar: Calendar) {
            if let day, calendar.isDate(day, inSameDayAs: now) {
                sections.insert(section)
            } else {
                day = calendar.startOfDay(for: now)
                sections = [section]
            }
        }
    }
}
