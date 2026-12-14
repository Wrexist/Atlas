import XCTest
@testable import Peptide

final class RecipeBrowseEngineTests: XCTestCase {

    private func recipe(
        _ id: String,
        category: MealCategory = .dinner,
        mealPrep: Bool = false,
        minutes: Int = 20,
        calories: Int = 500,
        protein: Double = 30,
        ingredientCount: Int = 5
    ) -> LibraryRecipe {
        LibraryRecipe(
            id: id,
            name: id.capitalized,
            nameSV: "\(id) sv",
            category: category,
            mealPrep: mealPrep,
            minutes: minutes,
            servings: mealPrep ? 4 : 1,
            fridgeDays: mealPrep ? 4 : nil,
            tags: [],
            ingredients: (0..<ingredientCount).map {
                LibraryRecipe.Ingredient(name: "Item \($0)", nameSV: "Sak \($0)", grams: 50, pantryKey: "item \($0)")
            },
            steps: ["One", "Two", "Three"],
            stepsSV: ["Ett", "Två", "Tre"],
            calories: calories,
            proteinG: protein,
            carbsG: 50,
            fatG: 10,
            fiberG: 4,
            micros: LibraryRecipe.Micros(sodiumMg: 0, potassiumMg: 0, ironMg: 0, calciumMg: 0, vitaminDUg: 0, vitaminB12Ug: 0),
            image: "recipe-\(id)"
        )
    }

    private func ids(_ query: RecipeQuery, _ recipes: [LibraryRecipe], favorites: Set<String> = [], search: String = "") -> [String] {
        RecipeBrowseEngine.apply(query, to: recipes, favorites: favorites, search: search).map(\.id)
    }

    func test_togglesStack_onlyRecipesMatchingEveryToggleRemain() {
        let recipes = [
            recipe("box-simple", mealPrep: true, ingredientCount: 6),
            recipe("box-long-list", mealPrep: true, ingredientCount: 10),
            recipe("plate-simple", mealPrep: false, ingredientCount: 4),
        ]
        let query = RecipeQuery(toggles: [.mealPrep, .simple])
        XCTAssertEqual(ids(query, recipes), ["box-simple"])
    }

    func test_categoryAndToggle_combine() {
        let recipes = [
            recipe("quick-dinner", category: .dinner, minutes: 25),
            recipe("slow-dinner", category: .dinner, minutes: 60),
            recipe("quick-lunch", category: .lunch, minutes: 15),
        ]
        XCTAssertEqual(ids(RecipeQuery(category: .dinner, toggles: [.quick]), recipes), ["quick-dinner"])
    }

    func test_simple_needsFewIngredientsAndAboutHalfAnHour() {
        XCTAssertTrue(RecipeBrowseEngine.isSimple(recipe("a", minutes: 35, ingredientCount: 7)))
        XCTAssertFalse(RecipeBrowseEngine.isSimple(recipe("b", minutes: 35, ingredientCount: 8)))
        XCTAssertFalse(RecipeBrowseEngine.isSimple(recipe("c", minutes: 45, ingredientCount: 5)))
    }

    func test_highProtein_startsAtFortyGrams() {
        let recipes = [recipe("lean", protein: 39.9), recipe("strong", protein: 40)]
        XCTAssertEqual(ids(RecipeQuery(toggles: [.highProtein]), recipes), ["strong"])
    }

    func test_favorites_showOnlySavedRecipes() {
        let recipes = [recipe("saved"), recipe("other")]
        XCTAssertEqual(ids(RecipeQuery(category: .favorites), recipes, favorites: ["saved"]), ["saved"])
    }

    func test_sortMostProtein_isDescendingAndKeepsLibraryOrderOnTies() {
        let recipes = [recipe("a", protein: 30), recipe("b", protein: 50), recipe("c", protein: 30)]
        XCTAssertEqual(ids(RecipeQuery(sort: .mostProtein), recipes), ["b", "a", "c"])
    }

    func test_sortQuickestAndFewestCalories_ascend() {
        let recipes = [recipe("slow", minutes: 50, calories: 400), recipe("fast", minutes: 10, calories: 700)]
        XCTAssertEqual(ids(RecipeQuery(sort: .quickest), recipes), ["fast", "slow"])
        XCTAssertEqual(ids(RecipeQuery(sort: .fewestCalories), recipes), ["slow", "fast"])
    }

    func test_simple_doesNotCountPantryStaples() {
        let base = recipe("sauce", minutes: 30, ingredientCount: 7)
        let staples = ["garlic", "butter", "chicken stock", "dijon mustard"].map {
            LibraryRecipe.Ingredient(name: $0, nameSV: $0, grams: 5, pantryKey: $0)
        }
        let withStaples = LibraryRecipe(
            id: base.id, name: base.name, nameSV: base.nameSV, category: base.category, mealPrep: base.mealPrep,
            minutes: base.minutes, servings: base.servings, fridgeDays: base.fridgeDays, tags: base.tags,
            ingredients: base.ingredients + staples, steps: base.steps, stepsSV: base.stepsSV,
            calories: base.calories, proteinG: base.proteinG, carbsG: base.carbsG, fatG: base.fatG,
            fiberG: base.fiberG, micros: base.micros, image: base.image
        )
        XCTAssertTrue(RecipeBrowseEngine.isSimple(withStaples))
    }

    func test_simpleMealPrepShelf_isMainMealBoxesMostProteinFirst() {
        let recipes = [
            recipe("lean-box", mealPrep: true, protein: 35),
            recipe("strong-lunch-box", category: .lunch, mealPrep: true, protein: 50),
            recipe("breakfast-jar", category: .breakfast, mealPrep: true, minutes: 10, protein: 60),
            recipe("not-a-box", protein: 70),
        ]
        XCTAssertEqual(RecipeBrowseEngine.simpleMealPrep(in: recipes).map(\.id), ["strong-lunch-box", "lean-box"])
    }

    func test_defaultQuery_isOnlyTheUnfilteredLibrary() {
        XCTAssertTrue(RecipeQuery().isDefault)
        XCTAssertTrue(RecipeQuery(sort: .quickest).isDefault)
        XCTAssertFalse(RecipeQuery(toggles: [.quick]).isDefault)
        XCTAssertFalse(RecipeQuery(category: .dinner).isDefault)
    }

    func test_bundledLibrary_hasAShelfOfSimpleMealPrep() {
        XCTAssertGreaterThanOrEqual(RecipeBrowseEngine.simpleMealPrep(in: RecipeLibraryEngine.bundled).count, 20)
    }
}
