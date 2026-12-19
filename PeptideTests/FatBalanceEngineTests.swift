import XCTest
@testable import Peptide

final class FatBalanceEngineTests: XCTestCase {

    private let day = Date(timeIntervalSince1970: 1_790_000_000)

    private func food(_ grams: Double, kcal: Double = 200, fat: Double = 10, saturated: Double?) -> MealFoodComponent {
        MealFoodComponent(
            id: UUID().uuidString, name: "Food", grams: grams,
            per100g: .init(calories: kcal, proteinG: 5, carbsG: 10, fatG: fat, fiberG: nil, sugarsG: nil,
                           micros: saturated.map { Micronutrients(saturatedFatG: $0) })
        )
    }

    private func entry(_ components: [MealFoodComponent]?) -> MealEntry {
        MealEntry(date: day, category: .lunch, name: "Meal", calories: 100, proteinG: 5, carbsG: 10, fatG: 3,
                  source: .openFoodFacts, components: components)
    }

    func test_balance_sumsBothFatsAcrossFoodsAndScalesByPortion() throws {
        let balance = try XCTUnwrap(FatBalanceEngine.balance([
            entry([food(100, saturated: 4)]),
            entry([food(50, saturated: 2)]),
        ]))
        XCTAssertEqual(balance.saturatedG, 5, accuracy: 0.0001)
        XCTAssertEqual(balance.unsaturatedG, 10, accuracy: 0.0001)
        XCTAssertEqual(balance.countedFoods, 2)
        XCTAssertEqual(balance.missingFoods, 0)
        XCTAssertTrue(balance.isUnsaturatedEstimate)
    }

    func test_balance_shareOfEnergyUsesOnlyCountedFoods() throws {
        let balance = try XCTUnwrap(FatBalanceEngine.balance([
            entry([food(100, kcal: 450, saturated: 5), food(300, kcal: 900, saturated: nil)]),
        ]))
        XCTAssertEqual(balance.countedKcal, 450, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(balance.saturatedShareOfEnergy), 0.1, accuracy: 0.0001)
        XCTAssertEqual(balance.missingFoods, 1)
    }

    func test_balance_mealWithoutFoodDetailCountsAsMissing() throws {
        let balance = try XCTUnwrap(FatBalanceEngine.balance([entry(nil), entry([food(100, saturated: 3)])]))
        XCTAssertEqual(balance.countedFoods, 1)
        XCTAssertEqual(balance.missingFoods, 1)
    }

    func test_balance_isNilWhenNoFoodStatesTheSplit() {
        XCTAssertNil(FatBalanceEngine.balance([entry([food(100, saturated: nil)])]))
        XCTAssertNil(FatBalanceEngine.balance([]))
    }

    func test_balance_saturatedAboveTotalFatIsLeftOut() {
        XCTAssertNil(FatBalanceEngine.balance([entry([food(100, fat: 2, saturated: 20)])]))
    }

    func test_balance_statedUnsaturatedFatIsNotAnEstimate() throws {
        var stated = food(100, saturated: 4)
        stated.per100g.micros?.unsaturatedFatG = 6
        let balance = try XCTUnwrap(FatBalanceEngine.balance([entry([stated])]))
        XCTAssertFalse(balance.isUnsaturatedEstimate)
        XCTAssertEqual(balance.unsaturatedG, 6, accuracy: 0.0001)
    }
}
