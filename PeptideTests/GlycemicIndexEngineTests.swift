import XCTest
@testable import Peptide

final class GlycemicIndexEngineTests: XCTestCase {

    func test_speed_readsCommonFoods() {
        XCTAssertEqual(GlycemicIndexEngine.speed(of: "Jasminris"), .fast)
        XCTAssertEqual(GlycemicIndexEngine.speed(of: "Kokt potatis"), .fast)
        XCTAssertEqual(GlycemicIndexEngine.speed(of: "Pasta bolognese"), .slow)
        XCTAssertEqual(GlycemicIndexEngine.speed(of: "Basmatiris"), .medium)
        XCTAssertEqual(GlycemicIndexEngine.speed(of: "Apelsinjuice"), .slow)
        XCTAssertEqual(GlycemicIndexEngine.speed(of: "Vattenmelon"), .fast)
        XCTAssertEqual(GlycemicIndexEngine.speed(of: "Havregrynsgröt"), .medium)
        XCTAssertEqual(GlycemicIndexEngine.speed(of: "Grekisk yoghurt"), .slow)
        XCTAssertEqual(GlycemicIndexEngine.speed(of: "Red lentils"), .slow)
    }

    func test_speed_longestNameWins() {
        XCTAssertEqual(GlycemicIndexEngine.speed(of: "Brown rice"), .medium)
        XCTAssertEqual(GlycemicIndexEngine.speed(of: "Corn flakes"), .fast)
    }

    func test_speed_matchesWholeWordsOnly() {
        XCTAssertNil(GlycemicIndexEngine.speed(of: "Grisfilé"))
        XCTAssertNil(GlycemicIndexEngine.speed(of: "Kycklingbröst"))
    }

    func test_fastCarbs_followsEachPart() throws {
        let fast = try XCTUnwrap(GlycemicIndexEngine.fastCarbs(parts: [("Jasminris", 60), ("Kyckling", 0)], defaultShare: 0.6))
        let slow = try XCTUnwrap(GlycemicIndexEngine.fastCarbs(parts: [("Linser", 60), ("Kyckling", 0)], defaultShare: 0.6))
        XCTAssertEqual(fast, 48, accuracy: 0.01)
        XCTAssertEqual(slow, 21, accuracy: 0.01)
    }

    func test_fastCarbs_unknownMeal_leavesTheDefault() {
        XCTAssertNil(GlycemicIndexEngine.fastCarbs(parts: [("Mormors gryta", 40)], defaultShare: 0.6))
    }

    func test_fastCarbs_unknownPart_countsAtTheDefault() throws {
        let mixed = try XCTUnwrap(GlycemicIndexEngine.fastCarbs(parts: [("Ris", 50), ("Sås", 10)], defaultShare: 0.6))
        XCTAssertEqual(mixed, 50 * 0.8 + 10 * 0.6, accuracy: 0.01)
    }
}
