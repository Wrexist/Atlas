import Foundation

/// Whether a learned weigh-in, meal, workout or habit time may replace
/// the time the user set. A small move is taken without asking; a big one waits
/// for the user to take it on, so a reminder never jumps an hour on its
/// own. Each answer covers one kind on one day type, so taking a workday
/// time never also moves the day-off reminder. A time the user turned
/// down keeps theirs.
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
        /// The learned time.
        let learned: Int
        /// Whether `learned` is the workday time rather than the day-off one.
        let workday: Bool

        var id: String { LearnedTimeEngine.key(kind, workday: workday) }
    }

    /// How an answer for `kind` on workdays or days off is stored.
    static func key(_ kind: DailyReminderKind, workday: Bool) -> String {
        "\(kind.rawValue).\(workday ? "workday" : "dayOff")"
    }

    /// How an answer for one habit on workdays or days off is stored.
    /// Its own prefix, so it never collides with a `DailyReminderKind`
    /// key already saved in `acceptedTimes` or `ignoredTimes`.
    static func key(habit id: UUID, workday: Bool) -> String {
        "habit.\(id.uuidString).\(workday ? "workday" : "dayOff")"
    }

    static func decision(learned: Int, planned: Int, kind: DailyReminderKind, workday: Bool, schedule: WorkSchedule) -> Decision {
        decision(learned: learned, planned: planned, key: key(kind, workday: workday), schedule: schedule)
    }

    /// The same rule for any stored `key`; a move of `ask` minutes or
    /// more asks first.
    static func decision(
        learned: Int,
        planned: Int,
        key: String,
        schedule: WorkSchedule,
        ask: Int = LearnedTimeEngine.askMinutes
    ) -> Decision {
        if schedule.ignoredTimes.contains(key) { return .keep }
        if schedule.acceptedTimes.contains(key) || distance(learned, planned) < ask { return .use }
        return .ask
    }

    /// Minutes between two clock times, the short way round midnight.
    static func distance(_ lhs: Int, _ rhs: Int) -> Int {
        let gap = abs(lhs - rhs) % (24 * 60)
        return min(gap, 24 * 60 - gap)
    }

    /// The learned workday and day-off times that would move the user's
    /// own by `askMinutes` or more and that they haven't answered yet.
    static func suggestions(schedule: WorkSchedule, reminders: DailyReminderSettings) -> [Suggestion] {
        guard schedule.learns, let learned = schedule.learned else { return [] }
        return DailyReminderKind.allCases.flatMap { kind -> [Suggestion] in
            guard schedule.planning(kind == .workout ? .training : .reminders) != nil else { return [] }
            let slot = reminders.slot(kind)
            let planned = slot.hour * 60 + slot.minute
            return [(learned.workdayTimes[kind.rawValue], true), (learned.dayOffTimes[kind.rawValue], false)]
                .compactMap { minute, workday in
                    guard let minute,
                          decision(learned: minute, planned: planned, kind: kind, workday: workday, schedule: schedule) == .ask
                    else { return nil }
                    return Suggestion(kind: kind, planned: planned, learned: minute, workday: workday)
                }
        }
    }
}
