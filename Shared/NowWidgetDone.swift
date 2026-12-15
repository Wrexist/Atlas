import AppIntents
import Foundation

/// The Now widget's Done button. A `LiveActivityIntent` so iOS runs it in
/// the app's process: it marks the item first, so a double tap finds the
/// mark and logs nothing, then hands the work to the same paths the
/// water control, the dose Live Activity, the meal reminder's actions
/// and the supplements and habit controls use. The widget reloads after it, showing the item as done until the
/// app republishes the next one.
struct CompleteNowItemIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mark the Now item done"
    static let isDiscoverable = false

    /// `NowWidgetSnapshot.DoneAction.Kind`'s raw value.
    @Parameter(title: "Action")
    var kind: String

    /// The action's entity, empty when it has none.
    @Parameter(title: "Now item")
    var entity: String

    init() {}

    init(_ action: NowWidgetSnapshot.DoneAction) {
        kind = action.kind.rawValue
        entity = action.entity ?? ""
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let kind = NowWidgetSnapshot.DoneAction.Kind(rawValue: kind) else { return .result() }
        let action = NowWidgetSnapshot.DoneAction(kind: kind, entity: entity.isEmpty ? nil : entity)
        let pressedAt = Date()
        guard NowWidgetDoneMarks.record(action, at: pressedAt) else { return .result() }
        switch kind {
        case .water:
            PendingWaterLogStore.enqueue(pressedAt)
            PendingWaterLogStore.applyInProcess?()
        case .dose:
            guard let id = action.entity.flatMap(UUID.init(uuidString:)) else { break }
            _ = try await LogDoseLiveActivityIntent(entryIds: [id]).perform()
        case .usualMeal, .prepBox:
            PendingNowMealStore.enqueue(action, at: pressedAt)
            // Waits for the notice and reminder re-plan too: iOS may
            // suspend the app as soon as this returns.
            if let apply = PendingNowMealStore.applyInProcess { await apply() }
        case .supplements:
            // The supplements control's own path, which finds the same
            // moment's supplements due.
            PendingSupplementsTakenStore.enqueue(pressedAt)
            if let apply = PendingSupplementsTakenStore.applyInProcess { await apply() }
        case .habit:
            guard let id = action.entity.flatMap(UUID.init(uuidString:)) else { break }
            PendingHabitDoneStore.enqueue(habitID: id, at: pressedAt)
            if let apply = PendingHabitDoneStore.applyInProcess { await apply() }
        }
        return .result()
    }
}

/// Which Now items were finished from the widget today, by item and day:
/// what stops a double tap logging twice, and what the widget shows as
/// done until the app republishes. Kept in the App Group, keyed by
/// `key(_:at:calendar:)`, valued by the tap time.
enum NowWidgetDoneMarks {
    /// How long a glass of water hides the button: water stays the Now
    /// item until the day's goal, so it may be tapped again after this.
    static let repeatCooldown: TimeInterval = 10 * 60

    private static let storageKey = "com.peptidesai.app.nowWidgetDoneMarks"

    /// The idempotency key: the item and the tap's day.
    static func key(_ action: NowWidgetSnapshot.DoneAction, at date: Date, calendar: Calendar) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(action.itemID)@\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
    }

    /// Whether `action` was already done at `date`: today for a meal or a
    /// dose, within `repeatCooldown` for water.
    static func isMarked(
        _ action: NowWidgetSnapshot.DoneAction,
        at date: Date,
        in marks: [String: Date],
        calendar: Calendar
    ) -> Bool {
        guard let pressedAt = marks[key(action, at: date, calendar: calendar)] else { return false }
        return action.kind != .water || date < pressedAt.addingTimeInterval(repeatCooldown)
    }

    /// `marks` with `action` marked at `date` and earlier days dropped;
    /// nil when it is already marked, so the tap must do nothing.
    static func marking(
        _ action: NowWidgetSnapshot.DoneAction,
        at date: Date,
        in marks: [String: Date],
        calendar: Calendar
    ) -> [String: Date]? {
        guard !isMarked(action, at: date, in: marks, calendar: calendar) else { return nil }
        var next = marks.filter { calendar.isDate($0.value, inSameDayAs: date) }
        next[key(action, at: date, calendar: calendar)] = date
        return next
    }

    /// When a mark set at `pressedAt` may stop hiding a button, so the
    /// widget's timeline can show it again then.
    static func expiries(_ marks: [String: Date]) -> [Date] {
        marks.values.map { $0.addingTimeInterval(repeatCooldown) }
    }

    /// Marks `action` done at `date`; false when it already was. Only the
    /// intent writes, on the main actor in the app's process, so the read
    /// and the write can't interleave with a second tap's.
    @MainActor
    static func record(
        _ action: NowWidgetSnapshot.DoneAction,
        at date: Date,
        defaults: UserDefaults? = nil,
        calendar: Calendar = .current
    ) -> Bool {
        let store = defaults ?? sharedDefaults
        guard let next = marking(action, at: date, in: load(defaults: store), calendar: calendar) else { return false }
        store.set(next, forKey: storageKey)
        return true
    }

    /// Takes back `action`'s mark for `date`'s day when the tap logged
    /// nothing (no box left, no meal to copy), so the button comes back
    /// rather than the widget showing the item as done all day.
    @MainActor
    static func unmark(
        _ action: NowWidgetSnapshot.DoneAction,
        at date: Date,
        defaults: UserDefaults? = nil,
        calendar: Calendar = .current
    ) {
        let store = defaults ?? sharedDefaults
        var marks = load(defaults: store)
        marks[key(action, at: date, calendar: calendar)] = nil
        store.set(marks, forKey: storageKey)
    }

    static func load(defaults: UserDefaults? = nil) -> [String: Date] {
        ((defaults ?? sharedDefaults).dictionary(forKey: storageKey) as? [String: Date]) ?? [:]
    }

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.identifier) ?? .standard
    }
}

/// App Group hand-off for the Done button's meals: one slot per item and
/// day, so a second tap before the drain lands on the same slot.
enum PendingNowMealStore {
    struct Press: Codable, Equatable, Sendable {
        let action: NowWidgetSnapshot.DoneAction
        let pressedAt: Date
    }

    private static let keyPrefix = "com.peptidesai.app.pendingNowMeal."

    /// The app's drain, registered at launch; nil in the widget extension.
    @MainActor static var applyInProcess: (@MainActor () async -> Void)?

    static func enqueue(
        _ action: NowWidgetSnapshot.DoneAction,
        at pressedAt: Date,
        defaults: UserDefaults? = nil,
        calendar: Calendar = .current
    ) {
        guard let data = try? JSONEncoder().encode(Press(action: action, pressedAt: pressedAt)) else { return }
        let key = keyPrefix + NowWidgetDoneMarks.key(action, at: pressedAt, calendar: calendar)
        (defaults ?? sharedDefaults).set(data, forKey: key)
    }

    /// Every queued press, oldest first; removes only the keys it read.
    static func drain(defaults: UserDefaults? = nil) -> [Press] {
        let store = defaults ?? sharedDefaults
        var presses: [Press] = []
        for (key, value) in store.dictionaryRepresentation() where key.hasPrefix(keyPrefix) {
            if let data = value as? Data, let press = try? JSONDecoder().decode(Press.self, from: data) {
                presses.append(press)
            }
            store.removeObject(forKey: key)
        }
        return presses.sorted { $0.pressedAt < $1.pressedAt }
    }

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.identifier) ?? .standard
    }
}
