import Foundation

/// Folds reminders that would ring close together into one moment and
/// one stack, so a morning of meal, supplement and habit nudges arrives
/// once instead of spread over an hour. Supplement and habit reminders
/// move; meal, weigh-in and dose reminders never do, and doses are never
/// joined by anything (habits still step past them, see
/// `NotificationService.resolvedHabitFireTime`).
enum ReminderMergeEngine {
    /// Two reminders less than this many minutes apart ring together.
    static let windowMinutes = 30

    /// A fixed reminder others may join: a meal or weigh-in reminder.
    struct Anchor: Equatable, Sendable {
        let minute: Int
        /// The thread the joining reminder stacks under.
        let thread: String
        /// The reminder it is, so a joining reminder can ring wherever
        /// that one moves on a day.
        var kind: DailyReminderKind?
    }

    /// Where a reminder planned at `minute` rings.
    struct Placement: Equatable, Sendable {
        let minute: Int
        /// Set when it rings with a fixed reminder: it stacks under that
        /// reminder's thread.
        let joined: Anchor?
    }

    /// Each minute's placement. A minute near an anchor rings with the
    /// nearest one (the earlier on a tie); the rest gather into groups
    /// that each ring at their earliest minute, a group never spanning
    /// more than the window, so nothing moves earlier than that. Each
    /// source is placed on its own, so a supplement and a habit share a
    /// moment only through an anchor.
    static func placements(for minutes: [Int], anchors: [Anchor]) -> [Int: Placement] {
        var result: [Int: Placement] = [:]
        var loose: [Int] = []
        for minute in Set(minutes).sorted() {
            if let anchor = nearest(to: minute, in: anchors) {
                result[minute] = Placement(minute: anchor.minute, joined: anchor)
            } else {
                loose.append(minute)
            }
        }
        var groupStart: Int?
        for minute in loose {
            if let start = groupStart, minute - start < windowMinutes {
                result[minute] = Placement(minute: start, joined: nil)
            } else {
                groupStart = minute
                result[minute] = Placement(minute: minute, joined: nil)
            }
        }
        return result
    }

    private static func nearest(to minute: Int, in anchors: [Anchor]) -> Anchor? {
        anchors
            .filter { abs($0.minute - minute) < windowMinutes }
            .min { (abs($0.minute - minute), $0.minute) < (abs($1.minute - minute), $1.minute) }
    }
}
