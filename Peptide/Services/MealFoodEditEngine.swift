import Foundation

/// The arithmetic behind editing the foods of a logged meal: the
/// plus/minus nudge, adding a searched food and scaling the list.
enum MealFoodEditEngine {
    /// Small amounts move in fives, a normal portion in tens, a big one
    /// in twenty-fives, so a few taps always reach the amount meant.
    static func step(for grams: Double) -> Double {
        switch grams {
        case ..<50: 5
        case ..<500: 10
        default: 25
        }
    }

    /// The next amount up or down, snapped to the step grid so 183 g goes
    /// to 190 g, not 193 g, and kept inside `range`.
    static func nudged(
        _ grams: Double, up: Bool, in range: ClosedRange<Double> = FoodPortionInput.gramsRange
    ) -> Double {
        // Stepping down from a boundary uses the finer step below it, so
        // 50 g goes to 45 g, not 40 g.
        let step = step(for: up ? grams : max(grams - 0.001, 0))
        let next = up
            ? ((grams / step).rounded(.down) + 1) * step
            : ((grams / step).rounded(.up) - 1) * step
        return min(max(next, range.lowerBound), range.upperBound)
    }

    /// A label serving when the product has one in range, else 100 g,
    /// the amount its nutrition is quoted for.
    static func defaultGrams(
        for product: ScannedProduct, in range: ClosedRange<Double> = FoodPortionInput.gramsRange
    ) -> Double {
        guard let serving = product.servingGrams, serving.isFinite, range.contains(serving) else { return 100 }
        return serving
    }

    /// A searched food as a meal component. The id is fresh so the same
    /// product can sit in a meal twice without two rows sharing one id.
    static func component(from product: ScannedProduct, grams: Double, id: String = UUID().uuidString) -> MealFoodComponent {
        MealFoodComponent(
            id: id, name: product.name, grams: grams,
            servingGrams: product.servingGrams, servingLabel: product.servingSizeText,
            per100g: product.per100g, sourceID: product.barcode, isDrink: product.isDrink
        )
    }

    static func scaled(_ components: [MealFoodComponent], by factor: Double) -> [MealFoodComponent] {
        components.map { original in
            var copy = original
            copy.grams *= factor
            return copy
        }
    }
}
