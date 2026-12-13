import Foundation

/// What logging food takes out of the fridge: a recipe's ingredients by
/// their library key, a scanned product by its barcode.
///
/// Conservative on purpose. Only weighed or measured packages are touched,
/// since a recipe's grams say nothing about how many eggs that is, and the
/// freezer is left alone, since nobody cooks straight from it, and so is
/// anything past its date, which the user checks first. Millilitres
/// are taken as grams, close enough for the milk and oil recipes use.
/// Pure: the clock and the calendar are passed in.
enum FridgeDeductEngine {

    struct Need: Equatable, Sendable {
        enum Match: Equatable, Sendable {
            case pantryKey(String)
            case barcode(String)
        }

        let match: Match
        let grams: Double
    }

    /// One row before and after; `after` is nil when it was used up.
    struct Change: Equatable, Sendable {
        let before: FridgeItem
        let after: FridgeItem?
    }

    /// One serving's ingredients that the library maps to a pantry key.
    static func needs(forServingOf recipe: LibraryRecipe) -> [Need] {
        recipe.ingredients.compactMap { ingredient in
            guard !ingredient.pantryKey.isEmpty, ingredient.grams > 0 else { return nil }
            return Need(match: .pantryKey(ingredient.pantryKey), grams: ingredient.grams)
        }
    }

    /// The rows the needs come out of, soonest use-by first, each row
    /// listed once however many needs it served.
    static func changes(
        for needs: [Need],
        items: [FridgeItem],
        products: [UUID: FridgeProduct],
        now: Date,
        calendar: Calendar
    ) -> [Change] {
        var current: [UUID: FridgeItem?] = [:]
        var order: [UUID] = []
        let originals = Dictionary(items.map { ($0.id, $0) }) { first, _ in first }
        let usable = items.filter { item in
            item.place != .freezer && !FridgeEngine.freshness(item.expiresOn, now: now, calendar: calendar).isExpired
        }
        let candidates = FridgeEngine.sorted(usable, products: products)

        for need in needs where need.grams > 0 {
            var remaining = need.grams
            for original in candidates where remaining > FridgeAmountEngine.tolerance {
                guard let product = products[original.productID], matches(product, need.match),
                      let package = FridgeAmountEngine.package(product.amount), package.unit != .piece,
                      let item = current[original.id] ?? original
                else { continue }
                let take = min(remaining, FridgeAmountEngine.left(item, package: package))
                guard take > FridgeAmountEngine.tolerance else { continue }
                if current[original.id] == nil { order.append(original.id) }
                current[original.id] = .some(FridgeAmountEngine.using(take, of: item, package: package))
                remaining -= take
            }
        }
        return order.compactMap { id in
            guard let before = originals[id], let after = current[id] else { return nil }
            return Change(before: before, after: after)
        }
    }

    private static func matches(_ product: FridgeProduct, _ match: Need.Match) -> Bool {
        switch match {
        case .pantryKey(let key): product.pantryKey == key
        case .barcode(let code): !code.isEmpty && product.barcode == code
        }
    }
}
