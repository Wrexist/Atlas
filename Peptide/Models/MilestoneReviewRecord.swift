import Foundation

/// Which milestone reviews are done, and the day one was put off with
/// "Not now". On this device only: a review is a moment, not data.
enum MilestoneReviewRecord {
    private static let doneKey = "atlas.milestoneReview.done.v1"
    private static let snoozedKey = "atlas.milestoneReview.snoozed.v1"

    static func done(defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: doneKey) ?? [])
    }

    /// The day ("2027-01-28") the review was last put off.
    static func snoozedOn(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: snoozedKey)
    }

    /// Re-plans the Now card and widget the same way a close does.
    static func markDone(_ key: String, defaults: UserDefaults = .standard) {
        defaults.set((done(defaults: defaults).union([key])).sorted(), forKey: doneKey)
        NotificationCenter.default.post(name: .eveningCloseDidChange, object: nil)
    }

    /// Hides the row for the rest of `day`; it comes back tomorrow while
    /// the review is still open.
    static func snooze(on day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        defaults.set(DayKey.dashed(day, calendar: calendar), forKey: snoozedKey)
        NotificationCenter.default.post(name: .eveningCloseDidChange, object: nil)
    }

    static func eraseAll(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: doneKey)
        defaults.removeObject(forKey: snoozedKey)
    }
}
