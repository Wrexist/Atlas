import Foundation
import WidgetKit

/// Keeps the Activity rings widget on today's Apple Watch rings. The
/// widget extension has no Health access, so the app reads the day's
/// Activity summary and writes `ActivityRingsSnapshot` to the App Group
/// container: on every activation, and in the background whenever Health
/// wakes the app for new active energy. Skips the write when nothing
/// changed, so the hourly wakes don't spend the widget's reload budget.
@MainActor
final class ActivityRingsPublisher {
    static let shared = ActivityRingsPublisher()

    /// What the file holds, read from it on the first publish of a
    /// process: a background relaunch starts with nothing in memory.
    private var lastPublished: ActivityRingsSnapshot?
    private var hasReadStored = false

    private init() {}

    /// Starts Health's background delivery for the rings. Call during
    /// launch, once Health is connected.
    func startBackgroundUpdates() {
        HealthKitService.shared.observeActivityInBackground {
            await ActivityRingsPublisher.shared.refresh()
        }
    }

    func refresh() async {
        guard let snapshot = await HealthKitService.shared.activityToday() else { return }
        publish(snapshot)
    }

    func publish(_ snapshot: ActivityRingsSnapshot) {
        if !hasReadStored {
            hasReadStored = true
            lastPublished = Self.stored()
        }
        guard snapshot != lastPublished, let url = ActivityRingsSnapshot.fileURL else { return }
        do {
            // The widget reads this on the Lock Screen, while the device is locked.
            try snapshot.encoded().write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Remembered only once written, so the next publish retries.
            AppLog.persistence.error("Activity rings snapshot not written: \(error.localizedDescription, privacy: .public)")
            return
        }
        PersistenceService.excludeFromBackup(url)
        lastPublished = snapshot
        WidgetCenter.shared.reloadTimelines(ofKind: ActivityRingsSnapshot.widgetKind)
    }

    /// Removes the snapshot on data erase, so the widget asks for Atlas
    /// again instead of showing rings from before the erase.
    func clear() {
        lastPublished = nil
        hasReadStored = true
        if let url = ActivityRingsSnapshot.fileURL {
            try? FileManager.default.removeItem(at: url)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: ActivityRingsSnapshot.widgetKind)
    }

    private static func stored() -> ActivityRingsSnapshot? {
        guard let url = ActivityRingsSnapshot.fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? ActivityRingsSnapshot.decoded(from: data)
    }
}
