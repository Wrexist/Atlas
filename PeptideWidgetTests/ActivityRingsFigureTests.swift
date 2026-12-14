import XCTest

/// Pins how the Activity rings widget shortens a long figure.
final class ActivityRingsFigureTests: XCTestCase {
    private let swedish = Locale(identifier: "sv_SE")

    func test_compactFigure_swedishKilocalories_usesKSuffix() {
        XCTAssertEqual(compactFigure(1_420, from: 1_000, locale: swedish), "1,4k")
    }

    func test_compactFigure_overTenThousand_dropsTheDecimal() {
        XCTAssertEqual(compactFigure(12_400, from: 1_000, locale: Locale(identifier: "en_US")), "12k")
    }

    func test_compactFigure_belowThreshold_staysGrouped() {
        XCTAssertEqual(compactFigure(1_385, from: 10_000, locale: Locale(identifier: "en_US")), "1,385")
    }
}
