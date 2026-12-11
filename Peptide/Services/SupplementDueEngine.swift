import Foundation

/// Which supplements one "Supplements taken" press checks off: the moment
/// of the day the press belongs to, never an earlier one left open, so a
/// press at lunch doesn't claim the forgotten morning ones.
enum SupplementDueEngine {
    /// How early a moment counts as now, and how far apart times may be
    /// and still be one moment: the half hour reminders merge within.
    static let leadMinutes = 30

    enum Selection: Equatable, Sendable {
        /// Not taken yet today, in `SupplementEngine.ordered` order.
        case due([Supplement])
        /// The current moment's supplements are all checked off.
        case alreadyTaken
        /// No supplement is due by now.
        case nothingDue
    }

    /// The current moment is the latest supplement time reached by
    /// `leadMinutes` from now, together with the times up to
    /// `leadMinutes` before it. With no times on the list, every
    /// supplement is one any-time moment. A list with times leaves its
    /// untimed ones to the app. A pre-workout one waits on a day
    /// `isTrainingOff`, as its reminder does.
    static func selection(
        _ supplements: [Supplement],
        now: Date,
        calendar: Calendar,
        isTrainingOff: Bool
    ) -> Selection {
        let candidates = SupplementEngine.rows(supplements, on: now, calendar: calendar)
            .filter { !(isTrainingOff && $0.supplement.moment == .preWorkout) }
        let isTimed = supplements.contains { $0.minuteOfDay != nil }
        let moment: [SupplementEngine.Row]
        if isTimed {
            let reach = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now) + leadMinutes
            let reached = candidates.compactMap(\.supplement.minuteOfDay).filter { $0 <= reach }
            guard let current = reached.max() else { return .nothingDue }
            moment = candidates.filter { row in
                guard let minute = row.supplement.minuteOfDay else { return false }
                return minute <= current && minute >= current - leadMinutes
            }
        } else {
            moment = candidates
        }
        guard !moment.isEmpty else { return .nothingDue }
        let open = moment.filter { !$0.isTaken }.map(\.supplement)
        return open.isEmpty ? .alreadyTaken : .due(open)
    }
}
