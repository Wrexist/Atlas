import XCTest
@testable import Peptide

final class FridgeDeductEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
    }

    private func product(_ key: String?, amount: String?, barcode: String? = nil) -> FridgeProduct {
        FridgeProduct(name: key ?? "Thing", barcode: barcode, pantryKey: key, amount: amount)
    }

    private func item(
        _ product: FridgeProduct,
        count: Int = 1,
        openLeft: Double? = nil,
        place: FridgePlace = .fridge,
        expiresDay: Int? = nil
    ) -> FridgeItem {
        FridgeItem(
            productID: product.id, count: count, openLeft: openLeft, place: place,
            expiresOn: expiresDay.map { date(day: $0) }, addedAt: date(day: 1)
        )
    }

    private func changes(
        _ needs: [FridgeDeductEngine.Need],
        _ items: [FridgeItem],
        _ products: [FridgeProduct]
    ) -> [FridgeDeductEngine.Change] {
        FridgeDeductEngine.changes(
            for: needs, items: items, products: Dictionary(uniqueKeysWithValues: products.map { ($0.id, $0) }),
            now: date(day: 8), calendar: calendar
        )
    }

    func test_recipeIngredient_takesItsGramsFromTheMatchingPackage() {
        let chicken = product("chicken", amount: "500 g")
        let row = item(chicken)
        let result = changes([.init(match: .pantryKey("chicken"), grams: 150)], [row], [chicken])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.before, row)
        XCTAssertEqual(result.first?.after?.openLeft ?? 0, 350, accuracy: 0.01)
    }

    func test_moreThanOneRowHolds_usesTheSoonestUseByFirstAndSpillsOver() {
        let milk = product("milk", amount: "1 l")
        let late = item(milk, expiresDay: 20)
        let early = item(milk, openLeft: 100, expiresDay: 9)
        let result = changes([.init(match: .pantryKey("milk"), grams: 300)], [late, early], [milk])
        XCTAssertEqual(result.map(\.before.id), [early.id, late.id])
        XCTAssertNil(result[0].after, "the opened carton is finished")
        XCTAssertEqual(result[1].after?.openLeft ?? 0, 800, accuracy: 0.01)
    }

    func test_piecesUnknownAmountsAndTheFreezer_areLeftAlone() {
        let eggs = product("egg", amount: "6 st")
        let garlic = product("garlic", amount: nil)
        let mince = product("beef", amount: "500 g")
        let result = changes(
            [
                .init(match: .pantryKey("egg"), grams: 100),
                .init(match: .pantryKey("garlic"), grams: 5),
                .init(match: .pantryKey("beef"), grams: 125),
            ],
            [item(eggs), item(garlic), item(mince, place: .freezer)],
            [eggs, garlic, mince]
        )
        XCTAssertEqual(result, [])
    }

    func test_somethingPastItsDate_isNotEaten() {
        let cream = product("cream", amount: "200 ml")
        let old = item(cream, expiresDay: 6)
        let fresh = item(cream, expiresDay: 12)
        let result = changes([.init(match: .pantryKey("cream"), grams: 100)], [old, fresh], [cream])
        XCTAssertEqual(result.map(\.before.id), [fresh.id])
    }

    func test_twoNeedsFromOneRow_areListedOnceWithBothTaken() {
        let oil = product("olive-oil", amount: "500 ml")
        let row = item(oil)
        let result = changes(
            [.init(match: .pantryKey("olive-oil"), grams: 10), .init(match: .pantryKey("olive-oil"), grams: 15)],
            [row], [oil]
        )
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.after?.openLeft ?? 0, 475, accuracy: 0.01)
    }

    func test_barcode_matchesOnlyThatProductAndNeverAnEmptyCode() {
        let yoghurt = product(nil, amount: "1000 g", barcode: "7310865004703")
        let other = product(nil, amount: "1000 g", barcode: "")
        let result = changes(
            [.init(match: .barcode("7310865004703"), grams: 200), .init(match: .barcode(""), grams: 200)],
            [item(yoghurt), item(other)], [yoghurt, other]
        )
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.after?.openLeft ?? 0, 800, accuracy: 0.01)
    }

    func test_takingMoreThanIsHome_usesItUpWithoutGoingBelowZero() {
        let rice = product("rice", amount: "1 kg")
        let result = changes([.init(match: .pantryKey("rice"), grams: 5000)], [item(rice, count: 2)], [rice])
        XCTAssertEqual(result.count, 1)
        XCTAssertNil(result.first?.after)
    }
}
