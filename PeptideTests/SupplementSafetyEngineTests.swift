import XCTest
@testable import Peptide

final class SupplementSafetyEngineTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_796_000_000)

    private func entry(_ id: String) throws -> SupplementCatalogEntry {
        try XCTUnwrap(SupplementCatalog.entry(id: id))
    }

    private func facts(
        diet: HealthFacts.Diet? = nil,
        pregnancy: HealthFacts.Pregnancy? = nil,
        flags: Set<HealthFacts.Flag> = []
    ) -> HealthFacts {
        HealthFacts(diet: diet, pregnancy: pregnancy, flags: flags, updatedAt: now)
    }

    // MARK: - Warnings

    func test_noFacts_noWarnings() throws {
        XCTAssertTrue(SupplementSafetyEngine.warnings(for: try entry("ashwagandha"), facts: nil).isEmpty)
    }

    func test_thyroidMedicine_advisesAgainstAshwagandhaAndIodine() throws {
        let thyroid = facts(flags: [.thyroidMedicine])
        XCTAssertTrue(SupplementSafetyEngine.isAdvisedAgainst(try entry("ashwagandha"), facts: thyroid))
        XCTAssertTrue(SupplementSafetyEngine.isAdvisedAgainst(try entry("iodine"), facts: thyroid))
        XCTAssertFalse(SupplementSafetyEngine.isAdvisedAgainst(try entry("creatine"), facts: thyroid))
    }

    func test_pregnant_flagsAshwagandha_planningDoesNot() throws {
        XCTAssertTrue(SupplementSafetyEngine.isAdvisedAgainst(try entry("ashwagandha"), facts: facts(pregnancy: .pregnant)))
        XCTAssertTrue(SupplementSafetyEngine.isAdvisedAgainst(try entry("ashwagandha"), facts: facts(pregnancy: .breastfeeding)))
        XCTAssertTrue(SupplementSafetyEngine.warnings(for: try entry("ashwagandha"), facts: facts(pregnancy: .planning)).isEmpty)
    }

    func test_bloodThinner_asksAboutOmega3_avoidsVitaminK2() throws {
        let thinner = facts(flags: [.bloodThinner])
        XCTAssertEqual(SupplementSafetyEngine.warnings(for: try entry("omega3"), facts: thinner).map(\.level), [.ask])
        XCTAssertEqual(SupplementSafetyEngine.warnings(for: try entry("vitaminK2"), facts: thinner).map(\.level), [.avoid])
    }

    func test_warnings_listAvoidBeforeAsk() throws {
        let both = facts(flags: [.thyroidMedicine, .bloodPressureMedicine])
        let levels = SupplementSafetyEngine.warnings(for: try entry("ashwagandha"), facts: both).map(\.level)
        XCTAssertEqual(levels, [.avoid, .ask])
    }

    func test_everyFlagIsUsedByAtLeastOneRule() {
        let used = Set(SupplementCatalog.all.flatMap(\.rules).map(\.flag))
        XCTAssertEqual(used, Set(HealthFacts.Flag.allCases))
    }

    // MARK: - Facts

    func test_unknownFlagFromNewerBuild_isDroppedNotFatal() throws {
        let json = #"{"diet":"vegan","flags":["thyroidMedicine","somethingNew"],"updatedAt":0}"#
        let decoded = try JSONDecoder().decode(HealthFacts.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.diet, .vegan)
        XCTAssertEqual(decoded.flags, [.thyroidMedicine])
    }

    func test_newerHealthFacts_wins() {
        let older = HealthFacts(diet: .vegan, updatedAt: now)
        let newer = HealthFacts(diet: .omnivore, updatedAt: now.addingTimeInterval(60))
        XCTAssertEqual(ProfileMergeEngine.newerHealthFacts(older, newer), newer)
        XCTAssertEqual(ProfileMergeEngine.newerHealthFacts(newer, older), newer)
        XCTAssertEqual(ProfileMergeEngine.newerHealthFacts(nil, older), older)
    }
}
