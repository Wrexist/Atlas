import Foundation

/// The morning line after a day that didn't go to plan, in Neff's three
/// parts: say plainly what happened, that it happens to everyone, and the
/// smallest next step. Only the next morning, once the day is over and
/// nothing can still be done about it; never after a day let go on
/// purpose, which needs no comfort. Also the short-sleep morning line,
/// which names low mood after a short night as physiology.
///
/// Pure: the caller reads yesterday from the store and hands it in.
enum SelfCompassionEngine {

    /// What yesterday held, as the app already knows it.
    struct Yesterday: Equatable, Sendable {
        /// A workout was on the plan: last night's close picked one, or it
        /// was one of the user's training weekdays.
        var workoutPlanned = false
        /// A session in Atlas, a gym workout in Health, or a run or ride.
        var workoutDone = false
        /// Planned as rest, or let go with "Not today".
        var plannedRest = false
        /// A habit let go with "Not today".
        var habitLetGo = false
        var proteinEatenG = 0
        var proteinTargetG: Int?
        var mealsLogged = 0
    }

    enum Trigger: Equatable, Sendable {
        case workout, protein
    }

    /// The morning, from waking to noon. Past noon the day has its own
    /// plan to get on with.
    static let morningHours = 5..<12
    /// Protein below this share of the target is clearly short.
    static let proteinShortShare = 0.7
    /// Fewer meals than this is a day not logged, not a day under target.
    static let minimumMealsLogged = 2

    /// Holds the day key ("2026-12-16") the line was put away on.
    static let dismissedDayKey = "com.peptidesai.app.selfCompassion.dismissedDay"

    static func isMorning(hour: Int) -> Bool {
        morningHours.contains(hour)
    }

    /// The line to show this morning, if any. Once put away it stays away
    /// for the rest of the day.
    static func trigger(yesterday: Yesterday, now: Date, calendar: Calendar, dismissedDay: String?) -> Trigger? {
        guard isMorning(hour: calendar.component(.hour, from: now)),
              dismissedDay != DayKey.dashed(now, calendar: calendar),
              !yesterday.plannedRest, !yesterday.habitLetGo
        else { return nil }
        if yesterday.workoutPlanned, !yesterday.workoutDone { return .workout }
        if proteinClearlyShort(yesterday) { return .protein }
        return nil
    }

    static func proteinClearlyShort(_ yesterday: Yesterday) -> Bool {
        guard let target = yesterday.proteinTargetG, target > 0,
              yesterday.mealsLogged >= minimumMealsLogged
        else { return false }
        return Double(yesterday.proteinEatenG) < Double(target) * proteinShortShare
    }

    static func message(for trigger: Trigger) -> CoachingMessageEngine.CoachingMessage {
        switch trigger {
        case .workout:
            CoachingMessageEngine.CoachingMessage(
                icon: "leaf.fill",
                eyebrow: String(localized: "COACHING"),
                title: String(localized: "Yesterday's session didn't happen."),
                body: String(localized: "That happens in every training block. Smallest next step: today's plan as written, or a 10-minute walk."),
                tone: .neutral,
                kind: .selfCompassion
            )
        case .protein:
            CoachingMessageEngine.CoachingMessage(
                icon: "leaf.fill",
                eyebrow: String(localized: "COACHING"),
                title: String(localized: "Yesterday's protein came in under target."),
                body: String(localized: "That happens to everyone who tracks food. Smallest next step: protein with your next meal."),
                tone: .neutral,
                kind: .selfCompassion
            )
        }
    }

    /// The morning after a short night: low mood is the night's, not the
    /// user's. Keeps the short-sleep advice to go easy.
    static func shortSleepMessage(isRestDay: Bool) -> CoachingMessageEngine.CoachingMessage {
        CoachingMessageEngine.CoachingMessage(
            icon: "bed.double.fill",
            eyebrow: String(localized: "COACHING"),
            title: String(localized: "Short sleep can flatten mood."),
            body: isRestDay
                ? String(localized: "That's physiology, not you. Rest day today.")
                : String(localized: "That's physiology, not you. Cap intensity today."),
            tone: .cautionary,
            kind: .sleepMood
        )
    }
}
