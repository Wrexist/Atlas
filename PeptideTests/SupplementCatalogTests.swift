import XCTest
@testable import Peptide

final class SupplementCatalogTests: XCTestCase {

    private let swedish = Locale(identifier: "sv_SE")
    private let english = Locale(identifier: "en_US")

    // MARK: - Bundled data

    func test_bundledCatalog_decodesEveryEntry() {
        XCTAssertGreaterThanOrEqual(SupplementCatalog.all.count, 30)
    }

    func test_bundledCatalog_idsAreUnique() {
        let ids = SupplementCatalog.all.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count)
    }

    func test_bundledCatalog_everyPairingAndSeparationPointsAtAnEntry() {
        for entry in SupplementCatalog.all {
            for id in entry.pairsWith.map(\.id) + entry.separateFrom.map(\.id) {
                XCTAssertNotNil(SupplementCatalog.entry(id: id), "\(entry.id) points at unknown \(id)")
            }
        }
    }

    func test_bundledCatalog_separationsGoBothWays() {
        for entry in SupplementCatalog.all {
            for separation in entry.separateFrom {
                let other = SupplementCatalog.entry(id: separation.id)
                XCTAssertTrue(
                    other?.separateFrom.contains { $0.id == entry.id } ?? false,
                    "\(separation.id) should also keep apart from \(entry.id)"
                )
            }
        }
    }

    func test_bundledCatalog_everyTextHasBothLanguages() {
        for entry in SupplementCatalog.all {
            let texts = [entry.name, entry.dose, entry.benefit, entry.timingNote] + entry.cautions
                + entry.pairsWith.map(\.why) + entry.separateFrom.map(\.why)
            for text in texts {
                XCTAssertFalse(text.en.isEmpty, entry.id)
                XCTAssertFalse(text.sv.isEmpty, entry.id)
            }
        }
    }

    func test_popularIDs_allExist() {
        XCTAssertEqual(SupplementCatalog.popular.count, SupplementCatalog.popularIDs.count)
    }

    func test_ashwagandha_warnsAboutPregnancyAndThyroid() {
        let cautions = SupplementCatalog.entry(id: "ashwagandha")?.cautions.map(\.en).joined(separator: " ") ?? ""
        XCTAssertTrue(cautions.contains("pregnant"))
        XCTAssertTrue(cautions.contains("thyroid"))
    }

    // MARK: - Matching

    func test_entryNamed_matchesSwedishNameIgnoringCase() {
        XCTAssertEqual(SupplementCatalog.entry(named: "  järn ")?.id, "iron")
    }

    func test_entryNamed_matchesAlias() {
        XCTAssertEqual(SupplementCatalog.entry(named: "Fiskolja")?.id, "omega3")
    }

    func test_entryFor_legacySupplementWithoutCatalogID_matchesByName() {
        XCTAssertEqual(SupplementCatalog.entry(for: Supplement(name: "Creatine"))?.id, "creatine")
    }

    func test_entryFor_storedCatalogID_winsOverName() {
        let renamed = Supplement(name: "Morning pill", catalogID: "vitaminD")
        XCTAssertEqual(SupplementCatalog.entry(for: renamed)?.id, "vitaminD")
    }

    func test_entryFor_unknownName_isNil() {
        XCTAssertNil(SupplementCatalog.entry(for: Supplement(name: "Grandma's tonic")))
    }

    // MARK: - Search

    func test_search_goal_keepsOnlyEntriesWithThatGoal() {
        let results = SupplementCatalog.search("", goal: .sleep, locale: english)
        XCTAssertFalse(results.isEmpty)
        XCTAssertTrue(results.allSatisfy { $0.goals.contains(.sleep) })
    }

    func test_search_strongEvidenceComesFirst() {
        let ranks = SupplementCatalog.search("", goal: nil, locale: english).map {
            SupplementCatalog.evidenceRank($0.evidence)
        }
        XCTAssertEqual(ranks, ranks.sorted())
    }

    func test_search_swedishQueryFindsEntry() {
        let results = SupplementCatalog.search("rosenrot", goal: nil, locale: swedish)
        XCTAssertEqual(results.map(\.id), ["rhodiola"])
    }

    // MARK: - Adding

    func test_makeSupplement_usesLocaleNameAmountAndCatalogID() {
        let entry = SupplementCatalog.entry(id: "vitaminD")
        let supplement = entry?.makeSupplement(locale: swedish)
        XCTAssertEqual(supplement?.name, "D-vitamin")
        XCTAssertEqual(supplement?.dose, "25 µg (1 000 IE)")
        XCTAssertEqual(supplement?.catalogID, "vitaminD")
    }

    func test_supplement_decodedWithoutCatalogID_staysNil() throws {
        let json = """
        {"id":"6F1B1C1E-3C7A-4A52-9D10-0B6E2E2B4E11","name":"Zinc","dose":"","symbol":"pills.fill",
         "reminderEnabled":false,"takenDays":[],"createdAt":0}
        """
        let supplement = try JSONDecoder().decode(Supplement.self, from: Data(json.utf8))
        XCTAssertNil(supplement.catalogID)
    }
}
