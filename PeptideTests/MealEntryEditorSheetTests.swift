import XCTest
@testable import Peptide

final class MealEntryEditorSheetTests: XCTestCase {

    private func component(_ id: String, grams: Double, isDrink: Bool? = nil) -> MealFoodComponent {
        MealFoodComponent(
            id: id, name: id, grams: grams, servingGrams: nil, servingLabel: nil,
            per100g: ScannedProduct.Nutriments(calories: 60, proteinG: 4, carbsG: 7, fatG: 2, fiberG: 1.5, sugarsG: 6,
                                               micros: Micronutrients(calciumMg: 120)),
            sourceID: id, isDrink: isDrink
        )
    }

    private let applied = LoggableMeal(calories: 120, proteinG: 8, carbsG: 14, fatG: 4)

    func test_savedComponents_untouchedMacros_keepsComponentsAsIs() {
        let foods = [component("a", grams: 200), component("b", grams: 100)]
        XCTAssertEqual(MealEntryEditorSheet.savedComponents(foods, typed: applied, applied: applied), foods)
    }

    func test_savedComponents_typedMacroOnSingleFood_rescalesAndKeepsLabelData() throws {
        let typed = LoggableMeal(calories: 120, proteinG: 10, carbsG: 14, fatG: 4)
        let saved = try XCTUnwrap(MealEntryEditorSheet.savedComponents(
            [component("drink", grams: 200, isDrink: true)], typed: typed, applied: applied
        )?.first)
        XCTAssertEqual(saved.grams, 200)
        XCTAssertEqual(saved.isDrink, true)
        XCTAssertEqual(saved.per100g.proteinG, 5, accuracy: 0.001)
        XCTAssertEqual(saved.per100g.fiberG, 1.5)
        XCTAssertEqual(saved.per100g.sugarsG, 6)
        XCTAssertEqual(saved.per100g.micros?.calciumMg, 120)
    }

    func test_savedComponents_typedMacroOnSeveralFoods_dropsList() {
        let typed = LoggableMeal(calories: 130, proteinG: 8, carbsG: 14, fatG: 4)
        let foods = [component("a", grams: 200), component("b", grams: 100)]
        XCTAssertNil(MealEntryEditorSheet.savedComponents(foods, typed: typed, applied: applied))
    }
}
