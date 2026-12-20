import XCTest
import UIKit
@testable import Peptide

/// The smart scan path: `food-scan` request routing, decoding and
/// plausibility, the legacy fallback, and the mapping into library and
/// barcode-review shapes.
final class SmartScanTests: XCTestCase {

    private var session: URLSession!
    private var service: MealScannerService!
    private let endpoint = URL(string: "https://test-proxy.peptidesai.com/api/meal-scan")!

    override func setUp() {
        super.setUp()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        session = URLSession(configuration: config)
        service = MealScannerService(session: session, endpoint: endpoint, proxySecret: "test-shared-secret")
    }

    override func tearDown() {
        MockURLProtocol.reset()
        session = nil
        service = nil
        super.tearDown()
    }

    // MARK: - Service

    func test_smartScan_postsToFoodScanRoute_andDecodesItems() async throws {
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/food-scan")
            XCTAssertEqual(try Self.body(of: request)["mode"] as? String, "photo")
            return (Self.response(request, 200), Data(SmartFixtures.meal.utf8))
        }
        let scan = try await service.smartScan(image: tinyImage())

        XCTAssertEqual(scan.insight.kind, .meal)
        XCTAssertEqual(scan.insight.tips, ["Frying oil isn't visible."])
        XCTAssertEqual(scan.items.count, 1, "the implausible second row is dropped")
        let pasta = try XCTUnwrap(scan.items.first)
        XCTAssertEqual(pasta.calories, 395, "158 kcal/100 g × 250 g")
        XCTAssertEqual(pasta.per100g?.fiberG, 1.8)
        XCTAssertEqual(pasta.portionOptions?.map(\.label), ["Half plate"])
        XCTAssertEqual(pasta.price?.currency, "SEK")
    }

    func test_smartScan_fallsBackToLegacyRoute_whenFoodScanIsMissing() async throws {
        MockURLProtocol.handler = { request in
            if request.url?.path == "/api/food-scan" {
                return (Self.response(request, 404), Data())
            }
            return (Self.response(request, 200), Data(SmartFixtures.legacyItems.utf8))
        }
        let scan = try await service.smartScan(image: tinyImage())

        XCTAssertEqual(scan.items.map(\.name), ["Banana"])
        XCTAssertNil(scan.items.first?.price)
    }

    func test_smartScan_legacyFallback_dropsSubGramAndDenserThanFatItems() async throws {
        MockURLProtocol.handler = { request in
            if request.url?.path == "/api/food-scan" {
                return (Self.response(request, 404), Data())
            }
            return (Self.response(request, 200), Data(SmartFixtures.legacyImplausibleItems.utf8))
        }
        let scan = try await service.smartScan(image: tinyImage())

        XCTAssertEqual(scan.items.map(\.name), ["Banana", "Olive oil"], "label-rounded oil stays")
    }

    func test_parseSmartScan_onlyItemOverFiveThousandKcal_throwsImplausibleResult() {
        XCTAssertThrowsError(try service.parseSmartScan(from: Data(SmartFixtures.hugeTray.utf8))) { error in
            if case .implausibleResult = error as? MealScannerService.ScanError {} else {
                XCTFail("Expected implausibleResult, got \(error)")
            }
        }
    }

    func test_parseSmartScan_wholePackageOverItemTotals_keepsItem() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.sugarBag.utf8))
        XCTAssertEqual(scan.items.first?.per100g?.carbsG, 100)
    }

    func test_parseSmartScan_labelRoundedMacrosJustOver100g_keepsItem() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.roundedSeeds.utf8))
        XCTAssertEqual(scan.items.map(\.name), ["Chia seeds"])
    }

    func test_parseSmartScan_macrosOverOneHundredGramsPer100g_dropsItem() {
        XCTAssertThrowsError(try service.parseSmartScan(from: Data(SmartFixtures.impossibleMacros.utf8))) { error in
            if case .implausibleResult = error as? MealScannerService.ScanError {} else {
                XCTFail("Expected implausibleResult, got \(error)")
            }
        }
    }

    func test_smartScan_notFood_throwsNoFoodDetected() async {
        MockURLProtocol.handler = { request in
            (Self.response(request, 200), Data(SmartFixtures.notFood.utf8))
        }
        do {
            _ = try await service.smartScan(image: tinyImage())
            XCTFail("Expected noFoodDetected")
        } catch MealScannerService.ScanError.noFoodDetected {
        } catch {
            XCTFail("Expected noFoodDetected, got \(error)")
        }
    }

    func test_smartScan_declinedImage_throwsDeclined() async {
        MockURLProtocol.handler = { request in
            (Self.response(request, 422), Data(#"{"error":{"code":"refused"}}"#.utf8))
        }
        do {
            _ = try await service.smartScan(image: tinyImage())
            XCTFail("Expected declined")
        } catch MealScannerService.ScanError.declined {
        } catch {
            XCTFail("Expected declined, got \(error)")
        }
    }

    func test_describeMeal_sendsWords_andReturnsItems() async throws {
        MockURLProtocol.handler = { request in
            let body = try Self.body(of: request)
            XCTAssertEqual(body["mode"] as? String, "meal")
            XCTAssertEqual(body["text"] as? String, "spaghetti, a big plate")
            return (Self.response(request, 200), Data(SmartFixtures.meal.utf8))
        }
        let scan = try await service.describeMeal("spaghetti, a big plate")
        XCTAssertEqual(scan.items.map(\.name), ["Spaghetti"])
    }

    func test_describeProduct_sendsProductFacts() async throws {
        MockURLProtocol.handler = { request in
            let body = try Self.body(of: request)
            XCTAssertEqual(body["mode"] as? String, "product")
            let product = try XCTUnwrap(body["product"] as? [String: String])
            XCTAssertEqual(product["query"], "oatly barista 1 l")
            XCTAssertNil(product["brand"], "empty fields are not sent")
            return (Self.response(request, 200), Data(SmartFixtures.product.utf8))
        }
        let scan = try await service.describeProduct(.init(query: "oatly barista 1 l"))

        XCTAssertEqual(scan.package?.totalGrams, 1000)
        XCTAssertEqual(scan.items.first?.brand, "Oatly")
    }

    func test_smartScan_sendsUserCorrections() async throws {
        let fix = ScanCorrection(seen: "Spaghetti", seenGrams: 250, loggedAs: "Fullkornspasta",
                                 grams: 180, brand: nil, date: Date())
        MockURLProtocol.handler = { request in
            let sent = try XCTUnwrap(try Self.body(of: request)["corrections"] as? [[String: Any]])
            XCTAssertEqual(sent.first?["logged_as"] as? String, "Fullkornspasta")
            XCTAssertEqual(sent.first?["seen_grams"] as? Double, 250)
            XCTAssertNil(sent.first?["brand"])
            return (Self.response(request, 200), Data(SmartFixtures.meal.utf8))
        }
        _ = try await service.smartScan(image: tinyImage(), corrections: [fix])
    }

    func test_followUpQuestion_attachesToItsItem_andDropsBadAnswers() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.meal.utf8))
        let question = try XCTUnwrap(scan.items.first?.question)
        XCTAssertEqual(question.question, "Tossed in oil?")
        XCTAssertEqual(question.answers.map(\.label), ["No", "Yes"], "duplicate and implausible answers dropped")
    }

    func test_answeringQuestion_swapsValues_keepsUserPortion() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.meal.utf8))
        var item = EditableFoodItem(from: try XCTUnwrap(scan.items.first))
        item.grams = 125
        item.answer(1)
        XCTAssertEqual(item.grams, 130, "half the plate, plus the oil's share")
        XCTAssertEqual(item.calories, 247)
        item.answer(0)
        XCTAssertEqual(item.grams, 125)

        item.answer(1)
        item.correctNutrition(LoggableMeal(calories: 100, proteinG: 1, carbsG: 1, fatG: 1))
        XCTAssertNil(item.openQuestion, "a manual edit retires the question")
        item.resetNutrition()
        XCTAssertEqual(item.selectedAnswer, 0)
    }

    func test_parseSmartScan_micronutrients_keptPerItem_andImplausibleValuesDropped() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.salmonWithMicros.utf8))
        let micros = try XCTUnwrap(scan.items.first?.per100g?.micros)
        XCTAssertEqual(micros.potassiumMg, 363)
        XCTAssertEqual(micros.vitaminB12Ug, 3.2)
        XCTAssertEqual(micros.saturatedFatG, 3.1)
        XCTAssertEqual(micros.unsaturatedFatG, 9.4)
        XCTAssertEqual(micros.cholesterolMg, 55)
        XCTAssertNil(micros.vitaminDUg, "a negative amount is unknown, not zero")
        XCTAssertNil(scan.items.last?.per100g?.micros, "null from the model stores nothing")
    }

    func test_parseSmartScan_withoutMicronutrients_stillDecodes() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.meal.utf8))
        XCTAssertNil(scan.items.first?.per100g?.micros, "proxies before micronutrients omit the field")
    }

    func test_answerAndManualEdit_keepTheItemsMicronutrients() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.salmonWithMicros.utf8))
        var item = EditableFoodItem(from: try XCTUnwrap(scan.items.first))
        item.answer(1)
        XCTAssertEqual(item.per100g.calories, 245)
        XCTAssertEqual(item.per100g.micros?.ironMg, 0.3)
        item.correctNutrition(LoggableMeal(calories: 300, proteinG: 30, carbsG: 0, fatG: 20))
        XCTAssertEqual(item.per100g.micros?.sodiumMg, 59)
    }

    // MARK: - Correction memory

    @MainActor
    func test_correctionMemory_keepsRenamesAndBigPortionChanges_only() {
        let memory = ScanCorrectionMemory(defaults: freshDefaults())
        memory.record(seen: "spaghetti", seenGrams: 250, loggedAs: "Spaghetti", grams: 240, brand: nil)
        XCTAssertTrue(memory.corrections.isEmpty, "same name, 4% off is not a correction")

        memory.record(seen: "spaghetti", seenGrams: 250, loggedAs: "Spaghetti", grams: 180, brand: nil)
        memory.record(seen: "oat drink", seenGrams: 200, loggedAs: "Oatly Barista", grams: 200, brand: "Oatly")
        XCTAssertEqual(memory.corrections.map(\.loggedAs), ["Oatly Barista", "Spaghetti"], "newest first")
    }

    @MainActor
    func test_correctionMemory_replacesSameFood_persists_andErases() {
        let defaults = freshDefaults()
        let memory = ScanCorrectionMemory(defaults: defaults)
        memory.record(seen: "Spaghetti", seenGrams: 250, loggedAs: "Pasta", grams: 250, brand: nil)
        memory.record(seen: "spaghetti ", seenGrams: 250, loggedAs: "Fullkornspasta", grams: 180, brand: nil)

        let reloaded = ScanCorrectionMemory(defaults: defaults)
        XCTAssertEqual(reloaded.corrections.map(\.loggedAs), ["Fullkornspasta"])

        reloaded.eraseAll()
        XCTAssertTrue(ScanCorrectionMemory(defaults: defaults).corrections.isEmpty)
    }

    @MainActor
    func test_correctionMemory_capsStoredAndSent() {
        let memory = ScanCorrectionMemory(defaults: freshDefaults())
        for index in 0..<(ScanCorrectionMemory.maxStored + 5) {
            memory.record(seen: "food \(index)", seenGrams: 100, loggedAs: "mine \(index)", grams: 100, brand: nil)
        }
        XCTAssertEqual(memory.corrections.count, ScanCorrectionMemory.maxStored)
        XCTAssertEqual(memory.recent.count, ScanCorrectionMemory.maxSent)
        XCTAssertEqual(memory.recent.first?.loggedAs, "mine \(ScanCorrectionMemory.maxStored + 4)")
    }

    @MainActor
    func test_correctionMemoryRevert_undoneLog_restoresReplacedFix() throws {
        let memory = ScanCorrectionMemory(defaults: freshDefaults())
        memory.record(seen: "spaghetti", seenGrams: 250, loggedAs: "Pasta", grams: 250, brand: nil,
                      now: Date(timeIntervalSince1970: 1))
        let recorded = try XCTUnwrap(memory.record(seen: "spaghetti", seenGrams: 250, loggedAs: "Rice", grams: 120,
                                                   brand: nil, now: Date(timeIntervalSince1970: 2)))
        memory.revert([recorded])
        XCTAssertEqual(memory.corrections.map(\.loggedAs), ["Pasta"])
    }

    @MainActor
    func test_correctionMemoryRevert_sameFoodTwiceInOneLog_unwindsToFixBeforeLog() {
        let memory = ScanCorrectionMemory(defaults: freshDefaults())
        memory.record(seen: "oats", seenGrams: 100, loggedAs: "Porridge", grams: 100, brand: nil,
                      now: Date(timeIntervalSince1970: 1))
        let recorded = [
            memory.record(seen: "oats", seenGrams: 100, loggedAs: "Muesli", grams: 100, brand: nil,
                          now: Date(timeIntervalSince1970: 2)),
            memory.record(seen: "oats", seenGrams: 100, loggedAs: "Granola", grams: 100, brand: nil,
                          now: Date(timeIntervalSince1970: 3)),
        ].compactMap { $0 }
        memory.revert(recorded)
        XCTAssertEqual(memory.corrections.map(\.loggedAs), ["Porridge"])
    }

    @MainActor
    func test_correctionMemoryRevert_overwrittenByLaterScan_keepsLaterFix() throws {
        let memory = ScanCorrectionMemory(defaults: freshDefaults())
        let undone = try XCTUnwrap(memory.record(seen: "tea", seenGrams: 250, loggedAs: "Green tea", grams: 250,
                                                 brand: nil, now: Date(timeIntervalSince1970: 1)))
        memory.record(seen: "tea", seenGrams: 250, loggedAs: "Rooibos", grams: 250, brand: nil,
                      now: Date(timeIntervalSince1970: 2))
        memory.revert([undone])
        XCTAssertEqual(memory.corrections.map(\.loggedAs), ["Rooibos"])
    }

    // MARK: - Mapping

    func test_customFoodFromScan_usesPackageServing_andPricePer100g() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.product.utf8))
        let food = try XCTUnwrap(SmartFoodLogic.customFood(from: scan))

        XCTAssertEqual(food.name, "Barista Oat Drink")
        XCTAssertEqual(food.servingGrams, 250)
        XCTAssertEqual(food.servingLabel, "1 glass")
        // 22–26 SEK for the 1000 g carton → 2.2–2.6 per 100 g.
        XCTAssertEqual(food.pricePer100g?.low ?? 0, 2.2, accuracy: 0.001)
        XCTAssertEqual(food.typicalPrice?.high ?? 0, 6.5, accuracy: 0.001, "one 250 g serving")
    }

    func test_servingItem_packagePhoto_startsAtLabelServing_keepsWholePackOption() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.product.utf8))
        let item = try XCTUnwrap(scan.items.first)
        let serving = SmartFoodLogic.servingItem(item, package: scan.package)

        XCTAssertEqual(serving.grams, 250)
        XCTAssertEqual(serving.quantityLabel, "1 glass")
        XCTAssertEqual(serving.calories, 148, "59 kcal per 100 g × 250 g")
        XCTAssertEqual(serving.per100g, item.per100g)
        XCTAssertEqual(serving.portionOptions?.last?.grams, 1000)
        XCTAssertEqual(serving.price?.low ?? 0, 5.5, accuracy: 0.001, "22 SEK carton × 250/1000")
    }

    func test_servingItem_noPackageServing_keepsItem() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.meal.utf8))
        let item = try XCTUnwrap(scan.items.first)
        XCTAssertEqual(SmartFoodLogic.servingItem(item, package: nil), item)
    }

    private func barcodeProduct(servingGrams: Double?, packageGrams: Double?) -> ScannedProduct {
        ScannedProduct(barcode: "7310865000000", name: "Oats", brand: nil, imageURL: nil,
                       servingSizeText: nil, servingGrams: servingGrams, packageGrams: packageGrams,
                       per100g: .zero, nutriScore: nil, novaGroup: nil, fetchedAt: Date())
    }

    func test_fillingNamelessProduct_takesAtlasAIName_andDrinkKind() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.flavouredWater.utf8))
        var nameless = barcodeProduct(servingGrams: nil, packageGrams: 500)
        nameless.nameMissing = true
        let filled = SmartFoodLogic.product(nameless, fillingFrom: scan)
        XCTAssertEqual(filled.name, "Loka Päron")
        XCTAssertEqual(filled.brand, "Loka")
        XCTAssertEqual(filled.isDrink, true)
        XCTAssertEqual(filled.nameMissing, false)
    }

    func test_recordNamedAs_namelessRecord_takesNameButKeepsDatabaseNutrition() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.flavouredWater.utf8))
        var nameless = barcodeProduct(servingGrams: nil, packageGrams: 500)
        nameless.nameMissing = true
        let filled = SmartFoodLogic.product(nameless, fillingFrom: scan)
        let named = try XCTUnwrap(SmartFoodLogic.record(nameless, namedAs: filled))
        XCTAssertEqual(named.name, "Loka Päron")
        XCTAssertEqual(named.brand, "Loka")
        XCTAssertEqual(named.nameMissing, false)
        XCTAssertEqual(named.per100g, nameless.per100g)
        XCTAssertEqual(named.barcode, nameless.barcode)
        XCTAssertNil(named.isDrink)
    }

    func test_recordNamedAs_namedRecord_isNil() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.flavouredWater.utf8))
        let record = barcodeProduct(servingGrams: nil, packageGrams: 500)
        let filled = SmartFoodLogic.product(record, fillingFrom: scan)
        XCTAssertNil(SmartFoodLogic.record(record, namedAs: filled))
    }

    func test_fillingFrom_recordWithMacros_staysADatabaseRecord() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.flavouredWater.utf8))
        var record = barcodeProduct(servingGrams: nil, packageGrams: 500)
        record.fromFoodDatabase = true
        XCTAssertEqual(SmartFoodLogic.product(record, fillingFrom: scan).fromFoodDatabase, true)
    }

    func test_fillingFrom_macrosFilledByTheScan_isNoLongerADatabaseRecord() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.flavouredWater.utf8))
        var record = barcodeProduct(servingGrams: nil, packageGrams: 500)
        record.fromFoodDatabase = true
        record.nutritionMissing = true
        XCTAssertNil(SmartFoodLogic.product(record, fillingFrom: scan).fromFoodDatabase)
    }

    func test_recordNamedAs_keepsTheDatabaseFlag() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.flavouredWater.utf8))
        var nameless = barcodeProduct(servingGrams: nil, packageGrams: 500)
        nameless.nameMissing = true
        nameless.fromFoodDatabase = true
        let filled = SmartFoodLogic.product(nameless, fillingFrom: scan)
        XCTAssertEqual(try XCTUnwrap(SmartFoodLogic.record(nameless, namedAs: filled)).fromFoodDatabase, true)
    }

    func test_cachedProductWithoutTheFlag_decodesAsNotFromTheDatabase() throws {
        var record = barcodeProduct(servingGrams: nil, packageGrams: 500)
        record.fromFoodDatabase = true
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        json.removeValue(forKey: "fromFoodDatabase")
        let decoded = try JSONDecoder().decode(ScannedProduct.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.fromFoodDatabase)
    }

    func test_ownFoodUnderARealBarcode_isNotADatabaseRecord() {
        let mine = CustomFood(name: "Loka", per100g: .zero, barcode: "7310070765028", updatedAt: Date(timeIntervalSince1970: 1))
        XCTAssertNil(mine.toScannedProduct(barcode: "7310070765028").fromFoodDatabase)
    }

    func test_fillingNamedProduct_keepsDatabaseName() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.flavouredWater.utf8))
        let filled = SmartFoodLogic.product(barcodeProduct(servingGrams: nil, packageGrams: 500), fillingFrom: scan)
        XCTAssertEqual(filled.name, "Oats")
    }

    func test_productQuery_namelessRecord_sendsPackshotNotPlaceholder() {
        let withPicture = ScannedProduct(
            barcode: "7310865000000", name: "Unknown product", brand: nil,
            imageURL: URL(string: "https://images.openfoodfacts.org/images/products/731/front.400.jpg"),
            servingSizeText: nil, servingGrams: nil, packageGrams: 500, per100g: .zero,
            nutriScore: nil, novaGroup: nil, fetchedAt: Date(), nameMissing: true
        )
        let payload = MealScannerService.ProductQuery(product: withPicture).payload
        XCTAssertNil(payload["name"])
        XCTAssertEqual(payload["image_url"], "https://images.openfoodfacts.org/images/products/731/front.400.jpg")
        XCTAssertNil(MealScannerService.ProductQuery(product: barcodeProduct(servingGrams: nil, packageGrams: nil)).payload["image_url"])
    }

    func test_myFoodForBarcode_picksNewestMatch() {
        let old = CustomFood(name: "Loka", per100g: .zero, barcode: "7310070765028", updatedAt: Date(timeIntervalSince1970: 1))
        let new = CustomFood(name: "Loka Päron", per100g: .zero, barcode: "7310070765028", updatedAt: Date(timeIntervalSince1970: 2))
        let other = CustomFood(name: "Oats", per100g: .zero, updatedAt: Date(timeIntervalSince1970: 3))
        XCTAssertEqual(SmartFoodLogic.myFood(forBarcode: "7310070765028", in: [old, other, new])?.name, "Loka Päron")
        XCTAssertNil(SmartFoodLogic.myFood(forBarcode: "1", in: [old, other, new]))
    }

    func test_correctedFood_scalesTypedPortionToPer100g_andKeepsBarcodeAndID() throws {
        let existing = CustomFood(name: "Oats", per100g: .zero, barcode: "7310865000000")
        let typed = LoggableMeal(calories: 150, proteinG: 5, carbsG: 27, fatG: 3)
        let food = try XCTUnwrap(SmartFoodLogic.correctedFood(
            barcodeProduct(servingGrams: nil, packageGrams: nil), portionGrams: 40, typed: typed, existing: existing
        ))
        XCTAssertEqual(food.id, existing.id)
        XCTAssertEqual(food.barcode, "7310865000000")
        XCTAssertEqual(food.per100g.calories, 375)
        XCTAssertEqual(food.per100g.proteinG, 12.5)
        XCTAssertEqual(food.per100g.carbsG, 67.5)
        XCTAssertEqual(food.per100g.fatG, 7.5)
        XCTAssertEqual(food.toScannedProduct(barcode: "7310865000000").barcode, "7310865000000")
    }

    func test_correctedFood_keepsFiberSugarsAndMicros() throws {
        let label = ScannedProduct.Nutriments(
            calories: 60, proteinG: 4, carbsG: 7, fatG: 1.5, fiberG: 0.5, sugarsG: 6,
            micros: Micronutrients(sodiumMg: 40, calciumMg: 120)
        )
        let yoghurt = ScannedProduct(
            barcode: "7310865000000", name: "Yoghurt", brand: nil, imageURL: nil,
            servingSizeText: nil, servingGrams: nil, packageGrams: 1000, per100g: label,
            nutriScore: nil, novaGroup: nil, fetchedAt: Date()
        )
        let food = try XCTUnwrap(SmartFoodLogic.correctedFood(
            yoghurt, portionGrams: 200, typed: LoggableMeal(calories: 140, proteinG: 8, carbsG: 14, fatG: 3), existing: nil
        ))
        XCTAssertEqual(food.per100g.calories, 70)
        XCTAssertEqual(food.per100g.fiberG, 0.5)
        XCTAssertEqual(food.per100g.sugarsG, 6)
        XCTAssertEqual(food.per100g.micros, Micronutrients(sodiumMg: 40, calciumMg: 120))
    }

    func test_correctedFood_zeroPortion_isNil() {
        XCTAssertNil(SmartFoodLogic.correctedFood(
            barcodeProduct(servingGrams: nil, packageGrams: nil), portionGrams: 0,
            typed: LoggableMeal(calories: 1, proteinG: 0, carbsG: 0, fatG: 0), existing: nil
        ))
    }

    func test_customFood_savedBeforeBarcodeField_stillDecodes() throws {
        let data = try JSONEncoder().encode(CustomFood(name: "Oats", per100g: .zero))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "barcode")
        json.removeValue(forKey: "isDrink")
        let food = try JSONDecoder().decode(CustomFood.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(food.barcode)
        XCTAssertNil(food.isDrink)
    }

    func test_customFoodFromProduct_largePackageWithoutServing_keepsServingEmpty() {
        let food = SmartFoodLogic.customFood(from: barcodeProduct(servingGrams: nil, packageGrams: 1000), pricePer100g: nil)
        XCTAssertNil(food.servingGrams)
        XCTAssertNil(food.servingLabel)
        XCTAssertEqual(food.toScannedProduct().defaultPortion, .grams(100))
    }

    func test_customFoodFromProduct_smallPackageWithoutServing_servesWholePackage() {
        let food = SmartFoodLogic.customFood(from: barcodeProduct(servingGrams: nil, packageGrams: 330), pricePer100g: nil)
        XCTAssertEqual(food.servingGrams, 330)
        XCTAssertEqual(food.servingLabel, String(localized: "1 package"))
    }

    func test_productFillingFromScan_neverOverwritesDatabaseValues() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.product.utf8))
        let known = ScannedProduct(barcode: "7394376616228", name: "Barista", brand: "Oatly", imageURL: nil,
                                   servingSizeText: "1 cup", servingGrams: 200, packageGrams: nil,
                                   per100g: .zero, nutriScore: nil, novaGroup: nil, fetchedAt: Date())
        let filled = SmartFoodLogic.product(known, fillingFrom: scan)

        XCTAssertEqual(filled.servingGrams, 200)
        XCTAssertEqual(filled.servingSizeText, "1 cup")
        XCTAssertEqual(filled.packageGrams, 1000, "the missing net weight is filled")
    }

    func test_productFillingFromScan_withNoDatabaseNutrition_usesScanPer100g() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.product.utf8))
        let empty = ScannedProduct(barcode: "7394376616228", name: "Barista", brand: "Oatly", imageURL: nil,
                                   servingSizeText: nil, servingGrams: nil, packageGrams: nil,
                                   per100g: .zero, nutriScore: nil, novaGroup: nil, fetchedAt: Date(),
                                   nutritionMissing: true)
        XCTAssertFalse(empty.hasNutrition)

        let filled = SmartFoodLogic.product(empty, fillingFrom: scan)

        XCTAssertTrue(filled.hasNutrition)
        XCTAssertEqual(filled.per100g.calories, 59)
        XCTAssertEqual(filled.per100g.proteinG, 1.1)
    }

    func test_productFillingFromScan_withDatabaseNutrition_keepsDatabaseValues() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.product.utf8))
        let label = ScannedProduct.Nutriments(calories: 46, proteinG: 1, carbsG: 6.6, fatG: 1.5, fiberG: nil, sugarsG: nil)
        let known = ScannedProduct(barcode: "7394376616228", name: "Barista", brand: "Oatly", imageURL: nil,
                                   servingSizeText: nil, servingGrams: nil, packageGrams: nil,
                                   per100g: label, nutriScore: nil, novaGroup: nil, fetchedAt: Date())

        XCTAssertEqual(SmartFoodLogic.product(known, fillingFrom: scan).per100g, label)
    }

    func test_packagePhoto_becomesReviewableProduct_underScannedBarcode() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.product.utf8))
        let product = try XCTUnwrap(SmartFoodLogic.product(from: scan, barcode: "7394376616228"))

        XCTAssertEqual(product.barcode, "7394376616228")
        XCTAssertEqual(product.readFromPackage, true)
        XCTAssertNil(product.fromFoodDatabase)
        XCTAssertEqual(product.defaultPortion, .servings(1))
        XCTAssertEqual(product.loggable(for: .wholePackage)?.calories, 590)
    }

    func test_priceTotal_refusesToMixCurrencies() {
        let sek = FoodPriceEstimate(low: 10, high: 20, currency: "SEK", basis: .store)
        let eur = FoodPriceEstimate(low: 1, high: 2, currency: "EUR", basis: .store)
        XCTAssertEqual(FoodPriceEstimate.total([sek, sek])?.high, 40)
        XCTAssertNil(FoodPriceEstimate.total([sek, eur]))
        XCTAssertFalse(FoodPriceEstimate(low: 5, high: 1, currency: "SEK", basis: .store).isPlausible)
    }

    func test_editableItem_scalesPriceWithPortion() throws {
        let scan = try service.parseSmartScan(from: Data(SmartFixtures.meal.utf8))
        var item = EditableFoodItem(from: try XCTUnwrap(scan.items.first))
        item.grams = 125
        XCTAssertEqual(item.price?.low ?? 0, 10, accuracy: 0.001, "half the plate, half the price")
        XCTAssertEqual(item.component.per100g.fiberG, 1.8, "fibre now reaches the diary")
    }

    // MARK: - Helpers

    private func freshDefaults() -> UserDefaults {
        let suite = "SmartScanTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return UserDefaults(suiteName: suite)!
    }

    private func tinyImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }

    private static func response(_ request: URLRequest, _ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": "application/json"])!
    }

    /// URLSession hands the body to URLProtocol as a stream.
    private static func body(of request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
        }
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

private enum SmartFixtures {
    static let meal = """
    {"model":"claude-opus-5-5","result":{
      "kind":"meal","title":"Spaghetti","summary":"A plate of spaghetti.","tips":["Frying oil isn't visible.", ""],
      "package":null,
      "items":[
        {"name":"Spaghetti","brand":null,"portion_label":"1 plate","grams":250,
         "portion_options":[{"label":"Half plate","grams":125}],
         "per_100g":{"calories":158,"protein_g":5.8,"carbs_g":31,"fat_g":0.9,"fiber_g":1.8,"sugars_g":0.6},
         "confidence":0.9,"price":{"low":20,"high":30,"currency":"SEK","basis":"homemade"}},
        {"name":"Mystery","brand":null,"portion_label":"1","grams":100,"portion_options":[],
         "per_100g":{"calories":4000,"protein_g":1,"carbs_g":1,"fat_g":1,"fiber_g":0,"sugars_g":0},
         "confidence":0.5,"price":null}
      ],
      "questions":[
        {"item_index":1,"question":"Mystery?","options":[]},
        {"item_index":0,"question":"Tossed in oil?","options":[
          {"label":"No","grams":250,"per_100g":{"calories":158,"protein_g":5.8,"carbs_g":31,"fat_g":0.9,"fiber_g":1.8,"sugars_g":0.6}},
          {"label":"Yes","grams":260,"per_100g":{"calories":190,"protein_g":5.6,"carbs_g":29.8,"fat_g":4.7,"fiber_g":1.7,"sugars_g":0.6}},
          {"label":"yes","grams":260,"per_100g":{"calories":190,"protein_g":5.6,"carbs_g":29.8,"fat_g":4.7,"fiber_g":1.7,"sugars_g":0.6}},
          {"label":"Lard","grams":260,"per_100g":{"calories":1900,"protein_g":0,"carbs_g":0,"fat_g":100,"fiber_g":0,"sugars_g":0}}
        ]}
      ]}}
    """

    static let product = """
    {"model":"claude-opus-5-5","result":{
      "kind":"packaged_product","title":"Oatly Barista","summary":"Oat drink for coffee.","tips":[],
      "package":{"total_grams":1000,"serving_grams":250,"serving_label":"1 glass"},
      "items":[
        {"name":"Barista Oat Drink","brand":"Oatly","portion_label":"1 carton","grams":1000,
         "portion_options":[{"label":"1 glass","grams":250},{"label":"Splash in coffee","grams":30}],
         "per_100g":{"calories":59,"protein_g":1.1,"carbs_g":6.6,"fat_g":3.0,"fiber_g":0.8,"sugars_g":3.4},
         "confidence":0.95,"price":{"low":22,"high":26,"currency":"SEK","basis":"store"}}
      ]}}
    """

    static let notFood = """
    {"model":"claude-opus-5-5","result":{
      "kind":"not_food","title":"Book","summary":"This is a book.","tips":[],"package":null,"items":[]}}
    """

    static let hugeTray = """
    {"model":"claude-opus-5-5","result":{
      "kind":"meal","title":"Tray","summary":"A tray.","tips":[],"package":null,
      "items":[
        {"name":"Butter tray","brand":null,"portion_label":"1 tray","grams":5000,"portion_options":[],
         "per_100g":{"calories":900,"protein_g":0,"carbs_g":0,"fat_g":100,"fiber_g":0,"sugars_g":0},
         "confidence":0.9,"price":null}
      ]}}
    """

    static let impossibleMacros = """
    {"model":"claude-opus-5-5","result":{
      "kind":"meal","title":"Bar","summary":"A bar.","tips":[],"package":null,
      "items":[
        {"name":"Protein bar","brand":null,"portion_label":"1 bar","grams":60,"portion_options":[],
         "per_100g":{"calories":500,"protein_g":60,"carbs_g":60,"fat_g":20,"fiber_g":0,"sugars_g":0},
         "confidence":0.9,"price":null}
      ]}}
    """

    static let sugarBag = """
    {"model":"claude-opus-5-5","result":{
      "kind":"packaged_product","title":"Strösocker","summary":"A bag of sugar.","tips":[],
      "package":{"total_grams":2000,"serving_grams":null,"serving_label":null},
      "items":[
        {"name":"Strösocker","brand":"Dansukker","portion_label":"1 bag","grams":2000,"portion_options":[],
         "per_100g":{"calories":400,"protein_g":0,"carbs_g":100,"fat_g":0,"fiber_g":0,"sugars_g":100},
         "confidence":0.95,"price":null}
      ]}}
    """

    static let flavouredWater = """
    {"model":"claude-opus-5-5","result":{
      "kind":"drink","title":"Loka Päron","summary":"Flavoured sparkling water.","tips":[],
      "package":{"total_grams":500,"serving_grams":null,"serving_label":null},
      "items":[
        {"name":"Loka Päron","brand":"Loka","portion_label":"1 bottle (50 cl)","grams":500,"portion_options":[],
         "per_100g":{"calories":0,"protein_g":0,"carbs_g":0,"fat_g":0,"fiber_g":0,"sugars_g":0},
         "confidence":0.8,"price":null}
      ]}}
    """

    static let roundedSeeds = """
    {"model":"claude-opus-5-5","result":{
      "kind":"ingredient","title":"Chia","summary":"Chia seeds.","tips":[],"package":null,
      "items":[
        {"name":"Chia seeds","brand":null,"portion_label":"1 tbsp","grams":12,"portion_options":[],
         "per_100g":{"calories":486,"protein_g":17,"carbs_g":42,"fat_g":42,"fiber_g":34,"sugars_g":0},
         "confidence":0.9,"price":null}
      ]}}
    """

    static let salmonWithMicros = """
    {"model":"claude-opus-5-5","result":{
      "kind":"meal","title":"Salmon","summary":"Baked salmon.","tips":[],"package":null,
      "items":[
        {"name":"Salmon","brand":null,"portion_label":"1 fillet","grams":150,"portion_options":[],
         "per_100g":{"calories":208,"protein_g":20,"carbs_g":0,"fat_g":13,"fiber_g":0,"sugars_g":0},
         "micros_per_100g":{"sodium_mg":59,"potassium_mg":363,"iron_mg":0.3,"calcium_mg":9,"vitamin_d_ug":-1,"vitamin_b12_ug":3.2,"saturated_fat_g":3.1,"unsaturated_fat_g":9.4,"cholesterol_mg":55},
         "confidence":0.9,"price":null},
        {"name":"Lemon","brand":null,"portion_label":"1 wedge","grams":10,"portion_options":[],
         "per_100g":{"calories":29,"protein_g":1.1,"carbs_g":9,"fat_g":0.3,"fiber_g":2.8,"sugars_g":2.5},
         "micros_per_100g":null,"confidence":0.9,"price":null}
      ],
      "questions":[
        {"item_index":0,"question":"Butter on top?","options":[
          {"label":"No","grams":150,"per_100g":{"calories":208,"protein_g":20,"carbs_g":0,"fat_g":13,"fiber_g":0,"sugars_g":0}},
          {"label":"Yes","grams":160,"per_100g":{"calories":245,"protein_g":19,"carbs_g":0,"fat_g":17,"fiber_g":0,"sugars_g":0}}
        ]}
      ]}}
    """

    static let legacyImplausibleItems = """
    {"content":[{"type":"text","text":"{\\"meal_name\\":null,\\"items\\":[{\\"name\\":\\"Crumb\\",\\"quantity_label\\":\\"a crumb\\",\\"grams\\":0.4,\\"calories\\":50,\\"protein_g\\":1,\\"carbs_g\\":5,\\"fat_g\\":2,\\"confidence\\":0.9},{\\"name\\":\\"Dense\\",\\"quantity_label\\":\\"1 spoon\\",\\"grams\\":10,\\"calories\\":500,\\"protein_g\\":0,\\"carbs_g\\":0,\\"fat_g\\":10,\\"confidence\\":0.9},{\\"name\\":\\"Banana\\",\\"quantity_label\\":\\"1 banana\\",\\"grams\\":120,\\"calories\\":105,\\"protein_g\\":1,\\"carbs_g\\":27,\\"fat_g\\":0,\\"confidence\\":0.9},{\\"name\\":\\"Olive oil\\",\\"quantity_label\\":\\"1 tsp\\",\\"grams\\":4,\\"calories\\":40,\\"protein_g\\":0,\\"carbs_g\\":0,\\"fat_g\\":4,\\"confidence\\":0.9}]}"}]}
    """

    static let legacyItems = """
    {"content":[{"type":"text","text":"{\\"meal_name\\":null,\\"items\\":[{\\"name\\":\\"Banana\\",\\"quantity_label\\":\\"1 banana\\",\\"grams\\":120,\\"calories\\":105,\\"protein_g\\":1,\\"carbs_g\\":27,\\"fat_g\\":0,\\"confidence\\":0.9}]}"}]}
    """
}
