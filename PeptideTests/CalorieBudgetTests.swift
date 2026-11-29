import XCTest
@testable import Peptide

/// Today, Meals, the log panel and the widget all read this, so one day
/// can't be "on target" on one screen and "+80 over" on another.
final class CalorieBudgetTests: XCTestCase {
    func test_withinFivePercentOver_isReached() {
        XCTAssertEqual(CalorieBudget.of(total: 2080, target: 2000), .reached)
        XCTAssertEqual(CalorieBudget.of(total: 2100, target: 2000), .reached)
    }

    func test_pastTheBand_isOverByTheWholeOvershoot() {
        XCTAssertEqual(CalorieBudget.of(total: 2101, target: 2000), .over(101))
    }

    func test_withinFivePercentUnder_isReached() {
        XCTAssertEqual(CalorieBudget.of(total: 1900, target: 2000), .reached)
    }

    func test_furtherUnder_isLeft() {
        XCTAssertEqual(CalorieBudget.of(total: 1899, target: 2000), .left(101))
    }

    func test_noTarget_isNil() {
        XCTAssertNil(CalorieBudget.of(total: 1500, target: 0))
    }

    /// Today's hero bar flips to over at the same point.
    func test_todayHeroOverPoint_matches() {
        let hero = TodayHeroCard.Part.calories(amount: 2101, goal: 2000)
        XCTAssertTrue(hero.isOverTarget)
        XCTAssertFalse(TodayHeroCard.Part.calories(amount: 2100, goal: 2000).isOverTarget)
    }
}
