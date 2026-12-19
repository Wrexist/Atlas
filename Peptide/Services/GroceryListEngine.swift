import Foundation

/// What a "Plan my day" plan needs from the shop: every ingredient with
/// its amount, for `ShoppingListStore` to put on the one shopping list,
/// where `ShoppingListEngine` merges and files it by aisle.
///
/// The meal plan is a single planned day, so N days is that day's
/// ingredients times N.
enum GroceryListEngine {

    /// Units an ingredient can arrive in.
    enum Unit: String, CaseIterable, Hashable, Sendable {
        case g, kg, ml, cl, dl, l, portion

        var measure: Measure {
            switch self {
            case .g, .kg: .mass
            case .ml, .cl, .dl, .l: .volume
            case .portion: .portions
            }
        }

        /// Multiplier into the measure's base unit (g, ml, portions).
        var toBase: Double {
            switch self {
            case .g, .ml, .portion: 1
            case .cl: 10
            case .dl: 100
            case .kg, .l: 1000
            }
        }
    }

    enum Measure: Hashable, Sendable {
        case mass, volume, portions
    }

    struct Ingredient: Hashable, Sendable {
        let name: String
        let amount: Double
        let unit: Unit
    }

    // MARK: - From the meal plan

    /// Every ingredient of `plan` for `days` days. A meal with an
    /// ingredient snapshot contributes its components in grams, a library
    /// dish among them as its own ingredients; one without uses its
    /// serving label when that is a plain amount ("150 g", "2 dl"), else
    /// counts portions of the food itself. `boxLunches` of those days eat
    /// a prepped box for lunch, so the plan's lunch is bought only for the
    /// rest.
    static func ingredients(
        from plan: MealPlanEngine.Plan,
        days: Int,
        boxLunches: Int = 0,
        recipes: [LibraryRecipe] = RecipeLibraryEngine.bundled,
        locale: Locale = .current
    ) -> [Ingredient] {
        let dayCount = max(1, days)
        let lunchDays = max(0, dayCount - max(0, boxLunches))
        return plan.meals.flatMap { meal -> [Ingredient] in
            let factor = meal.portion * Double(meal.slot == .lunch ? lunchDays : dayCount)
            guard factor > 0 else { return [] }
            if let components = meal.food.components, !components.isEmpty {
                return components.flatMap { component in
                    recipeIngredients(of: component, factor: factor, recipes: recipes, locale: locale)
                        ?? [Ingredient(name: component.name, amount: component.grams * factor, unit: .g)]
                }
            }
            if let serving = meal.food.servingLabel.flatMap(parseQuantity) {
                return [Ingredient(name: meal.food.name, amount: serving.amount * factor, unit: serving.unit)]
            }
            return [Ingredient(name: meal.food.name, amount: factor, unit: .portion)]
        }
    }

    /// A dish logged from the recipe library is one component named after
    /// the dish ("recipe:<id>"): what to buy is its ingredients, in
    /// proportion to the weight eaten. Nil for any other component.
    private static func recipeIngredients(
        of component: MealFoodComponent,
        factor: Double,
        recipes: [LibraryRecipe],
        locale: Locale
    ) -> [Ingredient]? {
        guard component.id.hasPrefix(recipeComponentPrefix),
              let recipe = recipes.first(where: { recipeComponentPrefix + $0.id == component.id })
        else { return nil }
        let totalGrams = recipe.ingredients.reduce(0) { $0 + $1.grams }
        guard totalGrams > 0 else { return nil }
        let share = component.grams / totalGrams * factor
        return recipe.ingredients.map {
            Ingredient(name: $0.displayName(locale: locale), amount: $0.grams * share, unit: .g)
        }
    }

    private static let recipeComponentPrefix = "recipe:"

    /// "150 g", "1,5 l", "2 dl" → amount and unit; nil for anything else
    /// ("1 cup", "1 bar").
    static func parseQuantity(_ label: String) -> (amount: Double, unit: Unit)? {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: ",", with: ".")
        guard let match = text.wholeMatch(of: #/(\d+(?:\.\d+)?)\s*(kg|g|ml|cl|dl|l)/#),
              let amount = Double(match.1), amount > 0,
              let unit = Unit(rawValue: String(match.2)) else { return nil }
        return (amount, unit)
    }
}
