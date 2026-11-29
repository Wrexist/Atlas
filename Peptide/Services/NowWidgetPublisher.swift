import Foundation
import WidgetKit

/// Writes today's Now line to the App Group for the Now widget, as a
/// timeline for the rest of the day, and reloads only that widget.
/// Skips the work when the input hasn't changed, and the write when the
/// snapshot hasn't, so Today can call it on every refresh without
/// spending the widget's reload budget.
@MainActor
final class NowWidgetPublisher {
    static let shared = NowWidgetPublisher()

    private var lastPublished: NowWidgetSnapshot?
    private var lastInput: NowActionEngine.Input?
    private var lastDay: Date?

    private init() {}

    func publish(_ input: NowActionEngine.Input, now: Date = Date(), calendar: Calendar = .current) {
        let day = calendar.startOfDay(for: now)
        // The whole day is derived from the input alone, so an unchanged
        // input on the same day needs no work at all.
        guard input != lastInput || day != lastDay else { return }
        let snapshot = Self.snapshot(for: input, on: now, calendar: calendar)
        lastInput = input
        lastDay = day
        guard snapshot != lastPublished, let url = NowWidgetSnapshot.fileURL else { return }
        do {
            // The widget reads this on the Lock Screen, while the device is locked.
            try snapshot.encoded().write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Remembered only once written, so the next publish retries.
            lastInput = nil
            AppLog.persistence.error("Now widget snapshot not written: \(error.localizedDescription, privacy: .public)")
            return
        }
        PersistenceService.excludeFromBackup(url)
        lastPublished = snapshot
        WidgetCenter.shared.reloadTimelines(ofKind: NowWidgetSnapshot.widgetKind)
    }

    /// Removes the snapshot on data erase, so the widget stops naming
    /// doses and dishes that no longer exist.
    func clear() {
        lastPublished = nil
        lastInput = nil
        if let url = NowWidgetSnapshot.fileURL {
            try? FileManager.default.removeItem(at: url)
        }
        WidgetCenter.shared.reloadTimelines(ofKind: NowWidgetSnapshot.widgetKind)
    }

    /// The whole of `date`'s day, one item per change of the top action,
    /// from midnight to midnight. Built from the day's start rather than
    /// from now, so the same input always gives the same snapshot. Walks
    /// real minutes, so a daylight-saving day stays in time order.
    /// Pure, internal for the tests.
    static func snapshot(
        for input: NowActionEngine.Input,
        on date: Date,
        calendar: Calendar = .current
    ) -> NowWidgetSnapshot {
        let dayStart = calendar.startOfDay(for: date)
        let midnight = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        var items: [NowWidgetSnapshot.Item] = []
        var previous: NowActionEngine.Action?
        var moment = dayStart
        while moment < midnight {
            let action = NowActionEngine.actions(input, minute: NowActionEngine.minuteOfDay(moment, calendar: calendar)).first
            if items.isEmpty || action != previous {
                items.append(item(action, startsAt: moment, calendar: calendar))
                previous = action
            }
            moment.addTimeInterval(60)
        }
        return NowWidgetSnapshot(items: items, validUntil: midnight)
    }

    private static func item(_ action: NowActionEngine.Action?, startsAt: Date, calendar: Calendar) -> NowWidgetSnapshot.Item {
        guard let action else {
            return NowWidgetSnapshot.Item(
                startsAt: startsAt,
                title: String(localized: "Nothing left for today"),
                detail: nil,
                systemImage: "checkmark",
                isDue: true,
                isSensitive: false
            )
        }
        return NowWidgetSnapshot.Item(
            startsAt: startsAt,
            title: action.kind.title,
            detail: action.detail(on: startsAt, calendar: calendar),
            systemImage: action.kind.systemImage,
            isDue: action.isDue,
            isSensitive: action.kind.isSensitive
        )
    }
}

private extension NowActionEngine.Kind {
    /// A compound or a dish names something about the user's health;
    /// the lock screen hides it until the phone is unlocked.
    var isSensitive: Bool {
        switch self {
        case .dose, .eatNow(_?), .meal(_, _?, _): true
        default: false
        }
    }
}
