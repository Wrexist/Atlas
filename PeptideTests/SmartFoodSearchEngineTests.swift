import XCTest
@testable import Peptide

final class SmartFoodSearchEngineTests: XCTestCase {

    private typealias Engine = SmartFoodSearchEngine

    /// 2026-03-10 12:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_773_144_000)

    private func product(_ name: String, barcode: String? = nil, brand: String? = nil, servingGrams: Double? = nil) -> ScannedProduct {
        ScannedProduct(
            barcode: barcode ?? name, name: name, brand: brand, imageURL: nil,
            servingSizeText: nil, servingGrams: servingGrams, packageGrams: nil,
            per100g: ScannedProduct.Nutriments(calories: 120, proteinG: 20, carbsG: 1, fatG: 4, fiberG: nil, sugarsG: nil),
            nutriScore: nil, novaGroup: nil, fetchedAt: now
        )
    }

    private func names(_ query: String, in candidates: [Engine.Candidate]) -> [String] {
        Engine.rank(candidates, query: Engine.parse(query), now: now).map(\.product.name)
    }

    // MARK: - Query

    func test_parse_gramsBeforeFood_splitsAmount() {
        XCTAssertEqual(Engine.parse("200 g kyckling"), Engine.Query(text: "kyckling", grams: 200, pieces: nil))
    }

    func test_parse_gramsAfterFoodWithoutSpace_splitsAmount() {
        XCTAssertEqual(Engine.parse("kyckling 150g"), Engine.Query(text: "kyckling", grams: 150, pieces: nil))
    }

    func test_parse_decilitresWithComma_convertsToMillilitres() {
        XCTAssertEqual(Engine.parse("1,5 dl mjölk"), Engine.Query(text: "mjölk", grams: 150, pieces: nil))
    }

    func test_parse_bareCount_readsAsPieces() {
        XCTAssertEqual(Engine.parse("2 ägg"), Engine.Query(text: "ägg", grams: nil, pieces: 2))
        XCTAssertEqual(Engine.parse("3 st korv"), Engine.Query(text: "korv", grams: nil, pieces: 3))
    }

    func test_parse_brandStartingWithDigit_staysText() {
        XCTAssertEqual(Engine.parse("7up"), Engine.Query(text: "7up", grams: nil, pieces: nil))
        XCTAssertEqual(Engine.parse("5gum"), Engine.Query(text: "5gum", grams: nil, pieces: nil))
    }

    func test_parse_gluedPieceUnit_readsAsPieces() {
        XCTAssertEqual(Engine.parse("2st korv"), Engine.Query(text: "korv", grams: nil, pieces: 2))
        XCTAssertEqual(Engine.parse("200gram ris"), Engine.Query(text: "ris", grams: 200, pieces: nil))
    }

    func test_parse_onlyNumber_searchesForIt() {
        XCTAssertEqual(Engine.parse("200").text, "200")
    }

    func test_portion_piecesNeedAServing() {
        let query = Engine.parse("2 ägg")
        XCTAssertEqual(Engine.portion(for: query, product: product("Ägg", servingGrams: 60)), .servings(2))
        XCTAssertNil(Engine.portion(for: query, product: product("Ägg")))
    }

    // MARK: - Matching

    func test_textScore_missingDiacritics_stillMatches() {
        XCTAssertGreaterThan(Engine.textScore(query: "kottbullar", name: "Köttbullar", brand: nil), 0)
    }

    func test_textScore_compoundStart_matches() {
        XCTAssertGreaterThan(Engine.textScore(query: "kyckling", name: "Kycklingfilé", brand: nil), 0)
    }

    func test_textScore_englishForSwedishFood_matches() {
        XCTAssertGreaterThan(Engine.textScore(query: "chicken", name: "Kycklingfilé", brand: nil), 0)
        XCTAssertGreaterThan(Engine.textScore(query: "milk", name: "Mellanmjölk", brand: nil), 0)
    }

    func test_textScore_oneTypo_matches() {
        XCTAssertGreaterThan(Engine.textScore(query: "kyckilng", name: "Kycklingfilé", brand: nil), 0)
        XCTAssertGreaterThan(Engine.textScore(query: "banan", name: "Bananer", brand: nil), 0)
    }

    func test_textScore_unrelatedFood_doesNotMatch() {
        XCTAssertEqual(Engine.textScore(query: "lax", name: "Kycklingfilé", brand: nil), 0)
        XCTAssertEqual(Engine.textScore(query: "kyckling ris", name: "Kycklingfilé", brand: nil), 0)
    }

    func test_editDistance_countsEdits() {
        XCTAssertEqual(Engine.editDistance("kyckilng", "kyckling", limit: 2), 2)
        XCTAssertEqual(Engine.editDistance("banan", "banan", limit: 1), 0)
        XCTAssertEqual(Engine.editDistance("a", "abcd", limit: 1), 2)
    }

    // MARK: - Ranking

    func test_rank_yourUsualFoodOutranksDatabaseMatch() {
        var usual = Engine.Candidate(product: product("Kycklingfilé", barcode: "custom:1"), origin: .mine)
        usual.timesLogged = 12
        usual.lastLogged = now.addingTimeInterval(-86_400)
        let database = Engine.Candidate(product: product("Kyckling", barcode: "7310"), origin: .database)
        XCTAssertEqual(names("kyckling", in: [database, usual]).first, "Kycklingfilé")
    }

    func test_rank_exactNameBeatsLongerName_whenUsageEqual() {
        let candidates = [
            Engine.Candidate(product: product("Äggnudlar"), origin: .database),
            Engine.Candidate(product: product("Ägg"), origin: .database),
        ]
        XCTAssertEqual(names("ägg", in: candidates), ["Ägg", "Äggnudlar"])
    }

    func test_rank_sameNameTwice_showsOnce() {
        let candidates = [
            Engine.Candidate(product: product("Kvarg", barcode: "1"), origin: .database),
            Engine.Candidate(product: product("Kvarg", barcode: "2"), origin: .database),
        ]
        XCTAssertEqual(names("kvarg", in: candidates).count, 1)
    }

    // MARK: - Candidates

    func test_candidates_photoMealFoods_becomeLoggableAndCounted() throws {
        let steak = MealFoodComponent(
            id: "a", name: "Stekt nötkött (biff)", grams: 180, servingGrams: nil, servingLabel: nil,
            per100g: ScannedProduct.Nutriments(calories: 190, proteinG: 26, carbsG: 0, fatG: 9.5, fiberG: nil, sugarsG: nil),
            sourceID: nil
        )
        let meals = (0..<3).map { day in
            MealEntry(date: now.addingTimeInterval(Double(-day) * 86_400), category: .dinner, name: "Biff",
                      calories: 342, proteinG: 47, carbsG: 0, fatG: 17, source: .photo, components: [steak])
        }
        let candidates = Engine.candidates(customFoods: [], history: meals, cachedProducts: [])
        let eaten = try XCTUnwrap(candidates.first)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(eaten.origin, .eaten)
        XCTAssertEqual(eaten.timesLogged, 3)
        XCTAssertTrue(eaten.product.barcode.hasPrefix(Engine.eatenPrefix))
        XCTAssertEqual(names("biff", in: candidates), ["Stekt nötkött (biff)"])
        XCTAssertEqual(Engine.logSource(for: eaten.product.barcode).source, .manual)
        XCTAssertNil(Engine.logSource(for: eaten.product.barcode).sourceID)
        XCTAssertFalse(Engine.isDatabaseProduct(eaten.product.barcode))
    }

    func test_candidates_repeatedMealFood_usesLatestSnapshot() throws {
        func steak(kcal: Double) -> MealFoodComponent {
            MealFoodComponent(
                id: UUID().uuidString, name: "Biff", grams: 180, servingGrams: nil, servingLabel: nil,
                per100g: ScannedProduct.Nutriments(calories: kcal, proteinG: 26, carbsG: 0, fatG: 9, fiberG: nil, sugarsG: nil),
                sourceID: nil
            )
        }
        let newer = MealEntry(date: now, category: .dinner, name: "Biff", calories: 380, proteinG: 47, carbsG: 0, fatG: 16,
                              source: .photo, components: [steak(kcal: 210)])
        let older = MealEntry(date: now.addingTimeInterval(-86_400), category: .dinner, name: "Biff", calories: 300,
                              proteinG: 47, carbsG: 0, fatG: 16, source: .photo, components: [steak(kcal: 170)])
        let candidates = Engine.candidates(customFoods: [], history: [newer, older], cachedProducts: [])
        XCTAssertEqual(try XCTUnwrap(candidates.first).product.per100g.calories, 210)
    }
}
