import Foundation

/// The recipe library's filters: one meal category, any number of quick
/// toggles (meal prep, simple, quick, high protein) and a sort order. Pure,
/// so the library view only holds a `RecipeQuery` and renders the result.
enum RecipeBrowseEngine {
    /// At most this many ingredients to buy counts as "simple".
    static let simpleIngredientLimit = 7
    /// What a Swedish kitchen already has: oil, butter, onion, garlic,
    /// stock, mustard. They make a dish taste right without making it
    /// harder to shop for or cook, so "simple" doesn't count them.
    static let pantryStaples: Set<String> = [
        "garlic", "onion", "yellow onion", "shallot", "rapeseed oil", "olive oil", "butter", "lemon",
        "tomato paste", "dijon mustard", "soy sauce", "vinegar", "honey", "sugar", "flour", "cornstarch",
        "chicken stock", "beef stock", "vegetable stock", "fish stock", "veal fond", "chicken fond",
    ]
    /// At most this many minutes counts as "quick".
    static let quickMinuteLimit = 30
    /// A simple recipe also fits in about half an hour.
    static let simpleMinuteLimit = 35
    /// At least this much protein per serving counts as "high protein".
    static let highProteinGrams = 40.0

    static func apply(
        _ query: RecipeQuery,
        to recipes: [LibraryRecipe],
        favorites: Set<String>,
        search: String
    ) -> [LibraryRecipe] {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = recipes.filter { recipe in
            query.category.matches(recipe, favorites: favorites)
                && query.toggles.allSatisfy { $0.matches(recipe) }
                && RecipeLibraryEngine.matches(recipe, query: text)
        }
        return sorted(matching, by: query.sort)
    }

    static func isSimple(_ recipe: LibraryRecipe) -> Bool {
        recipe.ingredients.filter { !pantryStaples.contains($0.pantryKey) }.count <= simpleIngredientLimit
            && recipe.minutes <= simpleMinuteLimit
    }

    /// Stable: ties keep library order, so the grid does not reshuffle.
    static func sorted(_ recipes: [LibraryRecipe], by sort: RecipeSort) -> [LibraryRecipe] {
        let indexed = Array(recipes.enumerated())
        let ordered: [(offset: Int, element: LibraryRecipe)]
        switch sort {
        case .library:
            return recipes
        case .quickest:
            ordered = indexed.sorted { ($0.element.minutes, $0.offset) < ($1.element.minutes, $1.offset) }
        case .mostProtein:
            ordered = indexed.sorted { ($1.element.proteinG, $0.offset) < ($0.element.proteinG, $1.offset) }
        case .fewestCalories:
            ordered = indexed.sorted { ($0.element.calories, $0.offset) < ($1.element.calories, $1.offset) }
        }
        return ordered.map(\.element)
    }

    /// Simple lunch and dinner boxes, most protein first: the library's
    /// first shelf. Prep-ahead breakfasts stay out, a box is a main meal.
    static func simpleMealPrep(in recipes: [LibraryRecipe]) -> [LibraryRecipe] {
        let boxes = recipes.filter {
            $0.mealPrep && isSimple($0) && ($0.category == .lunch || $0.category == .dinner)
        }
        return sorted(boxes, by: .mostProtein)
    }

    /// Quick dinners, cook-and-eat or boxed.
    static func quickDinners(in recipes: [LibraryRecipe]) -> [LibraryRecipe] {
        sorted(recipes.filter { $0.category == .dinner && RecipeToggle.quick.matches($0) }, by: .quickest)
    }
}

struct RecipeQuery: Hashable {
    var category: RecipeCategoryFilter = .all
    var toggles: Set<RecipeToggle> = []
    var sort: RecipeSort = .library

    /// Nothing narrows the list, so the library shows its shelves.
    var isDefault: Bool { category == .all && toggles.isEmpty }
}

/// One meal slot, or favourites. Single choice: a recipe is one category.
enum RecipeCategoryFilter: String, CaseIterable, Identifiable, Hashable {
    case all, favorites, breakfast, lunch, dinner, snack

    var id: String { rawValue }

    func matches(_ recipe: LibraryRecipe, favorites: Set<String>) -> Bool {
        switch self {
        case .all:       true
        case .favorites: favorites.contains(recipe.id)
        case .breakfast: recipe.category == .breakfast
        case .lunch:     recipe.category == .lunch
        case .dinner:    recipe.category == .dinner
        case .snack:     recipe.category == .snack
        }
    }
}

/// Quick filters that stack: "simple meal prep with lots of protein".
enum RecipeToggle: String, CaseIterable, Identifiable, Hashable {
    case mealPrep, simple, quick, highProtein

    var id: String { rawValue }

    func matches(_ recipe: LibraryRecipe) -> Bool {
        switch self {
        case .mealPrep:    recipe.mealPrep
        case .simple:      RecipeBrowseEngine.isSimple(recipe)
        case .quick:       recipe.minutes <= RecipeBrowseEngine.quickMinuteLimit
        case .highProtein: recipe.proteinG >= RecipeBrowseEngine.highProteinGrams
        }
    }
}

enum RecipeSort: String, CaseIterable, Identifiable, Hashable {
    case library, quickest, mostProtein, fewestCalories

    var id: String { rawValue }
}
