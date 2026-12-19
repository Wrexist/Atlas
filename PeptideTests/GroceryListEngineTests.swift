import XCTest
@testable import Peptide

final class GroceryListEngineTests: XCTestCase {

    private typealias Engine = GroceryListEngine

    private func food(
        _ name: String,
        components: [MealFoodComponent]? = nil,
        servingLabel: String? = nil
    ) -> MealPlanEngine.Food {
        MealPlanEngine.Food(
            id: "custom:\(name)",
            name: name,
            calories: 300,
            proteinG: 20,
            carbsG: 0,
            fatG: 0,
            slots: [],
            source: .custom,
            sourceID: "custom:\(name)",
            components: components,
            servingLabel: servingLabel
        )
    }

    private func component(_ name: String, grams: Double) -> MealFoodComponent {
        MealFoodComponent(
            id: name,
            name: name,
            grams: grams,
            servingGrams: nil,
            servingLabel: nil,
            per100g: .zero,
            sourceID: nil
        )
    }

    private func plan(_ meals: [MealPlanEngine.PlannedMeal]) -> MealPlanEngine.Plan {
        MealPlanEngine.Plan(meals: meals, targetCalories: 2000, targetProteinG: 150)
    }

    /// Grams (or base units) per normalised name, summed.
    private func totals(_ ingredients: [Engine.Ingredient]) -> [String: Double] {
        ingredients.reduce(into: [:]) { result, ingredient in
            result[ingredient.name.lowercased(), default: 0] += ingredient.amount * ingredient.unit.toBase
        }
    }

    // MARK: - From the meal plan

    func test_planWithComponents_scalesGramsByPortionAndDays() {
        let breakfast = MealPlanEngine.PlannedMeal(
            slot: .breakfast,
            food: food("Gröt", components: [component("Havregryn", grams: 60), component("Mjölk", grams: 200)]),
            portion: 1.5
        )
        let snack = MealPlanEngine.PlannedMeal(
            slot: .snack,
            food: food("Havregryn", components: [component("havregryn", grams: 40)]),
            portion: 1
        )

        let totals = totals(Engine.ingredients(from: plan([breakfast, snack]), days: 7))

        XCTAssertEqual(totals["havregryn"], (60 * 1.5 + 40) * 7)
        XCTAssertEqual(totals["mjölk"], 200 * 1.5 * 7)
    }

    func test_planWithoutComponents_usesServingLabelOrCountsPortions() {
        let juice = MealPlanEngine.PlannedMeal(slot: .breakfast, food: food("Juice", servingLabel: "2 dl"), portion: 1)
        let bar = MealPlanEngine.PlannedMeal(slot: .snack, food: food("Proteinbar", servingLabel: "1 bar"), portion: 2)

        let ingredients = Engine.ingredients(from: plan([juice, bar]), days: 3)

        XCTAssertEqual(ingredients.first { $0.name == "Juice" }?.unit.measure, .volume)
        XCTAssertEqual(totals(ingredients)["juice"], 600)
        XCTAssertEqual(ingredients.first { $0.name == "Proteinbar" }?.unit, .portion)
        XCTAssertEqual(totals(ingredients)["proteinbar"], 6)
    }

    func test_plannedLibraryDish_listsItsIngredientsNotTheDish() {
        let curry = LibraryRecipe(
            id: "curry", name: "Chicken curry", nameSV: "Kycklingcurry", category: .dinner, mealPrep: false,
            minutes: 30, servings: 2, fridgeDays: nil, tags: [],
            ingredients: [
                LibraryRecipe.Ingredient(name: "Chicken breast", nameSV: "Kycklingbröst", grams: 300, pantryKey: "chicken"),
                LibraryRecipe.Ingredient(name: "Rice", nameSV: "Ris", grams: 100, pantryKey: "rice"),
            ],
            steps: ["Cook."], stepsSV: ["Koka."], calories: 500, proteinG: 40, carbsG: 50, fatG: 10, fiberG: 2,
            micros: LibraryRecipe.Micros(sodiumMg: 0, potassiumMg: 0, ironMg: 0, calciumMg: 0, vitaminDUg: 0, vitaminB12Ug: 0),
            image: "recipe-curry"
        )
        var dish = component("Chicken curry", grams: 200)
        dish.id = "recipe:curry"
        let dinner = MealPlanEngine.PlannedMeal(slot: .dinner, food: food("Chicken curry", components: [dish]), portion: 1)

        let totals = totals(Engine.ingredients(
            from: plan([dinner]), days: 1, recipes: [curry], locale: Locale(identifier: "en")
        ))

        XCTAssertNil(totals["chicken curry"])
        XCTAssertEqual(totals["chicken breast"] ?? 0, 150, accuracy: 0.001)
        XCTAssertEqual(totals["rice"] ?? 0, 50, accuracy: 0.001)
    }

    func test_boxLunches_buyTheLunchOnlyForDaysWithoutABox() {
        let lunch = MealPlanEngine.PlannedMeal(slot: .lunch, food: food("Lunch", components: [component("Pasta", grams: 100)]), portion: 1)
        let dinner = MealPlanEngine.PlannedMeal(slot: .dinner, food: food("Dinner", components: [component("Lax", grams: 150)]), portion: 1)

        let threeDays = totals(Engine.ingredients(from: plan([lunch, dinner]), days: 3, boxLunches: 2))
        let allBoxed = Engine.ingredients(from: plan([lunch, dinner]), days: 3, boxLunches: 5)

        XCTAssertEqual(threeDays["pasta"], 100)
        XCTAssertEqual(threeDays["lax"], 450, "boxes stand in for lunch only")
        XCTAssertEqual(allBoxed.map(\.name), ["Lax"])
    }

    func test_parseQuantity_readsPlainAmountsOnly() {
        XCTAssertEqual(Engine.parseQuantity("150 g")?.amount, 150)
        XCTAssertEqual(Engine.parseQuantity("1,5 l")?.unit, .l)
        XCTAssertEqual(Engine.parseQuantity(" 2DL ")?.amount, 2)
        XCTAssertNil(Engine.parseQuantity("1 cup"))
        XCTAssertNil(Engine.parseQuantity("0 g"))
    }
}
