import AppIntents
import Foundation

/// Logs the usual meal for the time of day from the Lock Screen, Control
/// Center or Action button. A `LiveActivityIntent` so iOS runs it in the
/// app's process, launching it in the background if needed; the tap is
/// queued first, so a launch that hasn't registered the drain yet still
/// logs it at the next one.
struct LogUsualMealControlIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log my usual meal"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        PendingUsualMealStore.enqueue(Date())
        // Waits for the notice and reminder re-plan too: iOS may suspend
        // the app as soon as this returns.
        if let apply = await PendingUsualMealStore.applyInProcess { await apply() }
        return .result()
    }
}

/// App Group hand-off for the control's tap: one slot, as a second tap
/// before the drain would only find the meal already logged.
enum PendingUsualMealStore {
    private static let key = "com.peptidesai.app.pendingUsualMeal"

    /// The app's drain, registered at launch; nil in the widget extension.
    @MainActor static var applyInProcess: (@MainActor () async -> Void)?

    static func enqueue(_ tappedAt: Date, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(tappedAt, forKey: key)
    }

    /// The queued tap, removed as it is read.
    static func drain(defaults: UserDefaults? = nil) -> Date? {
        let store = defaults ?? sharedDefaults
        let tappedAt = store.object(forKey: key) as? Date
        store.removeObject(forKey: key)
        return tappedAt
    }

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.identifier) ?? .standard
    }
}
