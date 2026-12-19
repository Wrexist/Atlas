import Foundation
import Observation

/// The shopping list's entries, from every source. Device-local Codable
/// state in UserDefaults like the pantry and the weekly prep: the list has
/// to work offline in the shop, and it travels in `DeviceLocalBackup`.
/// The rules live in `ShoppingListEngine`.
@MainActor @Observable
final class ShoppingListStore {
    static let shared = ShoppingListStore()

    private static let storageKey = "shoppingList.entries.v1"
    /// The last list that wouldn't decode, kept since the next save replaces it.
    static let corruptKey = "shoppingList.entries.v1.corrupt"
    /// Ticks the old grocery checklist kept before this list replaced it.
    private static let legacyKeys = [
        "com.peptidesai.app.grocery-list.checked.v1",
        "com.peptidesai.app.grocery-list.cleared.v1",
    ]
    @ObservationIgnored private let defaults: UserDefaults

    private(set) var entries: [ShoppingEntry]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = Self.load(from: defaults)
    }

    /// A list that doesn't decode is kept aside, and every entry that still
    /// does carries on.
    private static func load(from defaults: UserDefaults) -> [ShoppingEntry] {
        guard let data = defaults.data(forKey: storageKey) else { return [] }
        do {
            return try JSONDecoder().decode([ShoppingEntry].self, from: data)
        } catch {
            AppLog.persistence.error("Shopping list unreadable: \(error.localizedDescription, privacy: .public)")
            defaults.set(data, forKey: corruptKey)
            return (try? JSONDecoder().decode(LossyArray<ShoppingEntry>.self, from: data))?.elements ?? []
        }
    }

    /// The list as the store is walked, with the pantry's "at home" keys.
    func layout(pantry: Set<String>) -> ShoppingListEngine.Layout {
        ShoppingListEngine.layout(ShoppingListEngine.rows(entries, pantry: pantry))
    }

    // MARK: - Adding

    /// Adds `items` from `origin`, each resolved to a recipe ingredient so
    /// it merges with the same food from other sources, less what `held`
    /// says is at home (see `ShoppingListEngine.subtractingHeld`).
    func add(
        _ items: [(name: String, quantity: ShoppingQuantity)],
        origin: ShoppingEntry.Origin,
        held: [String: ShoppingQuantity] = [:],
        ingredients: [LibraryRecipe.Ingredient] = RecipeLibraryEngine.allIngredients,
        now: Date = .now
    ) {
        let new = items.map { item in
            ShoppingEntry(
                name: ShoppingListEngine.displayName(item.name),
                pantryKey: ShoppingListEngine.pantryKey(for: item.name, ingredients: ingredients),
                quantity: item.quantity,
                origin: origin,
                addedAt: now
            )
        }
        let needed = ShoppingListEngine.subtractingHeld(new, held: held, listed: entries, ingredients: ingredients)
        save(ShoppingListEngine.adding(needed, to: entries))
    }

    /// Whether `supplement` waits on the list, not yet in the basket.
    func isListed(_ supplement: Supplement) -> Bool {
        entries.contains { $0.origin == .supplement(id: supplement.id) && !$0.isChecked }
    }

    /// Puts a supplement on the list, once.
    func add(_ supplement: Supplement, now: Date = .now) {
        guard !isListed(supplement) else { return }
        // No pantry key: "Fish oil" must not merge with food or read as
        // already at home.
        let entry = ShoppingEntry(
            name: supplement.name,
            pantryKey: nil,
            quantity: ShoppingQuantity(pieces: 1),
            origin: .supplement(id: supplement.id),
            addedAt: now
        )
        save(ShoppingListEngine.adding([entry], to: entries))
    }

    /// Adds a food typed into the list ("2 dl grädde"). False when the
    /// text holds no name.
    @discardableResult
    func addTyped(_ text: String, now: Date = .now) -> Bool {
        guard let parsed = ShoppingListEngine.parseTyped(text) else { return false }
        add([parsed], origin: .manual, now: now)
        return true
    }

    // MARK: - Ticking

    /// Puts the entries in the basket, or back on the list.
    func setChecked(_ ids: [UUID], _ checked: Bool, now: Date = .now) {
        let targets = Set(ids)
        save(entries.map { entry in
            guard targets.contains(entry.id) else { return entry }
            var updated = entry
            updated.checkedAt = checked ? now : nil
            return updated
        })
    }

    /// On the list although it's at home.
    func buyAnyway(_ ids: [UUID]) {
        let targets = Set(ids)
        save(entries.map { entry in
            guard targets.contains(entry.id) else { return entry }
            var updated = entry
            updated.buyAnyway = true
            return updated
        })
    }

    func remove(_ ids: [UUID]) {
        let targets = Set(ids)
        save(entries.filter { !targets.contains($0.id) })
    }

    /// The trip is over: the basket empties. Returns what was taken off,
    /// for Undo.
    @discardableResult
    func finishTrip() -> [ShoppingEntry] {
        let bought = entries.filter(\.isChecked)
        save(entries.filter { !$0.isChecked })
        return bought
    }

    /// Puts entries taken off by `finishTrip` or `remove` back.
    func putBack(_ restored: [ShoppingEntry]) {
        let present = Set(entries.map(\.id))
        save(entries + restored.filter { !present.contains($0.id) })
    }

    // MARK: - Weekly prep

    /// Keeps the week's prep ingredients on the list in step with its
    /// plan. A prepped week has nothing left to buy.
    func syncWeeklyPrep(
        _ prep: WeeklyPrepStore,
        locale: Locale,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        let plan = prep.plan(now: now, calendar: calendar)
        let items = plan.preppedAt == nil
            ? WeeklyPrepEngine.shoppingList(for: plan.dishes, recipes: prep.recipes)
            : []
        let synced = ShoppingListEngine.syncingPrep(
            entries, items: items, bought: plan.bought, weekStart: plan.weekStart, locale: locale, now: now
        )
        guard synced != entries else { return }
        save(synced)
    }

    // MARK: - Backup

    /// A backup's entries, merged by `DeviceLocalBackup`.
    func restore(_ restored: [ShoppingEntry]) {
        save(restored)
    }

    /// "Delete all data": the list holds food names from the diary.
    func deleteAll() {
        entries = []
        defaults.removeObject(forKey: Self.storageKey)
        defaults.removeObject(forKey: Self.corruptKey)
        Self.legacyKeys.forEach(defaults.removeObject(forKey:))
    }

    private func save(_ new: [ShoppingEntry]) {
        entries = new
        if let data = try? JSONEncoder().encode(new) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
