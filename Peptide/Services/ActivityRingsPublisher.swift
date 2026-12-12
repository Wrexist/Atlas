import Foundation
import UIKit
import WidgetKit

/// Keeps the Activity rings widget on today's Apple Watch rings. The
/// widget extension has no Health access, so the app reads the day's
/// Activity summary and writes `ActivityRingsSnapshot` to the App Group
/// container: on every activation, in the background whenever Health
/// wakes the app for new active energy (at most hourly, and the Watch's
/// summary can trail its energy samples by a few minutes, so the widget
/// may lag the Watch by up to an hour), and on first unlock after a
/// wake that came while Health was locked. Skips the write when nothing
/// changed, so the wakes don't spend the widget's reload budget.
@MainActor
final class ActivityRingsPublisher {
    static let shared = ActivityRingsPublisher()

    /// True between `startBackgroundUpdates` and `stop`: only while
    /// Health is connected may anything reach the widget.
    private var isRunning = false
    /// What the file holds, read from it on the first publish of a
    /// process: a background relaunch starts with nothing in memory.
    private var lastPublished: ActivityRingsSnapshot?
    private var hasReadStored = false
    private var unlockObserver: NSObjectProtocol?

    private init() {}

    /// Starts Health's background delivery for the rings. Call during
    /// launch, and whenever Health is connected. Idempotent.
    func startBackgroundUpdates() {
        isRunning = true
        HealthKitService.shared.observeActivityInBackground {
            await ActivityRingsPublisher.shared.refresh()
        }
        guard unlockObserver == nil else { return }
        // Health can't be read while the phone is locked; a wake then
        // reads nothing, so the first unlock reads again.
        unlockObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in await ActivityRingsPublisher.shared.refresh() }
        }
    }

    /// Health disconnected or the data erased: stops the wakes and takes
    /// the rings off the widget.
    func stop() {
        isRunning = false
        HealthKitService.shared.stopObservingActivity()
        if let unlockObserver {
            NotificationCenter.default.removeObserver(unlockObserver)
            self.unlockObserver = nil
        }
        clear()
    }

    func refresh() async {
        guard isRunning else { return }
        let snapshot = await HealthKitService.shared.activityToday()
        // Re-checked: Health may have been disconnected during the read.
        guard isRunning, let snapshot else { return }
        publish(snapshot)
    }

    private func publish(_ snapshot: ActivityRingsSnapshot) {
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

    private func clear() {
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
