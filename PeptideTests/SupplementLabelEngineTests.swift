import XCTest
@testable import Peptide

final class SupplementLabelEngineTests: XCTestCase {

    private let english = Locale(identifier: "en_US")

    private func ingredient(_ id: String?, _ amount: Double?, _ unit: String?, name: String = "x") -> SupplementLabelEngine.Ingredient {
        SupplementLabelEngine.Ingredient(name: name, catalogID: id, amount: amount, unit: unit)
    }

    private func label(
        name: String? = "Omega-3 1000 mg",
        brand: String? = "Nordic",
        serving: String? = "2 capsules",
        perDay: Double? = nil,
        _ ingredients: [SupplementLabelEngine.Ingredient]
    ) -> SupplementLabelEngine.Label {
        SupplementLabelEngine.Label(
            isSupplement: true, productName: name, brand: brand, serving: serving,
            servingsPerDay: perDay, ingredients: ingredients
        )
    }

    // MARK: - Decoding

    func test_decode_readsTheProxyEnvelope() throws {
        let json = """
        {"result":{"is_supplement":true,"product_name":"D3","brand":null,"serving":"1 tablet","servings_per_day":1,
        "ingredients":[{"name":"Vitamin D3","catalog_id":"vitaminD","amount":50,"unit":"µg"}]},"model":"m"}
        """
        let decoded = try SupplementLabelEngine.decode(Data(json.utf8))
        XCTAssertEqual(decoded.ingredients.first?.catalogID, "vitaminD")
        XCTAssertEqual(decoded.ingredients.first?.amount, 50)
    }

    // MARK: - Label to supplement

    func test_mainEntry_singleKnownIngredient_isThatEntry() {
        XCTAssertEqual(SupplementLabelEngine.mainEntry(of: [ingredient("omega3", 330, "mg")])?.id, "omega3")
    }

    func test_mainEntry_fourVitaminsAndMinerals_isMultivitamin() {
        let multi = [ingredient("vitaminD", 10, "µg"), ingredient("vitaminC", 80, "mg"),
                     ingredient("zinc", 10, "mg"), ingredient("iron", 14, "mg")]
        XCTAssertEqual(SupplementLabelEngine.mainEntry(of: multi)?.id, "multivitamin")
    }

    func test_supplementFromLabel_keepsNameServingIngredientsAndBarcode() {
        let scanned = SupplementLabelEngine.supplement(
            from: label(perDay: 2, [ingredient("omega3", 330, "mg")]),
            barcode: "7310000000000", locale: english
        )
        XCTAssertEqual(scanned.name, "Nordic Omega-3 1000 mg")
        XCTAssertEqual(scanned.catalogID, "omega3")
        XCTAssertEqual(scanned.barcode, "7310000000000")
        XCTAssertEqual(scanned.servingsPerDay, 2)
        XCTAssertEqual(scanned.ingredients?.count, 1)
        XCTAssertTrue(scanned.dose.hasPrefix("2 capsules · 330 mg"))
    }

    func test_supplementFromLabel_withoutName_usesCatalogName() {
        let scanned = SupplementLabelEngine.supplement(
            from: label(name: nil, brand: nil, [ingredient("magnesium", 300, "mg")]), barcode: nil, locale: english
        )
        XCTAssertEqual(scanned.name, "Magnesium")
    }

    // MARK: - Barcode product names

    func test_entriesInProductName_findsSwedishAliasAsWord() {
        XCTAssertEqual(SupplementLabelEngine.entries(inProductName: "Apotekets Fiskolja 1000 mg").first?.id, "omega3")
    }

    func test_entriesInProductName_readsHyphenatedNames() {
        XCTAssertEqual(SupplementLabelEngine.entries(inProductName: "D3-vitamin 50 µg").first?.id, "vitaminD")
    }

    func test_entriesInProductName_doesNotMatchInsideAWord() {
        // "iron" must not match inside "Ironman Energy Bar".
        XCTAssertFalse(SupplementLabelEngine.entries(inProductName: "Ironman energy bar").contains { $0.id == "iron" })
    }

    func test_supplementFromProduct_unknownName_isNil() {
        XCTAssertNil(SupplementLabelEngine.supplement(productName: "Chocolate cookies", brand: nil, barcode: "1", locale: english))
    }

    // MARK: - Amounts and limits

    func test_parsedAmount_readsSpacedThousandsInIU() {
        let parsed = SupplementLabelEngine.parsedAmount("2 000 IE")
        XCTAssertEqual(parsed?.amount, 2000)
        XCTAssertEqual(parsed?.unit, "IE")
    }

    func test_parsedAmount_readsDecimalComma() {
        XCTAssertEqual(SupplementLabelEngine.parsedAmount("2,5 mg")?.amount, 2.5)
    }

    func test_convert_vitaminDInIU_isMicrograms() {
        XCTAssertEqual(SupplementLabelEngine.convert(4000, unit: "IU", for: "vitaminD"), 100)
    }

    func test_convert_iuForAnythingButVitaminD_isNil() {
        XCTAssertNil(SupplementLabelEngine.convert(400, unit: "IU", for: "zinc"))
    }

    func test_excesses_multiPlusVitaminD_overTheLimit_isFlagged() {
        let multi = Supplement(name: "Multi", ingredients: [SupplementIngredient(name: "D3", catalogID: "vitaminD", amount: 25, unit: "µg")])
        let vitaminD = Supplement(name: "D-vitamin", dose: "100 µg", catalogID: "vitaminD")
        let excesses = SupplementLabelEngine.excesses([multi, vitaminD])
        XCTAssertEqual(excesses.map(\.catalogID), ["vitaminD"])
        XCTAssertEqual(excesses.first?.total, 125)
        XCTAssertEqual(excesses.first?.sources.count, 2)
    }

    func test_excesses_servingsPerDayMultiply() {
        let zinc = Supplement(
            name: "Zinc", catalogID: "zinc",
            ingredients: [SupplementIngredient(name: "Zinc", catalogID: "zinc", amount: 25, unit: "mg")],
            servingsPerDay: 2
        )
        XCTAssertEqual(SupplementLabelEngine.excesses([zinc]).first?.total, 50)
    }

    func test_excesses_normalDoses_areNone() {
        let list = [Supplement(name: "D", dose: "25 µg (1 000 IE)", catalogID: "vitaminD"),
                    Supplement(name: "Zinc", dose: "15 mg", catalogID: "zinc")]
        XCTAssertTrue(SupplementLabelEngine.excesses(list).isEmpty)
    }

    // MARK: - Food

    private func day(calciumMg: Double?) -> [MealEntry] {
        let food = MealFoodComponent(
            id: "milk", name: "Milk", grams: 100, servingGrams: nil, servingLabel: nil,
            per100g: ScannedProduct.Nutriments(
                calories: 60, proteinG: 3, carbsG: 5, fatG: 3, fiberG: nil, sugarsG: nil,
                micros: Micronutrients(calciumMg: calciumMg)
            ),
            sourceID: nil
        )
        return [MealEntry(date: Date(), category: .breakfast, name: "Milk", calories: 60, proteinG: 3, carbsG: 5, fatG: 3,
                          source: .custom, components: [food])]
    }

    func test_foodIntake_averagesDaysThatStateIt() {
        let days = [day(calciumMg: 1000), day(calciumMg: 1400), day(calciumMg: 1200), day(calciumMg: nil)]
        XCTAssertEqual(SupplementLabelEngine.foodIntake(days)["calcium"], 1200)
    }

    func test_foodIntake_tooFewDays_countsNothing() {
        XCTAssertNil(SupplementLabelEngine.foodIntake([day(calciumMg: 2000), day(calciumMg: 2000)])["calcium"])
    }

    func test_excesses_foodPushesCalciumOverTheLimit() {
        let calcium = Supplement(name: "Calcium", dose: "1000 mg", catalogID: "calcium")
        XCTAssertTrue(SupplementLabelEngine.excesses([calcium]).isEmpty)
        let excess = SupplementLabelEngine.excesses([calcium], food: ["calcium": 1600]).first
        XCTAssertEqual(excess?.total, 2600)
        XCTAssertEqual(excess?.fromFood, 1600)
    }

    func test_excesses_foodAloneNeverWarns() {
        XCTAssertTrue(SupplementLabelEngine.excesses([], food: ["calcium": 3000, "vitaminD": 150]).isEmpty)
    }

    func test_excesses_foodDoesNotCountTowardSupplementOnlyLimits() {
        let magnesium = Supplement(name: "Magnesium", dose: "300 mg", catalogID: "magnesium")
        XCTAssertTrue(SupplementLabelEngine.excesses([magnesium], food: ["magnesium": 400]).isEmpty)
    }
}
