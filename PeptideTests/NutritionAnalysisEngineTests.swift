import XCTest
@testable import Peptide

final class NutritionAnalysisEngineTests: XCTestCase {
    private typealias Engine = NutritionAnalysisEngine

    /// Fixed instant; offsets are plain seconds, so no calendar or time zone is involved.
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    private func entry(
        minutes: Double, kcal: Int = 400, protein: Int, carbs: Int = 40, fat: Int = 10,
        source: MealSource = .openFoodFacts, components: [MealFoodComponent]? = nil
    ) -> MealEntry {
        MealEntry(date: t0.addingTimeInterval(minutes * 60), category: .lunch, name: "Meal",
                  calories: kcal, proteinG: protein, carbsG: carbs, fatG: fat, source: source, components: components)
    }

    private func food(grams: Double, kcal: Double, fiber: Double?) -> MealFoodComponent {
        MealFoodComponent(
            id: UUID().uuidString, name: "Food", grams: grams,
            per100g: .init(calories: kcal, proteinG: 5, carbsG: 10, fatG: 3, fiberG: fiber, sugarsG: nil, micros: nil)
        )
    }

    // MARK: Protein

    func test_occasions_mergeRowsLoggedWithin45Minutes() {
        let occasions = Engine.occasions([
            entry(minutes: 0, protein: 20), entry(minutes: 30, protein: 15),
            entry(minutes: 240, protein: 40),
        ])
        XCTAssertEqual(occasions.map(\.proteinG), [35, 40])
    }

    func test_occasions_gapIsMeasuredFromTheLastRowNotTheFirst() {
        let occasions = Engine.occasions([
            entry(minutes: 0, protein: 10), entry(minutes: 40, protein: 10), entry(minutes: 80, protein: 10),
        ])
        XCTAssertEqual(occasions.map(\.proteinG), [30])
    }

    func test_occasions_sortByTimeWhateverTheLoggingOrder() {
        let occasions = Engine.occasions([entry(minutes: 300, protein: 40), entry(minutes: 0, protein: 20)])
        XCTAssertEqual(occasions.map(\.proteinG), [20, 40])
    }

    func test_protein_perKgAndDoseFollowBodyWeight() throws {
        let protein = try XCTUnwrap(Engine.protein([
            entry(minutes: 0, protein: 40), entry(minutes: 240, protein: 25), entry(minutes: 480, protein: 35),
        ], weightKg: 80))
        XCTAssertEqual(protein.totalG, 100)
        XCTAssertEqual(protein.perKg, 1.25, accuracy: 0.0001)
        XCTAssertEqual(protein.doseG, 32)
        XCTAssertEqual(protein.occasionsHittingDose, 2)
        XCTAssertEqual(try XCTUnwrap(protein.longestGapBetweenDoses), 480 * 60, accuracy: 0.001)
    }

    func test_protein_isNilWithoutBodyWeight() {
        XCTAssertNil(Engine.protein([entry(minutes: 0, protein: 40)], weightKg: nil))
        XCTAssertNil(Engine.protein([entry(minutes: 0, protein: 40)], weightKg: 0))
    }

    func test_protein_gapNeedsTwoOccasionsAtTheDose() throws {
        let protein = try XCTUnwrap(Engine.protein([entry(minutes: 0, protein: 40), entry(minutes: 300, protein: 10)], weightKg: 80))
        XCTAssertNil(protein.longestGapBetweenDoses)
    }

    // MARK: Energy split

    func test_energySplit_usesFourFourNineKcalPerGram() throws {
        let split = try XCTUnwrap(Engine.energySplit([entry(minutes: 0, protein: 25, carbs: 50, fat: 20)]))
        // 100 + 200 + 180 = 480 kcal
        XCTAssertEqual(split.protein, 100.0 / 480, accuracy: 0.0001)
        XCTAssertEqual(split.carbs, 200.0 / 480, accuracy: 0.0001)
        XCTAssertEqual(split.fat, 180.0 / 480, accuracy: 0.0001)
    }

    func test_energySplit_isNilForAnEmptyDay() {
        XCTAssertNil(Engine.energySplit([]))
        XCTAssertNil(Engine.energySplit([entry(minutes: 0, protein: 0, carbs: 0, fat: 0)]))
    }

    // MARK: Fibre density

    func test_fibreDensity_countsOnlyFoodsThatStateFibre() throws {
        let density = try XCTUnwrap(Engine.fibreDensity([
            entry(minutes: 0, protein: 10, components: [food(grams: 100, kcal: 400, fiber: 6), food(grams: 100, kcal: 600, fiber: nil)]),
            entry(minutes: 60, protein: 10),
        ]))
        XCTAssertEqual(density.gramsPer1000Kcal, 15, accuracy: 0.0001)
        XCTAssertEqual(density.countedFoods, 1)
        XCTAssertEqual(density.missingFoods, 2)
    }

    func test_fibreDensity_isNilWhenNoFoodStatesFibre() {
        XCTAssertNil(Engine.fibreDensity([entry(minutes: 0, protein: 10, components: [food(grams: 100, kcal: 400, fiber: nil)])]))
    }

    // MARK: Data basis

    func test_dataBasis_splitsKcalBySource() throws {
        let basis = try XCTUnwrap(Engine.dataBasis([
            entry(minutes: 0, kcal: 500, protein: 10, source: .openFoodFacts),
            entry(minutes: 60, kcal: 250, protein: 10, source: .photo),
            entry(minutes: 120, kcal: 250, protein: 10, source: .manual),
        ]))
        XCTAssertEqual(try XCTUnwrap(basis[.label]), 0.5, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(basis[.estimate]), 0.25, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(basis[.manual]), 0.25, accuracy: 0.0001)
    }

    func test_dataBasis_leavesOutASourceWithOnlyZeroKcal() throws {
        let basis = try XCTUnwrap(Engine.dataBasis([
            entry(minutes: 0, kcal: 400, protein: 30, source: .openFoodFacts),
            entry(minutes: 60, kcal: 0, protein: 0, source: .manual),
        ]))
        XCTAssertNil(basis[.manual])
        XCTAssertEqual(try XCTUnwrap(basis[.label]), 1, accuracy: 0.0001)
    }

    func test_dataBasis_ownFoodsAreTheirOwnBasis() {
        XCTAssertEqual(Engine.basis(of: .custom), .ownFood)
    }

    func test_occasions_leaveOutRowsUnder50Kcal() {
        let occasions = Engine.occasions([
            entry(minutes: 0, protein: 40), entry(minutes: 120, kcal: 5, protein: 0),
        ])
        XCTAssertEqual(occasions.map(\.proteinG), [40])
    }

    func test_protein_dosesAreComparedInWholeGrams() throws {
        // 81 kg × 0.4 = 32.4 g, shown and compared as 32 g.
        let protein = try XCTUnwrap(Engine.protein([entry(minutes: 0, protein: 32)], weightKg: 81))
        XCTAssertEqual(protein.doseG, 32)
        XCTAssertEqual(protein.occasionsHittingDose, 1)
    }

    func test_wholePercents_thirdsAddUpToHundred() {
        let percents = Engine.wholePercents(["a": 1.0, "b": 1.0, "c": 1.0])
        XCTAssertEqual(percents.values.reduce(0, +), 100)
        XCTAssertEqual(percents.values.sorted(), [33, 33, 34])
    }

    func test_wholePercents_leftoverGoesToLargestRemainder() {
        // 22.6 / 44.1 / 33.3 floor to 22 / 44 / 33; the one point left goes to 22.6.
        let percents = Engine.wholePercents(["label": 0.226, "estimate": 0.441, "manual": 0.333])
        XCTAssertEqual(percents, ["label": 23, "estimate": 44, "manual": 33])
    }

    func test_wholePercents_noShares_isEmpty() {
        XCTAssertEqual(Engine.wholePercents([String: Double]()), [:])
    }
}
