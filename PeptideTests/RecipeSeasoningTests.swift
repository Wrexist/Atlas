import XCTest
@testable import Peptide

final class RecipeSeasoningTests: XCTestCase {

    private let english = Locale(identifier: "en")
    private let swedish = Locale(identifier: "sv")

    private var library: [LibraryRecipe] { RecipeLibraryEngine.bundled }

    private func seasoning(_ amount: Double, unit: LibraryRecipe.Seasoning.Unit = .ml, optional: Bool = false, step: Int = 0) -> LibraryRecipe.Seasoning {
        LibraryRecipe.Seasoning(
            name: "Salt", nameSV: "Salt", amount: amount, unit: unit, step: step, optional: optional, pantryKey: "salt"
        )
    }

    // MARK: - Library content

    func test_library_everyRecipeHasValidSeasonings() {
        for recipe in library {
            let keys = recipe.seasonings.map(\.pantryKey)
            XCTAssertEqual(Set(keys).count, keys.count, "\(recipe.id) lists a seasoning twice")
            XCTAssertLessThanOrEqual(recipe.seasonings.filter(\.optional).count, 2, recipe.id)
            for seasoning in recipe.seasonings {
                XCTAssertGreaterThan(seasoning.amount, 0, "\(recipe.id) \(seasoning.name)")
                XCTAssertTrue(recipe.steps.indices.contains(seasoning.step), "\(recipe.id) \(seasoning.name)")
                XCTAssertFalse(seasoning.nameSV.isEmpty, recipe.id)
            }
        }
    }

    func test_library_mostRecipesAreSeasoned() {
        let seasoned = library.filter { !$0.seasonings.isEmpty }.count
        XCTAssertGreaterThan(Double(seasoned) / Double(library.count), 0.95)
    }

    func test_library_chiliIsNeverRequired() {
        for recipe in library {
            XCTAssertFalse(recipe.requiredSeasonings.contains { $0.pantryKey.contains("chili") }, recipe.id)
        }
    }

    func test_library_aStepThatSaltsListsSalt() {
        for recipe in library where recipe.stepsSV.contains(where: { $0.lowercased().contains(" salt") }) {
            XCTAssertTrue(recipe.seasonings.contains { $0.pantryKey.hasSuffix("salt") }, recipe.id)
        }
    }

    func test_library_seasoningIsNotAlsoAnIngredient() {
        for recipe in library {
            let ingredientKeys = Set(recipe.ingredients.map(\.pantryKey))
            for seasoning in recipe.seasonings {
                XCTAssertFalse(ingredientKeys.contains(seasoning.pantryKey), "\(recipe.id) \(seasoning.pantryKey)")
            }
        }
    }

    // MARK: - Amounts

    func test_seasoningAmount_swedishPicksTheFamiliarSpoon() {
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(seasoning(1.25), servings: 4, locale: swedish), "1 tsk")
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(seasoning(0.625), servings: 4, locale: swedish), "½ tsk")
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(seasoning(0.5), servings: 4, locale: swedish), "2 krm")
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(seasoning(5), servings: 4, locale: swedish), "1½ msk")
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(seasoning(0.1), servings: 1, locale: swedish), "½ krm")
    }

    func test_seasoningAmount_englishUsesTeaspoonsAndAPinch() {
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(seasoning(0.625), servings: 4, locale: english), "½ tsp")
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(seasoning(1.875), servings: 4, locale: english), "1½ tsp")
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(seasoning(5), servings: 3, locale: english), "1 tbsp")
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(seasoning(0.5), servings: 1, locale: english), "a pinch")
    }

    func test_seasoningAmount_piecesRoundUpToAWholeOne() {
        let bayLeaf = seasoning(0.25, unit: .piece)
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(bayLeaf, servings: 1, locale: swedish), "1 st")
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(bayLeaf, servings: 4, locale: english), "1")
        XCTAssertEqual(RecipeLibraryEngine.seasoningAmount(bayLeaf, servings: 6, locale: english), "2")
    }

    // MARK: - Steps

    func test_steps_listEachSeasoningOnItsStepAndMarkOptionalOnes() throws {
        let recipe = try XCTUnwrap(library.first { recipe in
            recipe.seasonings.contains(where: \.optional) && recipe.seasonings.contains { !$0.optional }
        })
        let steps = RecipeStepEngine.steps(for: recipe, servings: recipe.servings, locale: swedish)
        for seasoning in recipe.seasonings {
            let listed = try XCTUnwrap(steps[seasoning.step].ingredients.first { $0.name == seasoning.nameSV }, recipe.id)
            XCTAssertEqual(listed.isOptional, seasoning.optional)
            XCTAssertEqual(listed.amount, RecipeLibraryEngine.seasoningAmount(seasoning, servings: recipe.servings, locale: swedish))
        }
    }
}
