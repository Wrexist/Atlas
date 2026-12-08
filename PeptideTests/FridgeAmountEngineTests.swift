import XCTest
@testable import Peptide

final class FridgeAmountEngineTests: XCTestCase {

    private func item(count: Int = 1, openLeft: Double? = nil) -> FridgeItem {
        FridgeItem(productID: UUID(), count: count, openLeft: openLeft, place: .fridge, expiresOn: nil, addedAt: .distantPast)
    }

    private let grams500 = FridgeAmountEngine.Package(size: 500, unit: .gram)

    // MARK: - Reading the amount

    func test_package_readsMassVolumeAndPiecesInBaseUnits() {
        XCTAssertEqual(FridgeAmountEngine.package("500 g"), .init(size: 500, unit: .gram))
        XCTAssertEqual(FridgeAmountEngine.package("1,5 kg"), .init(size: 1500, unit: .gram))
        XCTAssertEqual(FridgeAmountEngine.package("1 l"), .init(size: 1000, unit: .millilitre))
        XCTAssertEqual(FridgeAmountEngine.package("2 dl"), .init(size: 200, unit: .millilitre))
        XCTAssertEqual(FridgeAmountEngine.package("33cl"), .init(size: 330, unit: .millilitre))
        XCTAssertEqual(FridgeAmountEngine.package("6 st"), .init(size: 6, unit: .piece))
    }

    func test_package_withoutAUnitOrSize_isNil() {
        XCTAssertNil(FridgeAmountEngine.package(nil))
        XCTAssertNil(FridgeAmountEngine.package("en burk"))
        XCTAssertNil(FridgeAmountEngine.package("500"))
        XCTAssertNil(FridgeAmountEngine.package("0 g"))
    }

    func test_package_ofAMultipack_isTheWholePack() {
        XCTAssertEqual(FridgeAmountEngine.package("4 x 125 g"), .init(size: 500, unit: .gram))
        XCTAssertEqual(FridgeAmountEngine.package("6×33 cl"), .init(size: 1980, unit: .millilitre))
    }

    // MARK: - Using some

    func test_left_countsWholePackagesAndTheOpenedOne() {
        XCTAssertEqual(FridgeAmountEngine.left(item(count: 2), package: grams500), 1000)
        XCTAssertEqual(FridgeAmountEngine.left(item(count: 2, openLeft: 150), package: grams500), 650)
    }

    func test_usingPartOfAPackage_opensItAndKeepsTheRest() {
        let rest = FridgeAmountEngine.using(150, of: item(), package: grams500)
        XCTAssertEqual(rest?.count, 1)
        XCTAssertEqual(rest?.openLeft, 350)
    }

    func test_usingMoreThanTheOpenedPackageHolds_opensTheNextOne() {
        let rest = FridgeAmountEngine.using(200, of: item(count: 2, openLeft: 100), package: grams500)
        XCTAssertEqual(rest?.count, 1)
        XCTAssertEqual(rest?.openLeft, 400)
    }

    func test_usingExactlyTheOpenedPackage_leavesWholeOnes() {
        let rest = FridgeAmountEngine.using(100, of: item(count: 3, openLeft: 100), package: grams500)
        XCTAssertEqual(rest?.count, 2)
        XCTAssertNil(rest?.openLeft)
    }

    func test_usingAllOrMore_isNil() {
        XCTAssertNil(FridgeAmountEngine.using(500, of: item(), package: grams500))
        XCTAssertNil(FridgeAmountEngine.using(900, of: item(count: 1, openLeft: 300), package: grams500))
    }

    // MARK: - Suggestions

    func test_quickAmounts_suitThePackageAndStayUnderWhatIsLeft() {
        XCTAssertEqual(FridgeAmountEngine.quickAmounts(left: 500, package: grams500), [50, 100, 250])
        XCTAssertEqual(FridgeAmountEngine.quickAmounts(left: 80, package: grams500), [50])
        XCTAssertEqual(FridgeAmountEngine.quickAmounts(left: 1000, package: .init(size: 1000, unit: .millilitre)), [100, 250, 500])
    }

    func test_quickAmounts_forPieces_areWholeOnes() {
        XCTAssertEqual(FridgeAmountEngine.quickAmounts(left: 6, package: .init(size: 6, unit: .piece)), [1, 2, 3])
        XCTAssertEqual(FridgeAmountEngine.quickAmounts(left: 1, package: .init(size: 6, unit: .piece)), [])
    }

    // MARK: - Learning

    func test_usual_needsTwoUsesThenIsTheRoundedMedian() {
        XCTAssertNil(FridgeAmountEngine.usual(nil, unit: .gram))
        XCTAssertNil(FridgeAmountEngine.usual([150], unit: .gram))
        XCTAssertEqual(FridgeAmountEngine.usual([140, 160], unit: .gram), 150)
        XCTAssertEqual(FridgeAmountEngine.usual([120, 152, 400], unit: .gram), 150, "one big use doesn't move it")
        XCTAssertEqual(FridgeAmountEngine.usual([1, 2, 2], unit: .piece), 2)
    }

    func test_remembering_keepsOnlyTheNewestUses() {
        let uses = (1...FridgeAmountEngine.usesKept).map(Double.init)
        let next = FridgeAmountEngine.remembering(99, in: uses)
        XCTAssertEqual(next.count, FridgeAmountEngine.usesKept)
        XCTAssertEqual(next.last, 99)
        XCTAssertEqual(next.first, 2)
    }

    func test_nearlyEmpty_isTheLastPackageUnderAFifth() {
        XCTAssertTrue(FridgeAmountEngine.isNearlyEmpty(item(openLeft: 100), package: grams500))
        XCTAssertFalse(FridgeAmountEngine.isNearlyEmpty(item(openLeft: 150), package: grams500))
        XCTAssertFalse(FridgeAmountEngine.isNearlyEmpty(item(count: 2, openLeft: 50), package: grams500), "a whole one is still home")
        XCTAssertFalse(FridgeAmountEngine.isNearlyEmpty(item(), package: grams500))
    }

    // MARK: - Showing amounts

    func test_quantity_switchesToKiloAndLitreFromAThousand() {
        XCTAssertEqual(FridgeAmountText.quantity(999.4, unit: .gram), "999 g")
        XCTAssertTrue(FridgeAmountText.quantity(999.6, unit: .gram).hasSuffix(" kg"))
        XCTAssertTrue(FridgeAmountText.quantity(1500, unit: .millilitre).hasSuffix(" l"))
    }
}
