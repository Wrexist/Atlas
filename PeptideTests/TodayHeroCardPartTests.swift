import XCTest
@testable import Peptide

/// The calorie bar on Today's hero peaks at the target, so eating well
/// past it can't read as a met goal.
final class TodayHeroCardPartTests: XCTestCase {

    func test_calories_underTarget_fillsByShare() {
        let part = TodayHeroCard.Part.calories(amount: 1200, goal: 2400)
        XCTAssertEqual(part.fraction, 0.5, accuracy: 0.0001)
        XCTAssertFalse(part.isOverTarget)
    }

    func test_calories_withinTolerance_isFullAndNotOver() {
        let part = TodayHeroCard.Part.calories(amount: 2500, goal: 2400)
        XCTAssertEqual(part.fraction, 1, accuracy: 0.0001)
        XCTAssertFalse(part.isOverTarget)
    }

    func test_calories_wellOverTarget_drainsAndFlagsOver() {
        let part = TodayHeroCard.Part.calories(amount: 3000, goal: 2000)
        XCTAssertTrue(part.isOverTarget)
        XCTAssertEqual(part.fraction, 0.55, accuracy: 0.0001)
    }

    func test_calories_doubleTheTarget_contributesAlmostNothing() {
        let part = TodayHeroCard.Part.calories(amount: 4200, goal: 2000)
        XCTAssertEqual(part.fraction, 0, accuracy: 0.0001)
    }
}
