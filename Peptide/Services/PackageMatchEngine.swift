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
        let open = items.filter { $0.include && $0.packageBarcode == nil }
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

extension EditableFoodItem {
    /// Swaps in a scanned package's label values and keeps the amount the
    /// photo scan estimated.
    mutating func usePackage(_ product: ScannedProduct) {
        replace(with: product)
        packageBarcode = product.barcode
    }
}
