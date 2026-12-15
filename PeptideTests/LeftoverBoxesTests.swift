import XCTest
@testable import Peptide

/// A recipe cooked outside prep: what is left after one serving can go in
/// the fridge as boxes, through the same store prep day uses.
@MainActor
final class LeftoverBoxesTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(day: Int, hour: Int = 19) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func recipe(fridgeDays: Int?) -> LibraryRecipe {
        LibraryRecipe(
            id: "stew", name: "Stew", nameSV: "Gryta", category: .dinner, mealPrep: false,
            minutes: 40, servings: 4, fridgeDays: fridgeDays, tags: [],
            ingredients: [LibraryRecipe.Ingredient(name: "Beans", nameSV: "Bönor", grams: 200, pantryKey: "beans")],
            steps: ["Cook."], stepsSV: ["Koka."], calories: 500, proteinG: 40, carbsG: 50, fatG: 10, fiberG: 6,
            micros: LibraryRecipe.Micros(sodiumMg: 0, potassiumMg: 0, ironMg: 0, calciumMg: 0, vitaminDUg: 0, vitaminB12Ug: 0),
            image: "recipe-stew"
        )
    }

    private func scratchStore(fridgeDays: Int? = 4) -> (WeeklyPrepStore, UserDefaults, String) {
        let suite = "LeftoverBoxesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (WeeklyPrepStore(defaults: defaults, library: [recipe(fridgeDays: fridgeDays)]), defaults, suite)
    }

    func test_leftoverServings_fourCookedOneEaten_isThree() {
        XCTAssertEqual(WeeklyPrepEngine.leftoverServings(cooked: 4), 3)
    }

    func test_leftoverServings_oneServingRecipe_isNil() {
        XCTAssertNil(WeeklyPrepEngine.leftoverServings(cooked: 1))
        XCTAssertNil(WeeklyPrepEngine.leftoverServings(cooked: 0))
    }

    func test_leftoverServings_aboveServingRange_isCapped() {
        XCTAssertEqual(WeeklyPrepEngine.leftoverServings(cooked: 20), WeeklyPrepEngine.servingRange.upperBound - 1)
    }

    func test_addBoxes_libraryRecipe_addsFridgeBatchWithRecipeEatBy() throws {
        let (store, defaults, suite) = scratchStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let cooked = date(day: 14)

        let batch = try XCTUnwrap(store.addBoxes(recipeID: "stew", count: 3, now: cooked, calendar: calendar))

        XCTAssertEqual(batch.count, 3)
        XCTAssertFalse(batch.isFrozen)
        XCTAssertEqual(store.freshBoxes(on: date(day: 15), calendar: calendar).map(\.id), [batch.id])
        let eatBy = WeeklyPrepEngine.eatBy(batch, fridgeDays: 4, calendar: calendar)
        XCTAssertEqual(eatBy, calendar.startOfDay(for: date(day: 18)))
        XCTAssertNil(store.plan(now: cooked, calendar: calendar).preppedAt, "leftovers don't mark the week's prep done")
    }

    func test_addBoxes_recipeWithoutFridgeDays_usesDefaultEatBy() throws {
        let (store, defaults, suite) = scratchStore(fridgeDays: nil)
        defer { defaults.removePersistentDomain(forName: suite) }

        let batch = try XCTUnwrap(store.addBoxes(recipeID: "stew", count: 2, now: date(day: 14), calendar: calendar))

        let eatBy = WeeklyPrepEngine.eatBy(batch, fridgeDays: nil, calendar: calendar)
        XCTAssertEqual(eatBy, calendar.startOfDay(for: date(day: 14 + WeeklyPrepEngine.defaultFridgeDays)))
    }

    func test_addBoxes_unknownRecipe_addsNothing() {
        let (store, defaults, suite) = scratchStore()
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertNil(store.addBoxes(recipeID: "not-in-library", count: 3, now: date(day: 14), calendar: calendar))
        XCTAssertTrue(store.boxes.isEmpty)
    }

    func test_addBoxesThenUndo_leavesTheFridgeAsItWas() throws {
        let (store, defaults, suite) = scratchStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let batch = try XCTUnwrap(store.addBoxes(recipeID: "stew", count: 3, now: date(day: 14), calendar: calendar))

        store.removeBatch(batch.id, now: date(day: 14), calendar: calendar)

        XCTAssertTrue(store.boxes.isEmpty)
    }

    func test_addBoxes_survivesRelaunch() throws {
        let (store, defaults, suite) = scratchStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let batch = try XCTUnwrap(store.addBoxes(recipeID: "stew", count: 3, now: date(day: 14), calendar: calendar))

        let relaunched = WeeklyPrepStore(defaults: defaults, library: [recipe(fridgeDays: 4)])

        XCTAssertEqual(relaunched.boxes.map(\.id), [batch.id])
        XCTAssertEqual(relaunched.boxes.first?.count, 3)
    }
}
