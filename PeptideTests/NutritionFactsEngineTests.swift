import XCTest
@testable import Peptide

final class NutritionFactsEngineTests: XCTestCase {
    private typealias Engine = NutritionFactsEngine

    private let yoghurt = ScannedProduct.Nutriments(
        calories: 122, proteinG: 4.3, carbsG: 4.2, fatG: 10, fiberG: 0, sugarsG: 4.2,
        micros: Micronutrients(sodiumMg: 52, potassiumMg: 150, saturatedFatG: 6.6, cholesterolMg: 30)
    )

    private func component(_ id: String, grams: Double, per100g: ScannedProduct.Nutriments) -> MealFoodComponent {
        MealFoodComponent(id: id, name: id, grams: grams, servingGrams: nil, servingLabel: nil, per100g: per100g)
    }

    func test_amount_scalesPer100gToThePortion() throws {
        XCTAssertEqual(try XCTUnwrap(Engine.amount(.saturatedFat, per100g: yoghurt, grams: 150)), 9.9, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(Engine.amount(.sodium, per100g: yoghurt, grams: 150)), 78, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(Engine.amount(.carbs, per100g: yoghurt, grams: 50)), 2.1, accuracy: 0.0001)
    }

    func test_unsaturatedFat_whenNotStated_isFatMinusSaturated() throws {
        XCTAssertEqual(try XCTUnwrap(Engine.per100g(.unsaturatedFat, in: yoghurt)), 3.4, accuracy: 0.0001)
    }

    func test_unsaturatedFat_whenStated_winsOverTheDerivedValue() {
        var stated = yoghurt
        stated.micros?.unsaturatedFatG = 3
        XCTAssertEqual(Engine.per100g(.unsaturatedFat, in: stated), 3)
    }

    func test_saturatedFat_aboveTotalFat_isUnknown_andSoIsTheDerivedUnsaturated() {
        let slip = ScannedProduct.Nutriments(
            calories: 50, proteinG: 1, carbsG: 1, fatG: 2, fiberG: nil, sugarsG: nil,
            micros: Micronutrients(saturatedFatG: 20)
        )
        XCTAssertNil(Engine.per100g(.saturatedFat, in: slip))
        XCTAssertNil(Engine.per100g(.unsaturatedFat, in: slip))
    }

    func test_statedUnsaturated_overrunningTheFat_fallsBackToTheDerivedValue() throws {
        var mixed = yoghurt
        mixed.micros?.unsaturatedFatG = 8
        XCTAssertEqual(try XCTUnwrap(Engine.per100g(.unsaturatedFat, in: mixed)), 3.4, accuracy: 0.0001)
    }

    func test_filling_keepsStatedValues_andTakesOnlyTheGaps() {
        let label = Micronutrients(sodiumMg: 52, saturatedFatG: 6.6)
        let estimate = Micronutrients(sodiumMg: 90, potassiumMg: 140, saturatedFatG: 5, cholesterolMg: 25)
        let filled = label.filling(from: estimate)
        XCTAssertEqual(filled.sodiumMg, 52)
        XCTAssertEqual(filled.saturatedFatG, 6.6)
        XCTAssertEqual(filled.potassiumMg, 140)
        XCTAssertEqual(filled.cholesterolMg, 25)
        XCTAssertEqual(label.filling(from: nil), label)
    }

    func test_missingNutrient_isUnknown_notZero() {
        XCTAssertNil(Engine.amount(.iron, per100g: yoghurt, grams: 150))
        XCTAssertNil(Engine.amount(.calcium, per100g: .zero, grams: 100))
    }

    func test_zeroOrInvalidGrams_isUnknown() {
        XCTAssertNil(Engine.amount(.protein, per100g: yoghurt, grams: 0))
        XCTAssertNil(Engine.amount(.protein, per100g: yoghurt, grams: .nan))
    }

    func test_mealTotal_sumsEveryFood() throws {
        let foods = [component("a", grams: 150, per100g: yoghurt), component("b", grams: 100, per100g: yoghurt)]
        XCTAssertEqual(try XCTUnwrap(Engine.amount(.cholesterol, in: foods)), 75, accuracy: 0.0001)
    }

    func test_mealTotal_withOneFoodMissingTheNutrient_isUnknown() {
        let plain = ScannedProduct.Nutriments(calories: 100, proteinG: 1, carbsG: 20, fatG: 1, fiberG: nil, sugarsG: nil)
        let foods = [component("a", grams: 150, per100g: yoghurt), component("b", grams: 100, per100g: plain)]
        XCTAssertNil(Engine.amount(.sodium, in: foods), "a partial sum would read low")
        XCTAssertNotNil(Engine.amount(.protein, in: foods))
    }

    func test_formatted_usesOneDecimalBelowTen_andWholeNumbersAbove() {
        let comma = Locale.current.decimalSeparator ?? "."
        XCTAssertEqual(Engine.formatted(0.44, unit: .grams), "0\(comma)4 g")
        XCTAssertEqual(Engine.formatted(412.3, unit: .milligrams), "412 mg")
        XCTAssertEqual(Engine.formatted(3, unit: .micrograms), "3 µg")
    }

    func test_halfwayScaledValue_roundsUp() {
        let comma = Locale.current.decimalSeparator ?? "."
        let protein = Engine.amount(.protein, per100g: yoghurt, grams: 150) ?? 0
        XCTAssertEqual(Engine.formatted(protein, unit: .grams), "6\(comma)5 g", "4.3 × 1.5 is 6.45")
        XCTAssertEqual(Engine.formatted(183.4, unit: .kilocalories), "183 kcal")
    }

    func test_isEstimate_onlyForDerivedUnsaturatedFat() {
        XCTAssertTrue(Engine.isEstimate(.unsaturatedFat, in: yoghurt))
        XCTAssertFalse(Engine.isEstimate(.saturatedFat, in: yoghurt))
        var stated = yoghurt
        stated.micros?.unsaturatedFatG = 3
        XCTAssertFalse(Engine.isEstimate(.unsaturatedFat, in: stated))
    }

    func test_groups_coverEveryNutrientOnce() {
        let listed = Engine.groups.flatMap { [$0.total].compactMap { $0 } + $0.parts }
        XCTAssertEqual(listed.count, Set(listed).count)
        XCTAssertEqual(Set(listed), Set(Engine.Nutrient.allCases))
    }

    func test_oldStoredNutriments_withoutFatBreakdown_stillDecode() throws {
        let json = #"{"calories":100,"proteinG":1,"carbsG":2,"fatG":3,"micros":{"sodiumMg":40}}"#
        let decoded = try JSONDecoder().decode(ScannedProduct.Nutriments.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.micros?.sodiumMg, 40)
        XCTAssertNil(decoded.micros?.saturatedFatG)
    }

    // MARK: Salt and claims

    private func food(kcal: Double, protein: Double, fiber: Double?) -> ScannedProduct.Nutriments {
        ScannedProduct.Nutriments(calories: kcal, proteinG: protein, carbsG: 10, fatG: 2, fiberG: fiber, sugarsG: nil, micros: nil)
    }

    func test_salt_isSodiumTimesTwoAndAHalfInGrams() throws {
        XCTAssertEqual(try XCTUnwrap(Engine.per100g(.salt, in: yoghurt)), 0.13, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(Engine.amount(.salt, per100g: yoghurt, grams: 200)), 0.26, accuracy: 0.0001)
    }

    func test_salt_isUnknownWithoutSodium() {
        XCTAssertNil(Engine.per100g(.salt, in: food(kcal: 100, protein: 5, fiber: nil)))
    }

    func test_claims_proteinByShareOfEnergy() {
        // 10 g × 4 / 200 kcal = 20 % → high; 7 g → 14 % → source; 5 g → 10 % → none.
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 200, protein: 10, fiber: nil)), [.highProtein])
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 200, protein: 7, fiber: nil)), [.sourceOfProtein])
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 200, protein: 5, fiber: nil)), [])
    }

    func test_claims_fiberByGramsOrPer100Kcal() {
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 400, protein: 0, fiber: 6)), [.highFiber])
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 400, protein: 0, fiber: 3)), [.sourceOfFiber])
        // 2 g in 50 kcal is 4 g per 100 kcal: high by the energy rule.
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 50, protein: 0, fiber: 2)), [.highFiber])
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 400, protein: 0, fiber: 1)), [])
    }

    func test_claims_nearEmptyFoodsMeetNoEnergyBasedClaim() {
        // Black coffee: 2 kcal, 0.3 g protein would be 60 % of energy.
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 2, protein: 0.3, fiber: nil)), [])
        // 0.15 g fibre in 5 kcal is 3 g per 100 kcal, but the food is nearly empty.
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 5, protein: 0, fiber: 0.15)), [])
    }

    func test_claims_proteinWithMoreEnergyThanTheFoodIsBadData() {
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 100, protein: 40, fiber: nil)), [])
    }

    func test_claims_boundariesAreInclusive() {
        // 6 g × 4 / 200 kcal is exactly 12 %; 40 kcal is the floor itself.
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 200, protein: 6, fiber: nil)), [.sourceOfProtein])
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 40, protein: 2, fiber: nil)), [.highProtein])
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 39, protein: 2, fiber: nil)), [])
    }

    func test_claims_fiberPer100KcalAlone_isASource() {
        // 1.5 g in 100 kcal meets the per-100 kcal rule though it is under 3 g/100 g.
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 100, protein: 0, fiber: 1.5)), [.sourceOfFiber])
    }

    func test_claims_belowTheEnergyFloor_fiberPer100gStillCounts() {
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 30, protein: 0, fiber: 3.5)), [.sourceOfFiber])
    }

    func test_claims_listProteinBeforeFiber() {
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 200, protein: 10, fiber: 6)), [.highProtein, .highFiber])
    }

    func test_formatted_saltUnderAGramReadsToTwoDecimals() {
        XCTAssertEqual(Engine.formatted(0.13, nutrient: .salt), "\(0.13.formatted(.number.precision(.fractionLength(2)))) g")
        XCTAssertEqual(Engine.formatted(1.5, nutrient: .salt), Engine.formatted(1.5, unit: .grams))
    }

    func test_formatted_saltKeepsTrailingZeroLikeALabel() {
        XCTAssertEqual(Engine.formatted(0.1, nutrient: .salt), "\(0.1.formatted(.number.precision(.fractionLength(2)))) g")
    }

    func test_formatted_saltThatRoundsToAGram_usesGramRounding() {
        XCTAssertEqual(Engine.formatted(0.996, nutrient: .salt), Engine.formatted(0.996, unit: .grams))
    }

    func test_formatted_saltFromSodium_halfHundredthRoundsUpDespiteBinaryNoise() throws {
        // 58 mg sodium is 0.145 g salt, and 0.145 × 100 is 14.4999… in binary.
        let salt = Engine.amount(.salt, per100g: saltyFood(sodiumMg: 58), grams: 100)
        XCTAssertEqual(Engine.formatted(try XCTUnwrap(salt), nutrient: .salt), "\(0.15.formatted(.number.precision(.fractionLength(2)))) g")
    }

    private func saltyFood(sodiumMg: Double) -> ScannedProduct.Nutriments {
        var n = food(kcal: 100, protein: 5, fiber: nil)
        n.micros = Micronutrients(sodiumMg: sodiumMg)
        return n
    }

    func test_formatted_saltHalfHundredth_roundsUp() {
        XCTAssertEqual(Engine.formatted(0.125, nutrient: .salt), "\(0.13.formatted(.number.precision(.fractionLength(2)))) g")
    }

    private func product(
        fromFoodDatabase: Bool? = true, isDrink: Bool? = nil, readFromPackage: Bool? = nil, nutritionMissing: Bool = false,
        novaGroup: Int? = nil
    ) -> ScannedProduct {
        var product = ScannedProduct(
            barcode: "7310865004703", name: "Kvarg", brand: nil, imageURL: nil,
            servingSizeText: nil, servingGrams: nil, packageGrams: nil,
            per100g: food(kcal: 60, protein: 11, fiber: nil),
            nutriScore: nil, novaGroup: novaGroup, fetchedAt: Date(timeIntervalSince1970: 0)
        )
        product.fromFoodDatabase = fromFoodDatabase
        product.isDrink = isDrink
        product.readFromPackage = readFromPackage
        product.nutritionMissing = nutritionMissing
        return product
    }

    @MainActor
    func test_showsClaims_databaseRecord_shows() {
        XCTAssertTrue(NutritionFactsCard.showsClaims(for: product()))
    }

    @MainActor
    func test_showsClaims_ownFoodOrOCRUnderARealBarcode_hides() {
        // Own foods and OCR reads keep the scanned EAN but are not database records.
        XCTAssertFalse(NutritionFactsCard.showsClaims(for: product(fromFoodDatabase: nil)))
        XCTAssertFalse(NutritionFactsCard.showsClaims(for: product(fromFoodDatabase: false)))
    }

    @MainActor
    func test_showsClaims_aiReadOrMissingMacros_hides() {
        XCTAssertFalse(NutritionFactsCard.showsClaims(for: product(readFromPackage: true)))
        XCTAssertFalse(NutritionFactsCard.showsClaims(for: product(nutritionMissing: true)))
    }

    @MainActor
    func test_showsClaims_drink_hides() {
        XCTAssertFalse(NutritionFactsCard.showsClaims(for: product(isDrink: true)))
    }

    func test_claims_unknownFiberNeverMeetsAClaim() {
        XCTAssertEqual(Engine.claims(per100g: food(kcal: 400, protein: 0, fiber: nil)), [])
    }

    @MainActor
    func test_processingGroup_databaseRecord_showsGroup() {
        XCTAssertEqual(NutritionFactsCard.processingGroup(for: product(novaGroup: 4)), 4)
        XCTAssertEqual(NutritionFactsCard.processingGroup(for: product(isDrink: true, novaGroup: 1)), 1)
    }

    @MainActor
    func test_processingGroup_ownFoodOrPackRead_hides() {
        XCTAssertNil(NutritionFactsCard.processingGroup(for: product(fromFoodDatabase: nil, novaGroup: 4)))
        XCTAssertNil(NutritionFactsCard.processingGroup(for: product(readFromPackage: true, novaGroup: 4)))
    }

    @MainActor
    func test_processingGroup_missingOrOutOfRange_hides() {
        XCTAssertNil(NutritionFactsCard.processingGroup(for: product()))
        XCTAssertNil(NutritionFactsCard.processingGroup(for: product(novaGroup: 0)))
        XCTAssertNil(NutritionFactsCard.processingGroup(for: product(novaGroup: 5)))
    }
}
