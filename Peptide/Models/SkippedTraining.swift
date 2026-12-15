import Foundation

/// The day "Not today" let the workout go, from the plan's Why. That day
/// then reads as a rest day, as if last night's close had planned one: the
/// workout reminder goes quiet, the Now card drops the row and names
/// tomorrow instead. Device-local and only for the day it was tapped, like
/// the packed box; the next day reads as usual by itself.
enum SkippedTraining {
    private static let key = "atlas.trainingSkipped.v1"

    static func isSkipped(on day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: key) == DayKey.compact(day, calendar: calendar)
    }

    /// Re-plans the Now card and widget the same way a close does.
    static func skip(on day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        defaults.set(DayKey.compact(day, calendar: calendar), forKey: key)
        NotificationCenter.default.post(name: .eveningCloseDidChange, object: nil)
    }

    /// Takes "Not today" back for `day`.
    static func undo(on day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        guard isSkipped(on: day, calendar: calendar, defaults: defaults) else { return }
        defaults.removeObject(forKey: key)
        NotificationCenter.default.post(name: .eveningCloseDidChange, object: nil)
    }

    static func eraseAll(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}
