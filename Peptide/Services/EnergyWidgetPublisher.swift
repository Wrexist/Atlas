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
        let fresh = snapshot(day, now: now)
        if let stored = stored(url), isClose(stored, fresh) { return }
        do {
            // The widget reads this on the Lock Screen, while the device is locked.
            try fresh.encoded().write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            AppLog.persistence.error("Energy widget snapshot not written: \(error.localizedDescription, privacy: .public)")
            return
        }
        PersistenceService.excludeFromBackup(url)
        WidgetCenter.shared.reloadTimelines(ofKind: EnergyWidgetSnapshot.widgetKind)
    }

    /// The reading and the curve to bedtime, as the widgets read them.
    nonisolated static func snapshot(_ day: BodyEnergyEngine.Day, now: Date) -> EnergyWidgetSnapshot {
        EnergyWidgetSnapshot(
            updated: now,
            now: day.now,
            ahead: day.ahead.map { EnergyWidgetSnapshot.Point(date: $0.date, value: Int($0.value.rounded())) },
            dip: day.dip.map { dip in
                EnergyWidgetSnapshot.Point(date: dip.date, value: day.ahead.first { $0.date == dip.date }.map { Int($0.value.rounded()) } ?? day.now)
            }
        )
    }

    /// The stored snapshot still tells the same story: the same dip, and
    /// within `tolerance` now and at bedtime.
    nonisolated static func isClose(_ stored: EnergyWidgetSnapshot, _ fresh: EnergyWidgetSnapshot) -> Bool {
        guard let storedNow = stored.value(at: fresh.updated),
              abs(storedNow - fresh.now) <= tolerance,
              isSameDip(stored.dip, fresh.dip),
              stored.ahead.last?.date == fresh.ahead.last?.date
        else { return false }
        return abs((stored.ahead.last?.value ?? 0) - (fresh.ahead.last?.value ?? 0)) <= tolerance
    }

    /// Both without a dip, or dips within a quarter hour of each other.
    nonisolated private static func isSameDip(_ a: EnergyWidgetSnapshot.Point?, _ b: EnergyWidgetSnapshot.Point?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): abs(a.date.timeIntervalSince(b.date)) <= 15 * 60
        default: false
        }
    }

    /// The widget's stored curve when it was written today.
    static func storedToday(now: Date = Date(), calendar: Calendar = .current) -> EnergyWidgetSnapshot? {
        guard let url = EnergyWidgetSnapshot.fileURL, let snapshot = stored(url),
              calendar.isDate(snapshot.updated, inSameDayAs: now) else { return nil }
        return snapshot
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
