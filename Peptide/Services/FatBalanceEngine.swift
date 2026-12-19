import Foundation

/// A day's saturated and unsaturated fat from its logged foods, set
/// against the guideline that saturated fat stays under a tenth of the
/// energy (WHO, Nordic Nutrition Recommendations 2023). The balance is
/// worked out only over foods that state both fats and their energy, so
/// a gap in the labels never reads as a low intake.
enum FatBalanceEngine {

    /// Saturated fat as a share of energy that the guideline stays under.
    static let saturatedLimitShare = 0.10
    private static let kcalPerGramFat = 9.0

    struct Balance: Equatable, Sendable {
        let saturatedG: Double
        let unsaturatedG: Double
        /// Energy of the counted foods only, so the share is not biased low.
        let countedKcal: Double
        let countedFoods: Int
        /// Foods (or meals without food detail) left out for missing data.
        let missingFoods: Int
        /// True when any counted unsaturated amount is fat minus saturated,
        /// which also holds the trans fat.
        let isUnsaturatedEstimate: Bool

        /// Saturated fat's share of the counted energy, 0...; nil without energy.
        var saturatedShareOfEnergy: Double? {
            countedKcal > 0 ? saturatedG * FatBalanceEngine.kcalPerGramFat / countedKcal : nil
        }
    }

    /// The balance over `entries`; nil when no food states both fats.
    static func balance(_ entries: [MealEntry]) -> Balance? {
        var saturated = 0.0, unsaturated = 0.0, kcal = 0.0
        var counted = 0, missing = 0, estimate = false
        for entry in entries {
            guard let foods = entry.components, !foods.isEmpty else { missing += 1; continue }
            for food in foods {
                guard
                    let sat = NutritionFactsEngine.amount(.saturatedFat, per100g: food.per100g, grams: food.grams),
                    let unsat = NutritionFactsEngine.amount(.unsaturatedFat, per100g: food.per100g, grams: food.grams),
                    let energy = NutritionFactsEngine.amount(.energy, per100g: food.per100g, grams: food.grams)
                else { missing += 1; continue }
                saturated += sat
                unsaturated += unsat
                kcal += energy
                counted += 1
                estimate = estimate || NutritionFactsEngine.isEstimate(.unsaturatedFat, in: food.per100g)
            }
        }
        guard counted > 0, saturated.isFinite, unsaturated.isFinite, kcal.isFinite else { return nil }
        return Balance(
            saturatedG: saturated, unsaturatedG: unsaturated, countedKcal: kcal,
            countedFoods: counted, missingFoods: missing, isUnsaturatedEstimate: estimate
        )
    }
}
