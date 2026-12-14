import XCTest
@testable import Peptide

/// "Scan packages" after a meal photo: the package must land on the food
/// the photo showed, take the package's label values, and keep the amount
/// the scan estimated.
final class PackageMatchEngineTests: XCTestCase {

    private func item(_ name: String, grams: Double = 200, calories: Int = 150) -> EditableFoodItem {
        EditableFoodItem(from: .init(name: name, quantityLabel: "", grams: grams, calories: calories,
                                     proteinG: 5, carbsG: 10, fatG: 5, confidence: 0.8))
    }

    private func product(_ name: String, brand: String? = nil, calories: Double = 119,
                         servingGrams: Double? = nil, isDrink: Bool? = nil) -> ScannedProduct {
        ScannedProduct(barcode: "7300000000011", name: name, brand: brand, imageURL: nil,
                       servingSizeText: servingGrams.map { "\(Int($0)) g" }, servingGrams: servingGrams,
                       packageGrams: nil,
                       per100g: .init(calories: calories, proteinG: 3.6, carbsG: 4.1, fatG: 10, fiberG: 0, sugarsG: 4),
                       nutriScore: nil, novaGroup: nil, fetchedAt: Date(timeIntervalSince1970: 0), isDrink: isDrink)
    }

    func test_bestMatch_swedishPackage_findsEnglishScanName() {
        let items = [item("Granola"), item("Greek yogurt"), item("Blueberries")]
        XCTAssertEqual(PackageMatchEngine.bestMatch(for: product("Grekisk yoghurt 10 %"), in: items), items[1].id)
    }

    func test_bestMatch_compoundSwedishName_findsMilk() {
        let items = [item("Coffee"), item("Milk")]
        XCTAssertEqual(PackageMatchEngine.bestMatch(for: product("Mellanmjölk 1,5 %", brand: "Arla"), in: items),
                       items[1].id)
    }

    func test_bestMatch_noNameMatchAndSeveralFoods_leavesThePickToThePerson() {
        let items = [item("Rice"), item("Chicken")]
        XCTAssertNil(PackageMatchEngine.bestMatch(for: product("Sweet chili"), in: items))
    }

    func test_bestMatch_noNameMatchAndOneFood_picksIt() {
        let items = [item("Rice")]
        XCTAssertEqual(PackageMatchEngine.bestMatch(for: product("Jasmin"), in: items), items[0].id)
    }

    func test_bestMatch_skipsFoodsAlreadyFromAPackageAndUnticked() {
        var yogurt = item("Greek yogurt")
        yogurt.usePackage(product("Grekisk yoghurt 10 %"))
        var unticked = item("Yogurt")
        unticked.include = false
        let plain = item("Natural yogurt")
        XCTAssertEqual(PackageMatchEngine.bestMatch(for: product("Yoghurt naturell"), in: [yogurt, unticked, plain]),
                       plain.id)
    }

    func test_bestMatch_renamedFood_stillMatchesTheScannersName() {
        var renamed = item("Greek yogurt")
        renamed.name = "Frukost"
        let items = [item("Granola"), renamed]
        XCTAssertEqual(PackageMatchEngine.bestMatch(for: product("Grekisk yoghurt"), in: items), renamed.id)
    }

    func test_usePackage_keepsTheScansAmountAndTakesLabelValues() {
        var yogurt = item("Greek yogurt", grams: 200, calories: 146)
        yogurt.usePackage(product("Grekisk yoghurt 10 %", calories: 119))
        XCTAssertEqual(yogurt.grams, 200)
        XCTAssertEqual(yogurt.calories, 238)
        XCTAssertEqual(yogurt.name, "Grekisk yoghurt 10 %")
        XCTAssertEqual(yogurt.packageBarcode, "7300000000011")
        XCTAssertEqual(yogurt.component.sourceID, "7300000000011")
    }

    func test_resetNutrition_dropsThePackage() {
        var yogurt = item("Greek yogurt", grams: 200, calories: 146)
        yogurt.usePackage(product("Grekisk yoghurt 10 %"))
        yogurt.resetNutrition()
        XCTAssertNil(yogurt.packageBarcode)
        XCTAssertEqual(yogurt.name, "Greek yogurt")
        XCTAssertEqual(yogurt.calories, 146)
    }

    func test_replaceWithSearchedFood_isNoLongerFromThePackage() {
        var yogurt = item("Greek yogurt")
        yogurt.usePackage(product("Grekisk yoghurt 10 %"))
        yogurt.replace(with: product("Kvarg"))
        XCTAssertNil(yogurt.packageBarcode)
    }

    func test_newItem_addsOneLabelServingFromThePackage() {
        let added = PackageMatchEngine.newItem(from: product("Sweet chili", calories: 200, servingGrams: 30))
        XCTAssertEqual(added.grams, 30)
        XCTAssertEqual(added.calories, 60)
        XCTAssertEqual(added.packageBarcode, "7300000000011")
        XCTAssertTrue(added.include)
    }

    func test_newItem_drinkKeepsItsDrinkFlag() {
        let added = PackageMatchEngine.newItem(from: product("Loka", calories: 0, isDrink: true))
        XCTAssertEqual(added.grams, 100)
        XCTAssertEqual(added.isDrink, true)
    }

    func test_labelIsComplete_acceptsAFullLabel() {
        XCTAssertTrue(PackageMatchEngine.labelIsComplete(product("Grekisk yoghurt 10 %")))
    }

    func test_labelIsComplete_rejectsAMissingFatRow() {
        let partial = ScannedProduct(barcode: "1", name: "Ost", brand: nil, imageURL: nil, servingSizeText: nil,
                                     servingGrams: nil, packageGrams: nil,
                                     per100g: .init(calories: 350, proteinG: 27, carbsG: 0, fatG: 0, fiberG: nil, sugarsG: nil),
                                     nutriScore: nil, novaGroup: nil, fetchedAt: Date(timeIntervalSince1970: 0))
        XCTAssertFalse(PackageMatchEngine.labelIsComplete(partial))
    }

    func test_labelIsComplete_rejectsMacrosWithoutEnergy() {
        XCTAssertFalse(PackageMatchEngine.labelIsComplete(product("Kvarg", calories: 0)))
    }

    func test_labelIsComplete_acceptsWaterAndBeer() {
        XCTAssertTrue(PackageMatchEngine.labelIsComplete(ScannedProduct(
            barcode: "2", name: "Vatten", brand: nil, imageURL: nil, servingSizeText: nil, servingGrams: nil,
            packageGrams: nil, per100g: .zero, nutriScore: nil, novaGroup: nil,
            fetchedAt: Date(timeIntervalSince1970: 0), isDrink: true)))
        XCTAssertTrue(PackageMatchEngine.labelIsComplete(ScannedProduct(
            barcode: "3", name: "Lager", brand: nil, imageURL: nil, servingSizeText: nil, servingGrams: nil,
            packageGrams: nil, per100g: .init(calories: 42, proteinG: 0.3, carbsG: 3, fatG: 0, fiberG: nil, sugarsG: nil),
            nutriScore: nil, novaGroup: nil, fetchedAt: Date(timeIntervalSince1970: 0), isDrink: true)))
    }

    // MARK: - Remembered packages

    private func logged(_ name: String, package: ScannedProduct) -> EditableFoodItem {
        var food = item(name)
        food.usePackage(package)
        return food
    }

    func test_remembered_nextPhotoOfTheSameFood_getsThePackage() {
        let entry = PackageMatchEngine.memoryEntry(for: logged("Greek yogurt", package: product("Grekisk yoghurt 10 %")),
                                                   now: Date(timeIntervalSince1970: 0))
        let next = PackageMatchEngine.applyingRemembered([try! XCTUnwrap(entry)], to: [item("Greek yogurt", grams: 150)])
        XCTAssertEqual(next[0].packageBarcode, "7300000000011")
        XCTAssertEqual(next[0].packageFromMemory, true)
        XCTAssertEqual(next[0].grams, 150)
        XCTAssertEqual(next[0].calories, Int((119 * 1.5).rounded()))
    }

    func test_remembered_scannerUsingTheLoggedName_stillMatches() {
        let entry = PackageMatchEngine.memoryEntry(for: logged("Greek yogurt", package: product("Grekisk yoghurt 10 %")),
                                                   now: Date(timeIntervalSince1970: 0))
        let next = PackageMatchEngine.applyingRemembered([try! XCTUnwrap(entry)], to: [item("Grekisk yoghurt 10 %")])
        XCTAssertEqual(next[0].packageBarcode, "7300000000011")
    }

    func test_remembered_otherFoods_keepTheirEstimate() {
        let entry = PackageMatchEngine.memoryEntry(for: logged("Greek yogurt", package: product("Grekisk yoghurt 10 %")),
                                                   now: Date(timeIntervalSince1970: 0))
        let next = PackageMatchEngine.applyingRemembered([try! XCTUnwrap(entry)], to: [item("Granola")])
        XCTAssertNil(next[0].packageBarcode)
    }

    func test_remembered_freshScan_canCorrectIt() {
        let entry = PackageMatchEngine.memoryEntry(for: logged("Greek yogurt", package: product("Grekisk yoghurt 10 %")),
                                                   now: Date(timeIntervalSince1970: 0))
        let next = PackageMatchEngine.applyingRemembered([try! XCTUnwrap(entry)], to: [item("Greek yogurt")])
        XCTAssertTrue(next[0].takesPackage)
        XCTAssertEqual(PackageMatchEngine.bestMatch(for: product("Turkisk yoghurt"), in: next), next[0].id)
        var rescanned = next[0]
        rescanned.usePackage(product("Turkisk yoghurt"))
        XCTAssertNil(rescanned.packageFromMemory)
        XCTAssertFalse(rescanned.takesPackage)
    }

    func test_merged_newerPackageForTheSameFoodReplacesTheOlder() {
        let old = PackageMatchEngine.memoryEntry(for: logged("Milk", package: product("Mellanmjölk")),
                                                 now: Date(timeIntervalSince1970: 0))!
        var other = product("Lättmjölk")
        other = ScannedProduct(barcode: "7300000000028", name: other.name, brand: nil, imageURL: nil, servingSizeText: nil,
                               servingGrams: nil, packageGrams: nil, per100g: other.per100g, nutriScore: nil,
                               novaGroup: nil, fetchedAt: other.fetchedAt)
        let fresh = PackageMatchEngine.memoryEntry(for: logged("Milk", package: other), now: Date(timeIntervalSince1970: 10))!
        let merged = PackageMatchEngine.merged([fresh], into: [old], limit: 60)
        XCTAssertEqual(merged.map(\.product.barcode), ["7300000000028"])
    }

    func test_merged_keepsTheLimit() {
        let entries = (0..<5).map { index in
            PackageMemory.Entry(keys: ["food \(index)"], product: ScannedProduct(
                barcode: "\(index)", name: "Food \(index)", brand: nil, imageURL: nil, servingSizeText: nil,
                servingGrams: nil, packageGrams: nil, per100g: .zero, nutriScore: nil, novaGroup: nil,
                fetchedAt: Date(timeIntervalSince1970: 0)), date: Date(timeIntervalSince1970: 0))
        }
        XCTAssertEqual(PackageMatchEngine.merged(Array(entries.prefix(2)), into: Array(entries.suffix(3)), limit: 4).count, 4)
    }

    // MARK: - Fridge

    private func fridge(_ name: String, kcal: Double?, protein: Double = 10, carbs: Double = 60, fat: Double = 17)
        -> FridgeProduct {
        var product = FridgeProduct(name: name)
        product.per100g = kcal.map { .init(calories: $0, proteinG: protein, carbsG: carbs, fatG: fat, fiberG: nil, sugarsG: nil) }
        return product
    }

    func test_fridgePicks_plateMatchFirst_withoutNutritionOrUsed() {
        let granola = fridge("Rostad granola", kcal: 452)
        let quark = fridge("Kvarg", kcal: 63, protein: 11, carbs: 4, fat: 0.2)
        let noLabel = fridge("Ost", kcal: nil)
        let picks = PackageMatchEngine.fridgePicks([quark, noLabel, granola], in: [item("Granola")],
                                                   now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(picks.map(\.name), ["Rostad granola", "Kvarg"])
        XCTAssertEqual(picks.first?.barcode, "fridge:\(granola.id.uuidString)")

        var used = item("Granola")
        used.usePackage(try! XCTUnwrap(picks.first))
        let after = PackageMatchEngine.fridgePicks([quark, granola], in: [used], now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(after.map(\.name), ["Kvarg"])
    }

    func test_usePackage_withoutDrinkFlag_keepsTheRowsDrinkReading() {
        var water = item("Sparkling water", calories: 0).markedAsDrink(true)
        water.usePackage(product("Bubbelvatten", calories: 0))
        XCTAssertEqual(water.isDrink, true)
        XCTAssertNotNil(water.waterMillilitres)
    }

    func test_fridgeProductInLitres_isADrink() {
        var milk = FridgeProduct(name: "Mellanmjölk", amount: "1 l")
        milk.per100g = .init(calories: 46, proteinG: 3.5, carbsG: 4.8, fatG: 1.5, fiberG: nil, sugarsG: nil)
        XCTAssertEqual(PackageMatchEngine.product(from: milk, now: Date(timeIntervalSince1970: 0))?.isDrink, true)
        XCTAssertFalse(PackageMatchEngine.isLiquid("500 g"))
        XCTAssertTrue(PackageMatchEngine.isLiquid("33 cl"))
    }

    func test_draftWithoutPackageField_stillDecodes() throws {
        let encoded = try JSONEncoder().encode(item("Rice"))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "packageBarcode")
        let decoded = try JSONDecoder().decode(EditableFoodItem.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.packageBarcode)
    }
}
