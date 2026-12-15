import Foundation

/// One recipe from the bundled library (`recipe-library.json`). Unlike the
/// user's own `Recipe`, which points at foods in their library, this carries
/// its own per-serving nutrition, so it logs and ranks without any lookup.
/// Content ships in English and Swedish; pick with `localized(_:_:locale:)`.
struct LibraryRecipe: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let nameSV: String
    let category: MealCategory
    let mealPrep: Bool
    let minutes: Int
    /// Portions the recipe as written makes. Ingredient grams are per serving.
    let servings: Int
    /// Days a meal-prep box keeps in the fridge; nil for cook-and-eat recipes.
    let fridgeDays: Int?
    let tags: [String]
    let ingredients: [Ingredient]
    /// Salt, pepper, spices and herbs: measured by the spoon, not weighed,
    /// so kept apart from `ingredients` and out of the gram-based maths.
    var seasonings: [Seasoning] = []
    let steps: [String]
    let stepsSV: [String]
    let calories: Int
    let proteinG: Double
    let carbsG: Double
    let fatG: Double
    let fiberG: Double
    let micros: Micros
    /// Asset-catalog name of the plated photo, `recipe-<id>`. May not exist yet.
    let image: String

    struct Ingredient: Codable, Hashable, Sendable {
        let name: String
        let nameSV: String
        /// Grams for one serving.
        let grams: Double
        /// Lowercase singular English name, the key the pantry stores.
        let pantryKey: String

        enum CodingKeys: String, CodingKey {
            case name, grams, pantryKey
            case nameSV = "name_sv"
        }
    }

    struct Seasoning: Codable, Hashable, Sendable {
        enum Unit: String, Codable, Sendable {
            /// Spoon measures: 1 krm = 1 ml, 1 tsk = 5 ml, 1 msk = 15 ml.
            case ml
            /// Counted whole: a bay leaf, a garlic clove.
            case piece
        }

        let name: String
        let nameSV: String
        /// Amount for one serving, in `unit`.
        let amount: Double
        let unit: Unit
        /// The step it goes in at, from 0.
        let step: Int
        /// Adds something but the dish works without it.
        let optional: Bool
        let pantryKey: String

        enum CodingKeys: String, CodingKey {
            case name, amount, unit, step, optional, pantryKey
            case nameSV = "name_sv"
        }
    }

    /// Per serving. Sodium includes the salt the recipe calls for, not the
    /// optional seasonings.
    struct Micros: Codable, Hashable, Sendable {
        let sodiumMg: Double
        let potassiumMg: Double
        let ironMg: Double
        let calciumMg: Double
        let vitaminDUg: Double
        let vitaminB12Ug: Double
    }

    enum CodingKeys: String, CodingKey {
        case id, name, category, mealPrep, minutes, servings, fridgeDays, tags, ingredients, seasonings, steps
        case calories, proteinG, carbsG, fatG, fiberG, micros, image
        case nameSV = "name_sv"
        case stepsSV = "steps_sv"
    }

    var isHighProtein: Bool { tags.contains("high-protein") }

    var requiredSeasonings: [Seasoning] { seasonings.filter { !$0.optional } }

    /// Distinct pantry keys, in recipe order.
    var pantryKeys: [String] {
        var seen: Set<String> = []
        return ingredients.map(\.pantryKey).filter { seen.insert($0).inserted }
    }

    func displayName(locale: Locale) -> String {
        Self.isSwedish(locale) ? nameSV : name
    }

    func displaySteps(locale: Locale) -> [String] {
        Self.isSwedish(locale) && stepsSV.count == steps.count ? stepsSV : steps
    }

    static func isSwedish(_ locale: Locale) -> Bool {
        locale.language.languageCode?.identifier == "sv"
    }
}

extension LibraryRecipe.Ingredient {
    func displayName(locale: Locale) -> String {
        LibraryRecipe.isSwedish(locale) ? nameSV : name
    }
}

extension LibraryRecipe.Seasoning {
    func displayName(locale: Locale) -> String {
        LibraryRecipe.isSwedish(locale) ? nameSV : name
    }
}
