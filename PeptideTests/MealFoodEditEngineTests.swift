import XCTest
@testable import Peptide

final class MealFoodEditEngineTests: XCTestCase {

    private func product(servingGrams: Double?) -> ScannedProduct {
        ScannedProduct(
            barcode: "7310865004703", name: "Kvarg", brand: nil, imageURL: nil,
            servingSizeText: nil, servingGrams: servingGrams, packageGrams: 500,
            per100g: ScannedProduct.Nutriments(calories: 60, proteinG: 11, carbsG: 3.5, fatG: 0.2, fiberG: nil, sugarsG: 3.5),
            nutriScore: nil, novaGroup: nil, fetchedAt: Date(timeIntervalSince1970: 0)
        )
    }

    func test_nudgedUp_offGrid_snapsToNextStep() {
        XCTAssertEqual(MealFoodEditEngine.nudged(183, up: true), 190)
        XCTAssertEqual(MealFoodEditEngine.nudged(180, up: true), 190)
    }

    func test_nudgedDown_offGrid_snapsToPreviousStep() {
        XCTAssertEqual(MealFoodEditEngine.nudged(183, up: false), 180)
        XCTAssertEqual(MealFoodEditEngine.nudged(180, up: false), 170)
    }

    func test_nudgedDown_fromStepBoundary_usesFinerStep() {
        XCTAssertEqual(MealFoodEditEngine.nudged(50, up: false), 45)
        XCTAssertEqual(MealFoodEditEngine.nudged(500, up: false), 490)
    }

    func test_nudged_bigPortion_movesInTwentyFives() {
        XCTAssertEqual(MealFoodEditEngine.nudged(500, up: true), 525)
        XCTAssertEqual(MealFoodEditEngine.nudged(540, up: false), 525)
    }

    func test_nudged_atRangeEnds_staysInside() {
        XCTAssertEqual(MealFoodEditEngine.nudged(5, up: false), 5)
        XCTAssertEqual(MealFoodEditEngine.nudged(2000, up: true), 2000)
        XCTAssertEqual(MealFoodEditEngine.nudged(7, up: false), 5)
    }

    func test_defaultGrams_usesLabelServingElseHundred() {
        XCTAssertEqual(MealFoodEditEngine.defaultGrams(for: product(servingGrams: 150)), 150)
        XCTAssertEqual(MealFoodEditEngine.defaultGrams(for: product(servingGrams: nil)), 100)
        XCTAssertEqual(MealFoodEditEngine.defaultGrams(for: product(servingGrams: 5000)), 100)
    }

    func test_component_fromProduct_keepsNutritionAndUsesFreshID() throws {
        let food = MealFoodEditEngine.component(from: product(servingGrams: 150), grams: 200)
        let other = MealFoodEditEngine.component(from: product(servingGrams: 150), grams: 200)
        XCTAssertNotEqual(food.id, other.id)
        XCTAssertEqual(food.sourceID, "7310865004703")
        XCTAssertEqual(try XCTUnwrap(food.macros), LoggableMeal(calories: 120, proteinG: 22, carbsG: 7, fatG: 0))
    }

    func test_scaled_multipliesEveryFood() {
        let foods = [
            MealFoodEditEngine.component(from: product(servingGrams: nil), grams: 100, id: "a"),
            MealFoodEditEngine.component(from: product(servingGrams: nil), grams: 40, id: "b"),
        ]
        XCTAssertEqual(MealFoodEditEngine.scaled(foods, by: 1.5).map(\.grams), [150, 60])
    }
}
