import XCTest
@testable import Peptide

final class PortionWheelEngineTests: XCTestCase {

    func test_countValues_areQuartersFromAQuarterToTwenty() {
        let values = PortionWheelEngine.countValues(including: 1)
        XCTAssertEqual(values.first, 0.25)
        XCTAssertEqual(values.last, 20)
        XCTAssertEqual(values.count, 80)
        XCTAssertTrue(values.contains(1.75))
    }

    func test_countValues_keepAnOffGridCurrentAmount() {
        let values = PortionWheelEngine.countValues(including: 0.1)
        XCTAssertEqual(Array(values.prefix(2)), [0.1, 0.25])
    }

    func test_gramValues_keepAnExactlyTypedAmount_inOrder() {
        let values = PortionWheelEngine.gramValues(including: 123)
        XCTAssertEqual(Array(values[23...25]), [120, 123, 125])
    }

    func test_gramValues_onGrid_addNothing() {
        XCTAssertEqual(PortionWheelEngine.gramValues(including: 120).count, 400)
    }

    func test_nudged_landsOnTheHalfGrid() {
        XCTAssertEqual(PortionWheelEngine.nudged(0.75, up: true), 1)
        XCTAssertEqual(PortionWheelEngine.nudged(0.75, up: false), 0.5)
        XCTAssertEqual(PortionWheelEngine.nudged(1, up: true), 1.5)
        XCTAssertEqual(PortionWheelEngine.nudged(1, up: false), 0.5)
    }

    func test_nudged_staysInRange() {
        XCTAssertEqual(PortionWheelEngine.nudged(0.5, up: false), 0.25)
        XCTAssertEqual(PortionWheelEngine.nudged(0.25, up: false), 0.25)
        XCTAssertEqual(PortionWheelEngine.nudged(15, up: true), 15.5)
        XCTAssertEqual(PortionWheelEngine.nudged(20, up: true), 20)
    }
}
