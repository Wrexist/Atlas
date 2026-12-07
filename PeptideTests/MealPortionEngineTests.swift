import XCTest
@testable import Peptide

/// Three sausages logged from a photo showed up in the diary as "Kokt korv,
/// 432 kcal" with no count: the scanner called all three one serving, and
/// the row never said how much was eaten. These pin the count from every
/// log path and the scanner's piece count through to the diary.
final class MealPortionEngineTests: XCTestCase {

    // MARK: - Label counts

    func test_leadingCount_countedLabels_returnTheCount() {
        XCTAssertEqual(MealPortionEngine.leadingCount(in: "3 korvar"), 3)
        XCTAssertEqual(MealPortionEngine.leadingCount(in: "2 slices"), 2)
        XCTAssertEqual(MealPortionEngine.leadingCount(in: "6 st"), 6)
        XCTAssertEqual(MealPortionEngine.leadingCount(in: "1 can (330 ml)"), 1)
        XCTAssertEqual(MealPortionEngine.leadingCount(in: "2x ägg"), 2)
    }

    func test_leadingCount_amountsAndUncountedLabels_returnNil() {
        XCTAssertNil(MealPortionEngine.leadingCount(in: "330 ml"))
        XCTAssertNil(MealPortionEngine.leadingCount(in: "150 g"))
        XCTAssertNil(MealPortionEngine.leadingCount(in: "2 msk"))
        XCTAssertNil(MealPortionEngine.leadingCount(in: "1,5 dl"))
        XCTAssertNil(MealPortionEngine.leadingCount(in: "1/2 pizza"))
        XCTAssertNil(MealPortionEngine.leadingCount(in: "a bowl"))
        XCTAssertNil(MealPortionEngine.leadingCount(in: "250 sausages"), "past a plateful it is a weight")
    }

    // MARK: - Pieces

    func test_pieces_servingsTimesTheCountTheLabelNames() {
        XCTAssertEqual(MealPortionEngine.pieces(grams: 180, servingGrams: 180, servingLabel: "3 korvar"), 3)
        XCTAssertEqual(MealPortionEngine.pieces(grams: 180, servingGrams: 60, servingLabel: "1 korv"), 3)
        XCTAssertEqual(MealPortionEngine.pieces(grams: 660, servingGrams: 330, servingLabel: "1 can (330 ml)"), 2)
        XCTAssertEqual(MealPortionEngine.pieces(grams: 90, servingGrams: 60, servingLabel: nil), 1.5)
    }

    func test_pieces_offHalfPieceOrNoServing_isNil() {
        XCTAssertNil(MealPortionEngine.pieces(grams: 137, servingGrams: 60, servingLabel: nil))
        XCTAssertNil(MealPortionEngine.pieces(grams: 180, servingGrams: nil, servingLabel: "3 korvar"))
        XCTAssertNil(MealPortionEngine.pieces(grams: 20, servingGrams: 60, servingLabel: nil))
    }

    // MARK: - Diary entries

    func test_portion_legacyPhotoOfThreeSausages_showsThreePieces() throws {
        let entry = entry(food(grams: 180, servingGrams: 180, servingLabel: "3 korvar"))
        let portion = try XCTUnwrap(MealPortionEngine.portion(of: entry))
        XCTAssertEqual(portion.count, 3)
        XCTAssertEqual(portion.unit, .pieces)
        XCTAssertEqual(portion.grams, 180)
    }

    func test_portion_barcodeTwoCans_showsTwoServingsNotPieces() {
        let entry = entry(food(grams: 660, servingGrams: 330, servingLabel: "1 can (330 ml)", isDrink: true))
        XCTAssertEqual(MealPortionEngine.portion(of: entry)?.count, 2)
        XCTAssertEqual(MealPortionEngine.portion(of: entry)?.unit, .servings)
        XCTAssertEqual(MealPortionEngine.portion(of: entry)?.isDrink, true)
    }

    func test_portion_twoBowls_areServings() {
        let portion = MealPortionEngine.portion(of: entry(food(grams: 700, servingGrams: 350, servingLabel: "1 skål")))
        XCTAssertEqual(portion?.count, 2)
        XCTAssertEqual(portion?.unit, .servings)
    }

    func test_portion_threeSlices_arePieces() {
        let portion = MealPortionEngine.portion(of: entry(food(grams: 90, servingGrams: 30, servingLabel: "1 slice")))
        XCTAssertEqual(portion?.count, 3)
        XCTAssertEqual(portion?.unit, .pieces)
    }

    func test_namesPieces_foodWordsYes_containersNo() {
        XCTAssertTrue(MealPortionEngine.namesPieces("3 korvar"))
        XCTAssertTrue(MealPortionEngine.namesPieces("1 st"))
        XCTAssertFalse(MealPortionEngine.namesPieces("1 bowl"))
        XCTAssertFalse(MealPortionEngine.namesPieces("1 burk (33 cl)"))
        XCTAssertFalse(MealPortionEngine.namesPieces("150 g"))
    }

    func test_piecesInServing_packageServingKeepsItsShareOfPieces() throws {
        let six = try XCTUnwrap(ScanPieces(count: 6, label: "1 cookie"))
        XCTAssertEqual(SmartFoodLogic.piecesInServing(six, serving: 60, of: 180)?.count, 2)
        XCTAssertNil(SmartFoodLogic.piecesInServing(six, serving: 30, of: 180), "one piece is no count")
        XCTAssertNil(SmartFoodLogic.piecesInServing(six, serving: 50, of: 180), "not a whole number of pieces")
    }

    func test_portion_oneServing_showsAmountOnly() {
        let entry = entry(food(grams: 150, servingGrams: 150, servingLabel: "1 portion (150 g)"))
        XCTAssertNil(MealPortionEngine.portion(of: entry)?.count)
        XCTAssertEqual(MealPortionEngine.portion(of: entry)?.grams, 150)
    }

    func test_portion_combinedMealOrLegacyEntry_isNil() {
        let combined = MealEntry(date: .now, category: .dinner, name: "Pasta", calories: 600, proteinG: 30,
                                 carbsG: 80, fatG: 15, source: .photo,
                                 components: [food(grams: 200, servingGrams: 200, servingLabel: nil),
                                              food(grams: 100, servingGrams: 100, servingLabel: nil)])
        XCTAssertNil(MealPortionEngine.portion(of: combined))
        let legacy = MealEntry(date: .now, category: .lunch, name: "Korv", calories: 400, proteinG: 20,
                               carbsG: 5, fatG: 30, source: .photo)
        XCTAssertNil(MealPortionEngine.portion(of: legacy))
    }

    func test_text_piecesAndGrams() {
        let grams = String(localized: "\(180) g")
        XCTAssertEqual(MealPortionEngine.text(for: .init(count: 3, grams: 180, isDrink: false)),
                       String(localized: "\("3") pcs · \(grams)"))
        XCTAssertEqual(MealPortionEngine.text(for: .init(count: nil, grams: 330, isDrink: true)),
                       String(localized: "\(330) mL"))
    }

    // MARK: - Scanner pieces

    func test_scanPieces_needsTwoOrMoreAndASinglePieceLabel() {
        XCTAssertNil(ScanPieces(count: 1, label: "1 korv"))
        XCTAssertNil(ScanPieces(count: nil, label: nil))
        XCTAssertEqual(ScanPieces(count: 3, label: " 1 korv ")?.label, "1 korv")
        XCTAssertNil(ScanPieces(count: 3, label: "3 korvar")?.label, "a label naming all pieces would count them twice")
    }

    func test_parseSmartScan_readsPieceCount() throws {
        let service = MealScannerService()
        let scan = try service.parseSmartScan(from: Data(Self.sausages.utf8))
        let item = try XCTUnwrap(scan.items.first)
        XCTAssertEqual(item.pieces?.count, 3)
        XCTAssertEqual(item.pieces?.label, "1 korv")
    }

    func test_scannedPieces_reviewStepsOnePiece_andDiaryShowsTheCount() throws {
        let service = MealScannerService()
        let scanned = try XCTUnwrap(service.parseSmartScan(from: Data(Self.sausages.utf8)).items.first)
        let item = EditableFoodItem(from: scanned)
        XCTAssertEqual(item.servings, 3, accuracy: 0.001)
        XCTAssertEqual(item.component.servingGrams ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(item.component.servingLabel, "1 korv")
        XCTAssertEqual(MealPortionEngine.portion(of: entry(item.component))?.count, 3)
    }

    func test_scannedWithoutPieces_keepsWholeAmountAsOneServing() {
        let item = EditableFoodItem(from: MealScannerService.ScannedFoodItem(
            name: "Soup", quantityLabel: "1 bowl", grams: 350,
            calories: 200, proteinG: 8, carbsG: 20, fatG: 9, confidence: 0.9
        ))
        XCTAssertEqual(item.servings, 1, accuracy: 0.001)
        XCTAssertEqual(item.component.servingLabel, "1 bowl")
    }

    // MARK: - Helpers

    private func food(grams: Double, servingGrams: Double?, servingLabel: String?, isDrink: Bool = false) -> MealFoodComponent {
        MealFoodComponent(id: UUID().uuidString, name: "Food", grams: grams, servingGrams: servingGrams,
                          servingLabel: servingLabel,
                          per100g: .init(calories: 240, proteinG: 11, carbsG: 4, fatG: 20, fiberG: nil, sugarsG: nil),
                          sourceID: nil, isDrink: isDrink ? true : nil)
    }

    private func entry(_ food: MealFoodComponent) -> MealEntry {
        MealEntry(date: .now, category: .lunch, name: food.name, calories: 432, proteinG: 20,
                  carbsG: 7, fatG: 36, source: .photo, components: [food])
    }

    private static let sausages = """
    {"model":"claude-opus-5-5","result":{
      "kind":"meal","title":"Kokt korv","summary":"Tre kokta korvar.","tips":[],
      "package":null,
      "items":[
        {"name":"Kokt korv","brand":null,"portion_label":"3 korvar","grams":180,"pieces":3,"piece_label":"1 korv",
         "portion_options":[],
         "per_100g":{"calories":240,"protein_g":11,"carbs_g":4,"fat_g":20,"fiber_g":0,"sugars_g":1},
         "confidence":0.9,"price":null}
      ],
      "questions":[]}}
    """
}
