import XCTest
@testable import Peptide

final class MicronutrientEngineTests: XCTestCase {

    /// Fixed instant; the engine never reads the date, so no calendar is involved.
    private let day = Date(timeIntervalSince1970: 1_790_000_000)

    private func food(_ grams: Double, _ micros: Micronutrients?) -> MealFoodComponent {
        MealFoodComponent(
            id: UUID().uuidString, name: "Food", grams: grams,
            per100g: .init(calories: 100, proteinG: 5, carbsG: 10, fatG: 3, fiberG: nil, sugarsG: nil, micros: micros)
        )
    }

    private func entry(_ components: [MealFoodComponent]?) -> MealEntry {
        MealEntry(date: day, category: .lunch, name: "Meal", calories: 100, proteinG: 5, carbsG: 10, fatG: 3,
                  source: .openFoodFacts, components: components)
    }

    func test_intake_scalesPer100gByPortionAndSumsAcrossMeals() throws {
        let entries = [
            entry([food(200, Micronutrients(ironMg: 2))]),
            entry([food(50, Micronutrients(ironMg: 4)), food(100, Micronutrients(ironMg: 1.5))]),
        ]
        let intake = MicronutrientEngine.intake(of: .iron, in: entries)
        XCTAssertEqual(try XCTUnwrap(intake.total), 4 + 2 + 1.5, accuracy: 0.0001)
        XCTAssertEqual(intake.missing, 0)
        XCTAssertEqual(try XCTUnwrap(intake.fraction), 7.5 / 14, accuracy: 0.0001)
    }

    func test_intake_foodsWithoutTheNutrient_countAsMissingNotZero() {
        let entries = [
            entry([food(100, Micronutrients(calciumMg: 120)), food(100, nil)]),
            entry(nil),
            entry([food(100, Micronutrients(ironMg: 1))]),
        ]
        let intake = MicronutrientEngine.intake(of: .calcium, in: entries)
        XCTAssertEqual(intake.total, 120)
        XCTAssertEqual(intake.missing, 3, "a food without micros, a legacy meal, a food without calcium")
    }

    func test_intake_noFoodStatesIt_hasNoTotalOrFraction() {
        let intake = MicronutrientEngine.intake(of: .vitaminD, in: [entry([food(100, nil)])])
        XCTAssertNil(intake.total)
        XCTAssertNil(intake.fraction)
        XCTAssertFalse(intake.isOverLimit)
    }

    func test_sodium_overTheDailyCeiling_isOverLimit() {
        let entries = [entry([food(500, Micronutrients(sodiumMg: 500))])]
        let intake = MicronutrientEngine.intake(of: .sodium, in: entries)
        XCTAssertEqual(intake.total, 2_500)
        XCTAssertTrue(intake.isOverLimit)
    }

    func test_targetNutrients_overTheirReference_areNeverOverLimit() throws {
        let entries = [entry([food(1_000, Micronutrients(calciumMg: 200))])]
        let intake = MicronutrientEngine.intake(of: .calcium, in: entries)
        XCTAssertGreaterThan(try XCTUnwrap(intake.fraction), 1)
        XCTAssertFalse(intake.isOverLimit)
    }

    func test_dailyIntakes_coverEveryNutrientInDisplayOrder() {
        let intakes = MicronutrientEngine.dailyIntakes([])
        XCTAssertEqual(intakes.map(\.nutrient), [.sodium, .potassium, .iron, .calcium, .vitaminD, .vitaminB12])
        XCTAssertTrue(intakes.allSatisfy { $0.total == nil && $0.missing == 0 })
    }

    func test_referenceValues_useLabelUnits() {
        XCTAssertEqual(MicronutrientEngine.Nutrient.sodium.dailyReference, 2_000)
        XCTAssertEqual(MicronutrientEngine.Nutrient.vitaminD.unit, .micrograms)
        XCTAssertEqual(MicronutrientEngine.Nutrient.vitaminB12.dailyReference, 4)
        XCTAssertEqual(MicronutrientEngine.Nutrient.potassium.unit, .milligrams)
    }

    func test_storedMealWithoutMicros_decodesAsUnknown() throws {
        let json = #"{"calories":100,"proteinG":5,"carbsG":10,"fatG":3,"fiberG":2}"#
        let nutriments = try JSONDecoder().decode(ScannedProduct.Nutriments.self, from: Data(json.utf8))
        XCTAssertNil(nutriments.micros)
        XCTAssertEqual(nutriments.fiberG, 2)
    }

    func test_emptyMicronutrients_collapseToNil() {
        XCTAssertNil(Micronutrients().nonEmpty)
        XCTAssertEqual(Micronutrients(ironMg: 0).nonEmpty?.ironMg, 0, "a stated zero is data")
    }

    // MARK: - Weekly gaps

    /// A fully logged day: one 1 000 kcal meal whose food states iron.
    private func ironDay(_ mg: Double, kcal: Int = 1_000) -> [MealEntry] {
        [MealEntry(date: day, category: .lunch, name: "Meal", calories: kcal, proteinG: 5, carbsG: 10, fatG: 3,
                   source: .openFoodFacts, components: [food(100, Micronutrients(ironMg: mg))])]
    }

    func test_weeklyGaps_lowAverageOverCompleteDays_isAGap() {
        let gaps = MicronutrientEngine.weeklyGaps([ironDay(5), ironDay(6), ironDay(7)])
        XCTAssertTrue(gaps.contains(.iron))
    }

    func test_weeklyGaps_enoughOnAverage_isNoGap() {
        XCTAssertFalse(MicronutrientEngine.weeklyGaps([ironDay(12), ironDay(14), ironDay(16)]).contains(.iron))
    }

    func test_weeklyGaps_halfLoggedDays_sayNothing() {
        XCTAssertFalse(MicronutrientEngine.weeklyGaps([ironDay(2, kcal: 300), ironDay(2, kcal: 300), ironDay(2, kcal: 300)]).contains(.iron),
                       "a day with only breakfast logged is no deficit")
    }

    func test_weeklyGaps_tooFewCompleteDays_saysNothing() {
        XCTAssertFalse(MicronutrientEngine.weeklyGaps([ironDay(2), ironDay(2), []]).contains(.iron))
    }

    func test_weeklyGaps_dayWithAFoodMissingTheNutrient_doesNotCount() {
        let partial = [MealEntry(date: day, category: .lunch, name: "Meal", calories: 1_000, proteinG: 5, carbsG: 10, fatG: 3,
                                 source: .openFoodFacts, components: [food(100, Micronutrients(ironMg: 1)), food(100, nil)])]
        XCTAssertFalse(MicronutrientEngine.weeklyGaps([partial, partial, partial]).contains(.iron),
                       "foods without data never read as a deficit")
    }

    func test_weeklyGaps_neverFlagsSodium() {
        let low = [MealEntry(date: day, category: .lunch, name: "Meal", calories: 1_000, proteinG: 5, carbsG: 10, fatG: 3,
                             source: .openFoodFacts, components: [food(100, Micronutrients(sodiumMg: 10))])]
        XCTAssertFalse(MicronutrientEngine.weeklyGaps([low, low, low]).contains(.sodium))
    }

    func test_recipeMicros_shareTheMealsCardReferences() {
        for micro in RecipeLibraryEngine.Micro.allCases {
            XCTAssertEqual(micro.dailyReference, micro.nutrient.dailyReference)
            XCTAssertEqual(RecipeLibraryEngine.Micro(micro.nutrient), micro)
        }
        XCTAssertNil(RecipeLibraryEngine.Micro(.sodium))
    }

    // MARK: - Weekly fiber

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// One fully logged day: 2 000 kcal with `fiber` grams stated.
    private func fiberDay(_ fiber: Double) -> [MealEntry] {
        let food = MealFoodComponent(
            id: UUID().uuidString, name: "Food", grams: 100,
            per100g: .init(calories: 2_000, proteinG: 100, carbsG: 200, fatG: 60, fiberG: fiber, sugarsG: nil, micros: nil)
        )
        return [MealEntry(date: day, category: .lunch, name: "Meal", calories: 2_000, proteinG: 100, carbsG: 200, fatG: 60,
                          source: .openFoodFacts, components: [food])]
    }

    func test_threeLoggedDays_noFibreLine() {
        XCTAssertNil(MicronutrientEngine.lowWeeklyFiber([fiberDay(10), fiberDay(12), fiberDay(14), [], [], [], []]))
    }

    func test_fiveDaysAvg18g_showsLineOncePerWeek() throws {
        let week = [fiberDay(15), fiberDay(18), fiberDay(21), fiberDay(16), fiberDay(20), [], []]
        XCTAssertEqual(try XCTUnwrap(MicronutrientEngine.lowWeeklyFiber(week)), 18, accuracy: 0.0001)

        let shown = day
        XCTAssertTrue(MicronutrientEngine.fiberLineDue(shownOn: nil, now: shown, calendar: utc))
        XCTAssertTrue(MicronutrientEngine.fiberLineDue(shownOn: shown, now: shown.addingTimeInterval(3_600), calendar: utc))
        XCTAssertFalse(MicronutrientEngine.fiberLineDue(shownOn: shown, now: shown.addingTimeInterval(86_400), calendar: utc))
        XCTAssertFalse(MicronutrientEngine.fiberLineDue(shownOn: shown, now: shown.addingTimeInterval(6 * 86_400), calendar: utc))
        XCTAssertTrue(MicronutrientEngine.fiberLineDue(shownOn: shown, now: shown.addingTimeInterval(7 * 86_400), calendar: utc))
    }

    func test_fiveDaysAt25g_noFibreLine() {
        XCTAssertNil(MicronutrientEngine.lowWeeklyFiber(Array(repeating: fiberDay(25), count: 5)))
    }

    func test_lowWeeklyFiber_aboveTheUsersLowerTarget_isNil() {
        XCTAssertNil(MicronutrientEngine.lowWeeklyFiber(Array(repeating: fiberDay(22), count: 5), threshold: 20))
    }

    func test_lowWeeklyFiber_underTheUsersHigherTarget_isTheAverage() throws {
        let average = try XCTUnwrap(MicronutrientEngine.lowWeeklyFiber(Array(repeating: fiberDay(30), count: 5), threshold: 40))
        XCTAssertEqual(average, 30, accuracy: 0.0001)
    }

    func test_dayWithAMealWithoutFiber_doesNotCount() {
        var partial = fiberDay(5)
        partial.append(MealEntry(date: day, category: .dinner, name: "Photo meal", calories: 600, proteinG: 30, carbsG: 60, fatG: 20,
                                 source: .photo, components: nil))
        let week = [fiberDay(15), fiberDay(15), fiberDay(15), fiberDay(15), partial]

        XCTAssertNil(MicronutrientEngine.lowWeeklyFiber(week))
    }

    func test_shortDay_doesNotCount() {
        let light = fiberDay(5).map { entry -> MealEntry in
            var entry = entry
            entry.calories = 400
            return entry
        }
        XCTAssertNil(MicronutrientEngine.lowWeeklyFiber([fiberDay(15), fiberDay(15), fiberDay(15), fiberDay(15), light]))
    }
}
