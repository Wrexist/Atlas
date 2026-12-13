import Foundation

/// Pairs a scanned package with the food the photo scan found for it, so
/// the package's exact label values replace the estimate while the amount
/// the scan saw on the plate stays.
enum PackageMatchEngine {
    /// Words in a scanned name that say nothing about which food it is.
    private static let fillerWords: Set<String> = [
        "with", "and", "med", "och", "the", "of", "på", "i", "a", "en", "ett",
    ]

    /// How well a package's name and brand describe one scanned food:
    /// zero when no word of the food's name matches.
    static func score(product: ScannedProduct, item: EditableFoodItem) -> Int {
        let productWords = SmartFoodSearchEngine.words(product.name) + SmartFoodSearchEngine.words(product.brand ?? "")
        guard !productWords.isEmpty else { return 0 }
        let itemWords = Set(names(of: item).flatMap(SmartFoodSearchEngine.words))
            .filter { $0.count >= 3 && !fillerWords.contains($0) }
        return itemWords.reduce(0) { total, itemWord in
            let best = productWords.map {
                max(SmartFoodSearchEngine.wordScore(itemWord, $0), SmartFoodSearchEngine.wordScore($0, itemWord))
            }.max() ?? 0
            return total + best
        }
    }

    /// The included, not yet package-matched food this package most likely
    /// is. With no name match, the only such food when there is just one;
    /// otherwise nil, and the person picks.
    static func bestMatch(for product: ScannedProduct, in items: [EditableFoodItem]) -> UUID? {
        let open = items.filter(\.takesPackage)
        let scored = open.map { (id: $0.id, score: score(product: product, item: $0)) }
        if let best = scored.max(by: { $0.score < $1.score }), best.score > 0 { return best.id }
        return open.count == 1 ? open.first?.id : nil
    }

    /// The scanner's own name too, so a food the person renamed still
    /// matches what the photo showed.
    private static func names(of item: EditableFoodItem) -> [String] {
        [item.replacedName ?? item.name, item.aiName ?? ""]
    }

    /// Whether the package's label can stand in for the estimate. Open Food
    /// Facts fills a missing macro or energy row with 0, so a record whose
    /// energy and macros disagree is incomplete, not exact. Drinks only
    /// need energy: alcohol carries calories no macro accounts for.
    static func labelIsComplete(_ product: ScannedProduct) -> Bool {
        guard product.hasNutrition else { return false }
        let label = product.per100g
        let fromMacros = 4 * (label.proteinG + label.carbsG) + 9 * label.fatG
        guard label.calories > 0 else { return fromMacros < 5 }
        if product.isDrink == true { return true }
        return fromMacros >= label.calories * 0.5 && fromMacros <= label.calories * 2 + 20
    }

    /// The package as a new food on the plate, at one label serving or
    /// 100 g, for something the photo scan missed.
    static func newItem(from product: ScannedProduct) -> EditableFoodItem {
        let grams = MealFoodEditEngine.defaultGrams(for: product)
        let factor = grams / 100
        let scanned = MealScannerService.ScannedFoodItem(
            name: product.name,
            quantityLabel: product.servingSizeText ?? "",
            grams: grams,
            calories: Int((product.per100g.calories * factor).rounded()),
            proteinG: Int((product.per100g.proteinG * factor).rounded()),
            carbsG: Int((product.per100g.carbsG * factor).rounded()),
            fatG: Int((product.per100g.fatG * factor).rounded()),
            confidence: 1,
            brand: product.brand,
            per100g: product.per100g
        )
        var item = EditableFoodItem(from: scanned)
        item.usePackage(product)
        return item
    }
}

// MARK: - From the fridge

extension PackageMatchEngine {
    /// A fridge product as a package, keyed by its barcode when it has one.
    static func product(from fridge: FridgeProduct, now: Date) -> ScannedProduct? {
        guard let per100g = fridge.per100g else { return nil }
        return ScannedProduct(
            barcode: fridge.barcode ?? "fridge:\(fridge.id.uuidString)", name: fridge.name, brand: fridge.brand,
            imageURL: fridge.imageURL, servingSizeText: nil, servingGrams: nil, packageGrams: nil,
            per100g: per100g, nutriScore: nil, novaGroup: nil, fetchedAt: now,
            isDrink: isLiquid(fridge.amount) ? true : nil
        )
    }

    /// "1 l", "33 cl", "500 ml": a printed amount in a liquid unit.
    static func isLiquid(_ amount: String?) -> Bool {
        guard let unit = amount?.lowercased().split(whereSeparator: { !$0.isLetter }).last else { return false }
        return ["l", "dl", "cl", "ml"].contains(String(unit))
    }

    /// What is at home with complete label values, those that look like a
    /// food on the plate first, without the ones already used here.
    static func fridgePicks(
        _ products: [FridgeProduct], in items: [EditableFoodItem], now: Date, limit: Int = 6
    ) -> [ScannedProduct] {
        let used = Set(items.compactMap(\.packageBarcode))
        let open = items.filter(\.takesPackage)
        let candidates = products.compactMap { product(from: $0, now: now) }
            .filter { labelIsComplete($0) && !used.contains($0.barcode) }
        let scored = candidates.map { product in
            (product, open.map { score(product: product, item: $0) }.max() ?? 0)
        }
        return scored
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name.localizedStandardCompare($1.0.name) == .orderedAscending }
            .prefix(limit)
            .map(\.0)
    }
}

// MARK: - Remembered packages

extension PackageMatchEngine {
    static func key(_ name: String) -> String { SmartFoodSearchEngine.words(name).joined(separator: " ") }

    /// What to remember about a logged food from a package: the package as
    /// the review knew it, under the scanner's name and the package's.
    static func memoryEntry(for item: EditableFoodItem, now: Date) -> PackageMemory.Entry? {
        guard item.include, let barcode = item.packageBarcode else { return nil }
        let product = ScannedProduct(
            barcode: barcode, name: item.name, brand: item.brand, imageURL: nil,
            servingSizeText: item.replacementServingLabel, servingGrams: item.replacementServingGrams,
            packageGrams: nil, per100g: item.per100g, nutriScore: nil, novaGroup: nil, fetchedAt: now,
            isDrink: item.replacementIsDrink
        )
        let keys = Array(Set([item.aiName, item.replacedName, item.name].compactMap { $0 }.map(key)))
            .filter { !$0.isEmpty }.sorted()
        return keys.isEmpty ? nil : PackageMemory.Entry(keys: keys, product: product, date: now)
    }

    /// Newest first; a food scanned again under the same name or barcode
    /// replaces its older package.
    static func merged(_ fresh: [PackageMemory.Entry], into old: [PackageMemory.Entry], limit: Int) -> [PackageMemory.Entry] {
        var result = fresh
        for entry in old where !result.contains(where: {
            $0.product.barcode == entry.product.barcode || !Set($0.keys).isDisjoint(with: entry.keys)
        }) {
            result.append(entry)
        }
        return Array(result.prefix(limit))
    }

    /// The remembered package for each food that goes by one of its names.
    /// A food already on its own package, or already grounded on My Foods,
    /// is left alone.
    static func applyingRemembered(_ entries: [PackageMemory.Entry], to items: [EditableFoodItem]) -> [EditableFoodItem] {
        guard !entries.isEmpty else { return items }
        return items.map { item in
            guard item.packageBarcode == nil, item.replacementSourceID == nil, item.verifiedBy != .myFoods else { return item }
            let names = Set([item.aiName, item.name].compactMap { $0 }.map(key))
            guard let entry = entries.first(where: { !names.isDisjoint(with: $0.keys) }) else { return item }
            var remembered = item
            remembered.usePackage(entry.product)
            remembered.packageFromMemory = true
            return remembered
        }
    }
}

extension EditableFoodItem {
    /// Swaps in a scanned package's label values and keeps the amount the
    /// photo scan estimated.
    /// A package that doesn't say whether it's a drink keeps the row's
    /// reading, so a scanned drink still counts as water.
    mutating func usePackage(_ product: ScannedProduct) {
        let wasDrink = isDrink
        replace(with: product)
        packageBarcode = product.barcode
        if product.isDrink == nil { replacementIsDrink = wasDrink }
    }

    /// Still open to a package scan: no package yet, or only one the app
    /// remembered, which a fresh scan should be able to correct.
    var takesPackage: Bool { include && (packageBarcode == nil || packageFromMemory == true) }
}
