import Foundation
import WidgetKit

/// Keeps the Energy widget on today's energy: on every energy refresh the
/// app writes the reading and the expected curve to bedtime as
/// `EnergyWidgetSnapshot`. The widget steps along the curve itself, so a
/// write is only needed when the reading or the curve's shape changes:
/// readings are compared to the point, and a quarter hour's drift alone
/// doesn't spend the reload budget.
@MainActor
enum EnergyWidgetPublisher {
    /// Points the stored curve may be off before it's rewritten.
    static let tolerance = 2

    static func publish(_ day: BodyEnergyEngine.Day?, now: Date = Date()) {
        guard let url = EnergyWidgetSnapshot.fileURL else { return }
        guard let day else {
            clear(url)
            return
        }
        let snapshot = EnergyWidgetSnapshot(
            updated: now,
            now: day.now,
            ahead: day.ahead.map { EnergyWidgetSnapshot.Point(date: $0.date, value: Int($0.value.rounded())) },
            dip: day.dip.map { EnergyWidgetSnapshot.Point(date: $0.date, value: day.now - $0.depth) }
        )
        if let stored = stored(url), isClose(stored, snapshot) { return }
        do {
            // The widget reads this on the Lock Screen, while the device is locked.
            try snapshot.encoded().write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            AppLog.persistence.error("Energy widget snapshot not written: \(error.localizedDescription, privacy: .public)")
            return
        }
        PersistenceService.excludeFromBackup(url)
        WidgetCenter.shared.reloadTimelines(ofKind: EnergyWidgetSnapshot.widgetKind)
    }

    /// The stored snapshot still tells the same story: the same dip, and
    /// within `tolerance` now and at bedtime.
    nonisolated static func isClose(_ stored: EnergyWidgetSnapshot, _ fresh: EnergyWidgetSnapshot) -> Bool {
        guard let storedNow = stored.value(at: fresh.updated),
              abs(storedNow - fresh.now) <= tolerance,
              stored.dip?.date == fresh.dip?.date,
              stored.ahead.last?.date == fresh.ahead.last?.date
        else { return false }
        return abs((stored.ahead.last?.value ?? 0) - (fresh.ahead.last?.value ?? 0)) <= tolerance
    }

    private static func stored(_ url: URL) -> EnergyWidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? EnergyWidgetSnapshot.decoded(from: data)
    }

    private static func clear(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
        WidgetCenter.shared.reloadTimelines(ofKind: EnergyWidgetSnapshot.widgetKind)
    }
}
