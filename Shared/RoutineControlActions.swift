import AppIntents
import Foundation

/// Checks off the supplements due now from the Lock Screen, Control
/// Center or Action button. A `LiveActivityIntent` so iOS runs it in the
/// app's process; the press is queued first, so a launch that hasn't
/// registered the drain yet still applies it at the next one.
struct MarkSupplementsTakenControlIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Supplements taken"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        PendingSupplementsTakenStore.enqueue(Date())
        // Waits for the notice and reminder re-plan too: iOS may suspend
        // the app as soon as this returns.
        if let apply = await PendingSupplementsTakenStore.applyInProcess { await apply() }
        return .result()
    }
}

/// Picks the habit a "Habit done" control marks, when it is added.
struct SelectHabitControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a habit"
    static let isDiscoverable = false

    @Parameter(title: "Habit")
    var habit: HabitEntity?

    init() {}

    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// Marks the control's habit done for today, the hand-off the
/// supplements control uses.
struct MarkHabitDoneControlIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mark habit done"
    static let isDiscoverable = false

    @Parameter(title: "Habit")
    var habit: HabitEntity?

    init() {}

    init(habit: HabitEntity?) {
        self.habit = habit
    }

    func perform() async throws -> some IntentResult {
        guard let id = habit.flatMap({ UUID(uuidString: $0.id) }) else { return .result() }
        PendingHabitDoneStore.enqueue(habitID: id, at: Date())
        if let apply = await PendingHabitDoneStore.applyInProcess { await apply() }
        return .result()
    }
}

/// App Group hand-off for the supplements control: one slot, as a second
/// press before the drain would only find the same supplements taken.
enum PendingSupplementsTakenStore {
    private static let key = "com.peptidesai.app.pendingSupplementsTaken"

    /// The app's drain, registered at launch; nil in the widget extension.
    @MainActor static var applyInProcess: (@MainActor () async -> Void)?

    static func enqueue(_ pressedAt: Date, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(pressedAt, forKey: key)
    }

    /// The queued press, removed as it is read.
    static func drain(defaults: UserDefaults? = nil) -> Date? {
        let store = defaults ?? sharedDefaults
        let pressedAt = store.object(forKey: key) as? Date
        store.removeObject(forKey: key)
        return pressedAt
    }

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.identifier) ?? .standard
    }
}

/// App Group hand-off for "Habit done" presses: one slot per habit, so
/// the controls of two habits never overwrite each other's press.
enum PendingHabitDoneStore {
    struct Press: Equatable, Sendable {
        let habitID: UUID
        let pressedAt: Date
    }

    private static let keyPrefix = "com.peptidesai.app.pendingHabitDone."

    /// The app's drain, registered at launch; nil in the widget extension.
    @MainActor static var applyInProcess: (@MainActor () async -> Void)?

    static func enqueue(habitID: UUID, at pressedAt: Date, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(pressedAt, forKey: keyPrefix + habitID.uuidString)
    }

    /// Every queued press, oldest first; removes only the keys it read.
    static func drain(defaults: UserDefaults? = nil) -> [Press] {
        let store = defaults ?? sharedDefaults
        var presses: [Press] = []
        for (key, value) in store.dictionaryRepresentation() where key.hasPrefix(keyPrefix) {
            if let pressedAt = value as? Date, let id = UUID(uuidString: String(key.dropFirst(keyPrefix.count))) {
                presses.append(Press(habitID: id, pressedAt: pressedAt))
            }
            store.removeObject(forKey: key)
        }
        return presses.sorted { $0.pressedAt < $1.pressedAt }
    }

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.identifier) ?? .standard
    }
}

/// The user's habits as the widget extension can read them: the app
/// publishes the list to the App Group, since the extension can't reach
/// SwiftData. Backs the habit picker of the control and of Shortcuts.
enum HabitControlCatalog {
    struct Item: Codable, Equatable, Sendable {
        let id: UUID
        let name: String
        let symbol: String
    }

    /// The "Habit done" control's kind, reloaded when the list changes.
    static let controlKind = "com.peptidesai.app.control.habitDone"

    private static let key = "com.peptidesai.app.controlHabits"

    static func load(defaults: UserDefaults? = nil) -> [Item] {
        guard let data = (defaults ?? sharedDefaults).data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Item].self, from: data)) ?? []
    }

    /// Stores `items`; false when they were already the stored list.
    @discardableResult
    static func publish(_ items: [Item], defaults: UserDefaults? = nil) -> Bool {
        guard items != load(defaults: defaults), let data = try? JSONEncoder().encode(items) else { return false }
        (defaults ?? sharedDefaults).set(data, forKey: key)
        return true
    }

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.identifier) ?? .standard
    }
}

/// App Intents projection of a habit, for the "Habit done" control and
/// Shortcuts action.
struct HabitEntity: AppEntity, Identifiable {
    let id: String
    let name: String
    let symbol: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(
            name: LocalizedStringResource("Habit", comment: "App Intents — type name for one habit entity")
        )
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: DisplayRepresentation.Image(systemName: symbol))
    }

    init(item: HabitControlCatalog.Item) {
        id = item.id.uuidString
        name = item.name
        symbol = item.symbol
    }

    static let defaultQuery = HabitEntityQuery()
}

struct HabitEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [HabitEntity] {
        let all = HabitControlCatalog.load().map(HabitEntity.init(item:))
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [HabitEntity] {
        HabitControlCatalog.load().map(HabitEntity.init(item:))
    }
}
