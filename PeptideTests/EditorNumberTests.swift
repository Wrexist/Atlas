import XCTest
@testable import Peptide

/// The minus/plus stepper on every edit sheet writes back text the sheet
/// parses itself, so stepping must land on clean multiples, stay in range
/// and keep the locale's decimal separator.
final class EditorNumberTests: XCTestCase {
    private let swedish = Locale(identifier: "sv_SE")
    private let english = Locale(identifier: "en_US")

    func test_parse_readsLocaleDecimalAndPlainDot() {
        XCTAssertEqual(EditorNumber.parse("2,5", locale: swedish), 2.5)
        XCTAssertEqual(EditorNumber.parse("2.5", locale: swedish), 2.5)
        XCTAssertEqual(EditorNumber.parse(" 12 ", locale: english), 12)
    }

    func test_parse_blankOrText_isNil() {
        XCTAssertNil(EditorNumber.parse("", locale: english))
        XCTAssertNil(EditorNumber.parse("abc", locale: english))
    }

    func test_stepped_betweenSteps_landsOnNearestStepInDirection() {
        XCTAssertEqual(EditorNumber.stepped(47, up: true, step: 5, in: 0...100), 50)
        XCTAssertEqual(EditorNumber.stepped(47, up: false, step: 5, in: 0...100), 45)
    }

    func test_stepped_onAStep_movesOneWholeStep() {
        XCTAssertEqual(EditorNumber.stepped(50, up: true, step: 5, in: 0...100), 55)
        XCTAssertEqual(EditorNumber.stepped(50, up: false, step: 5, in: 0...100), 45)
        XCTAssertEqual(EditorNumber.stepped(0.3, up: true, step: 0.1, in: 0...10), 0.4, accuracy: 1e-9)
    }

    func test_stepped_staysInsideRange() {
        XCTAssertEqual(EditorNumber.stepped(99, up: true, step: 5, in: 0...100), 100)
        XCTAssertEqual(EditorNumber.stepped(2, up: false, step: 5, in: 0...100), 0)
        XCTAssertEqual(EditorNumber.stepped(7, up: false, step: 5, in: 5...2000), 5)
    }

    func test_stepped_blankField_startsFromBottomOfRange() {
        XCTAssertEqual(EditorNumber.stepped(nil, up: true, step: 10, in: 0...900), 10)
        XCTAssertEqual(EditorNumber.stepped(nil, up: false, step: 10, in: 0...900), 0)
    }

    func test_format_usesLocaleSeparatorWithoutGrouping() {
        XCTAssertEqual(EditorNumber.format(2.5, fractionDigits: 1, locale: swedish), "2,5")
        XCTAssertEqual(EditorNumber.format(1500, fractionDigits: 0, locale: english), "1500")
        XCTAssertEqual(EditorNumber.format(20, fractionDigits: 2, locale: english), "20")
    }
}
