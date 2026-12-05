import Foundation

/// The day the prep box went in the bag. Tapping "Pack your box" sets it,
/// so the Now row leaves without logging lunch hours before it is eaten.
/// Device-local, like the evening close it belongs with.
enum PackedBox {
    private static let key = "atlas.boxPacked.v1"

    static func isPacked(on day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: key) == DayKey.dashed(day, calendar: calendar)
    }

    /// Re-plans the Now card and widget the same way a close does.
    static func markPacked(on day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        defaults.set(DayKey.dashed(day, calendar: calendar), forKey: key)
        NotificationCenter.default.post(name: .eveningCloseDidChange, object: nil)
    }

    static func eraseAll(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}
