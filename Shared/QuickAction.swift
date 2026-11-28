import AppIntents
import Foundation
import Observation

/// The one-tap actions Atlas exposes outside the app — home-screen quick
/// actions, Control Center controls and widget buttons all speak this
/// vocabulary, and `peptidex://quick/<rawValue>` carries it as a link.
enum QuickAction: String, CaseIterable, Codable, Sendable {
    case scanMeal, logWater, startWorkout, logWeight

    var url: URL? { URL(string: "peptidex://quick/\(rawValue)") }

    var title: LocalizedStringResource {
        switch self {
        case .scanMeal:     "Scan meal"
        case .logWater:     "Log water"
        case .startWorkout: "Start workout"
        case .logWeight:    "Log weight"
        }
    }

    var systemImage: String {
        switch self {
        case .scanMeal:     "camera.viewfinder"
        case .logWater:     "drop.fill"
        case .startWorkout: "figure.strengthtraining.traditional"
        case .logWeight:    "scalemass.fill"
        }
    }
}

extension QuickAction: AppEnum {
    // Literals, not derived from `title`: the App Intents metadata
    // extractor reads these at build time and rejects computed values.
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Quick action"
    static let caseDisplayRepresentations: [QuickAction: DisplayRepresentation] = [
        .scanMeal: "Scan meal",
        .logWater: "Log water",
        .startWorkout: "Start workout",
        .logWeight: "Log weight",
    ]
}

/// Hand-off point for quick actions that arrive without access to the
/// app's `AppState` — the home-screen shortcut scene delegate and the
/// open-app intent. `PeptideApp` watches `pending` and routes it.
@MainActor @Observable
final class QuickActionInbox {
    static let shared = QuickActionInbox()
    var pending: QuickAction?
}

/// Opens Atlas straight into one quick action. Backs the Control Center
/// controls; runs in the app process because it opens the app.
struct OpenQuickActionIntent: AppIntent {
    static let title: LocalizedStringResource = "Open quick action"
    static let openAppWhenRun = true
    static let isDiscoverable = false

    @Parameter(title: "Action")
    var action: QuickAction

    init() {}

    init(action: QuickAction) {
        self.action = action
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionInbox.shared.pending = action
        return .result()
    }
}

/// Logs one glass of water without opening the app — the Control Center
/// water control and the Nutrition widget's button. A `LiveActivityIntent`
/// so iOS runs it in the app's process, launching it in the background if
/// needed, and the glass lands in Health, Today and the Watch at the tap
/// rather than at the next foreground. It still queues the glass first:
/// where the app's drain isn't registered, the inbox is the path.
struct LogWaterGlassIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log a glass of water"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        PendingWaterLogStore.enqueue(Date())
        await MainActor.run { PendingWaterLogStore.applyInProcess?() }
        return .result()
    }
}

/// App Group inbox of water glasses tapped outside the app, drained by
/// `PendingWaterLogProcessor` — the same hand-off the dose Live Activity
/// uses (`PendingDoseLogStore`), since the widget process can't reach
/// SwiftData.
enum PendingWaterLogStore {
    /// One key per tap (prefix + UUID) so the widget enqueuing and the
    /// app draining never read-modify-write a shared array — a tap
    /// written between the app's read and its removal would be erased.
    private static let inboxKeyPrefix = "com.peptidesai.app.pendingWaterGlass."

    /// The single-array inbox earlier builds wrote; drained once so
    /// glasses queued before an update still land.
    private static let legacyInboxKey = "com.peptidesai.app.pendingWaterGlasses"

    /// The app's drain, registered at launch. iOS may suspend a background
    /// launch as soon as `perform()` returns, before the Darwin-notification
    /// drain gets its turn, so the intent applies the glass through this
    /// first. Nil in the widget extension, where the inbox is the path.
    @MainActor static var applyInProcess: (@MainActor () -> Void)?

    static func enqueue(_ loggedAt: Date, defaults: UserDefaults? = nil) {
        let store = defaults ?? sharedDefaults
        store.set(loggedAt, forKey: inboxKeyPrefix + UUID().uuidString)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(CrossProcessNotification.pendingWaterLogQueued as CFString),
            nil,
            nil,
            true
        )
    }

    /// Every queued tap time, oldest first; removes only the keys it read.
    static func drain(defaults: UserDefaults? = nil) -> [Date] {
        let store = defaults ?? sharedDefaults
        var pending: [Date] = []
        for (key, value) in store.dictionaryRepresentation()
        where key.hasPrefix(inboxKeyPrefix) || key == legacyInboxKey {
            if let date = value as? Date {
                pending.append(date)
            } else if let legacy = value as? [Date] {
                pending += legacy
            }
            store.removeObject(forKey: key)
        }
        return pending.sorted()
    }

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.identifier) ?? .standard
    }
}
