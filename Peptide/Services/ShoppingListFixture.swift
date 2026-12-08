#if DEBUG
import Foundation

/// Screenshot runs only: a week's shop across most aisles, two rows
/// already in the basket and one at home, so the shopping list can be
/// captured mid-trip.
@MainActor
enum ShoppingListFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--shopping-list-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    private static var isSeeded = false

    static func seedIfRequested(locale: Locale) {
        guard isRequested, !isSeeded else { return }
        isSeeded = true
        let swedish = LibraryRecipe.isSwedish(locale)
        let recipe = RecipeLibraryEngine.bundled.first { $0.mealPrep }?.id ?? ""
        let now = Date()
        func entry(
            _ sv: String, _ en: String, key: String? = nil,
            _ quantity: ShoppingQuantity, _ origin: ShoppingEntry.Origin, checkedMinutesAgo: Double? = nil
        ) -> ShoppingEntry {
            ShoppingEntry(
                name: swedish ? sv : en,
                pantryKey: key,
                quantity: quantity,
                origin: origin,
                addedAt: now,
                checkedAt: checkedMinutesAgo.map { now.addingTimeInterval(-$0 * 60) }
            )
        }
        let entries = [
            entry("Kycklingfilé", "Chicken breast", key: "chicken breast", ShoppingQuantity(grams: 1200), .recipe(id: recipe)),
            entry("Matlagningsgrädde", "Cooking cream", key: "cooking cream", ShoppingQuantity(millilitres: 500), .recipe(id: recipe)),
            entry("Gul lök", "Yellow onion", key: "onion", ShoppingQuantity(grams: 300), .recipe(id: recipe)),
            entry("Babyspenat", "Baby spinach", key: "spinach", ShoppingQuantity(grams: 150), .askAtlas),
            entry("Laxfilé", "Salmon fillet", key: "salmon", ShoppingQuantity(grams: 500), .mealPlan),
            entry("Kvarg", "Quark", key: "quark", ShoppingQuantity(grams: 1000), .manual),
            entry("Fetaost", "Feta cheese", key: "feta", ShoppingQuantity(grams: 150), .askAtlas),
            entry("Jasminris", "Jasmine rice", key: "rice", ShoppingQuantity(grams: 600), .recipe(id: recipe)),
            entry("Krossade tomater", "Chopped tomatoes", ShoppingQuantity(pieces: 2), .manual),
            entry("Surdegsbröd", "Sourdough bread", ShoppingQuantity(pieces: 1), .manual),
            entry("Proteinpulver", "Protein powder", ShoppingQuantity(pieces: 1), .manual),
            entry("Frysta hallon", "Frozen raspberries", ShoppingQuantity(grams: 500), .manual),
            entry("Rapsolja", "Rapeseed oil", key: "rapeseed oil", ShoppingQuantity(millilitres: 100), .recipe(id: recipe)),
            entry("Gurka", "Cucumber", key: "cucumber", ShoppingQuantity(pieces: 1), .manual, checkedMinutesAgo: 4),
            entry("Mellanmjölk", "Semi-skimmed milk", ShoppingQuantity(millilitres: 1500), .mealPlan, checkedMinutesAgo: 2),
        ]
        ShoppingListStore.shared.restore(entries)
        if !PantryStore.shared.has("rapeseed oil") { PantryStore.shared.toggle("rapeseed oil") }
    }
}
#endif
