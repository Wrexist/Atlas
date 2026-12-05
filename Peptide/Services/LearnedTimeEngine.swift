import Foundation

/// Whether a learned weigh-in, meal or workout time may replace the time
/// the user set. A small move is taken without asking; a big one waits
/// for the user to take it on, so a reminder never jumps an hour on its
/// own. A kind the user turned down keeps their time.
enum LearnedTimeEngine {
    /// A move this big or bigger asks first.
    static let askMinutes = 45

    enum Decision: Equatable {
        case use, ask, keep
    }

    /// A learned time waiting for the user's answer.
    struct Suggestion: Equatable, Identifiable {
        let kind: DailyReminderKind
        /// The user's own time, minutes after midnight.
        let planned: Int
        /// The learned time furthest from it.
        let learned: Int
        /// Whether `learned` is the workday time rather than the day-off one.
        let workday: Bool

        var id: String { kind.rawValue }
    }

    static func decision(learned: Int, planned: Int, kind: DailyReminderKind, schedule: WorkSchedule) -> Decision {
        if schedule.ignoredTimes.contains(kind.rawValue) { return .keep }
        if schedule.acceptedTimes.contains(kind.rawValue) || distance(learned, planned) < askMinutes { return .use }
        return .ask
    }

    /// Minutes between two clock times, the short way round midnight.
    static func distance(_ lhs: Int, _ rhs: Int) -> Int {
        let gap = abs(lhs - rhs) % (24 * 60)
        return min(gap, 24 * 60 - gap)
    }

    /// The kinds whose learned time would move the user's own by
    /// `askMinutes` or more and that they haven't answered yet.
    static func suggestions(schedule: WorkSchedule, reminders: DailyReminderSettings) -> [Suggestion] {
        guard schedule.learns, let learned = schedule.learned else { return [] }
        return DailyReminderKind.allCases.compactMap { kind in
            guard schedule.planning(kind == .workout ? .training : .reminders) != nil else { return nil }
            let slot = reminders.slot(kind)
            let planned = slot.hour * 60 + slot.minute
            let waiting = [(learned.workdayTimes[kind.rawValue], true), (learned.dayOffTimes[kind.rawValue], false)]
                .compactMap { pair in pair.0.map { (minute: $0, workday: pair.1) } }
                .filter { decision(learned: $0.minute, planned: planned, kind: kind, schedule: schedule) == .ask }
            guard let furthest = waiting.max(by: { distance($0.minute, planned) < distance($1.minute, planned) }) else { return nil }
            return Suggestion(kind: kind, planned: planned, learned: furthest.minute, workday: furthest.workday)
        }
    }
}
