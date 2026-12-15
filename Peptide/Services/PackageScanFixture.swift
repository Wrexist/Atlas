#if DEBUG
import Foundation

/// Screenshot-mode stand-in for "Scan packages": every barcode resolves to
/// one Greek yoghurt package, and the review fixture becomes a yoghurt
/// bowl, so a UI test can show the match without the camera or network.
enum PackageScanFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--package-scan-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    static func product(now: Date = Date()) -> ScannedProduct {
        ScannedProduct(
            barcode: "7300000000011",
            name: "Grekisk yoghurt 10 %",
            brand: "Mejeriet",
            imageURL: nil,
            servingSizeText: "150 g",
            servingGrams: 150,
            packageGrams: 1000,
            per100g: .init(calories: 119, proteinG: 3.6, carbsG: 4.1, fatG: 10, fiberG: 0, sugarsG: 4.1),
            nutriScore: "c",
            novaGroup: 1,
            fetchedAt: now
        )
    }

    private static var fridgeSeeded = false

    /// Three products at home with label values, the granola among them,
    /// so the sheet's fridge list has something to offer.
    @MainActor
    static func seedFridgeIfRequested(now: Date = Date()) {
        guard isRequested, !fridgeSeeded else { return }
        fridgeSeeded = true
        func product(_ name: String, _ brand: String?, _ kcal: Double, _ protein: Double, _ carbs: Double, _ fat: Double)
            -> FridgeProduct {
            var product = FridgeProduct(name: name, brand: brand, amount: "500 g")
            product.per100g = .init(calories: kcal, proteinG: protein, carbsG: carbs, fatG: fat, fiberG: nil, sugarsG: nil)
            return product
        }
        let products = [
            product("Rostad granola", "Kvarnen", 452, 10, 60, 17),
            product("Frysta blåbär", nil, 44, 0.7, 7.6, 0.6),
            product("Kvarg naturell", "Mejeriet", 63, 11, 4, 0.2),
        ]
        let items = products.map { FridgeItem(productID: $0.id, place: .fridge, addedAt: now) }
        FridgeStore.shared.restore(products: products, items: items)
    }

    /// The photo scan's guesses: the yoghurt estimated low, as a photo
    /// can't tell 10 % from 2 %.
    static func scannedItems() -> [EditableFoodItem] {
        [
            ("Greek yogurt", "1 bowl", 200.0, 146, 8, 9, 8),
            ("Granola", "1 handful", 45.0, 203, 4, 29, 8),
            ("Blueberries", "1 handful", 60.0, 34, 0, 8, 0),
        ].map { name, label, grams, kcal, protein, carbs, fat in
            EditableFoodItem(from: .init(name: name, quantityLabel: label, grams: grams, calories: kcal,
                                         proteinG: protein, carbsG: carbs, fatG: fat, confidence: 0.85))
        }
    }
}
#endif
