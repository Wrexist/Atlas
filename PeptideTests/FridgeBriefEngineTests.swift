import XCTest
@testable import Peptide

final class FridgeBriefEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
    }

    private func pair(
        _ name: String,
        amount: String? = nil,
        place: FridgePlace = .fridge,
        count: Int = 1,
        openLeft: Double? = nil,
        expiresDay: Int? = nil
    ) -> (FridgeItem, FridgeProduct) {
        let product = FridgeProduct(name: name, amount: amount, place: place)
        let item = FridgeItem(
            productID: product.id, count: count, openLeft: openLeft, place: place,
            expiresOn: expiresDay.map { date(day: $0) }, addedAt: date(day: 1)
        )
        return (item, product)
    }

    private func lines(_ pairs: [(FridgeItem, FridgeProduct)], now: Int = 8) -> [String] {
        FridgeBriefEngine.lines(
            items: pairs.map(\.0),
            products: Dictionary(uniqueKeysWithValues: pairs.map { ($0.1.id, $0.1) }),
            now: date(day: now),
            calendar: calendar
        )
    }

    func test_emptyFridge_addsNothing() {
        XCTAssertEqual(lines([]), [])
    }

    func test_itemsNearUseBy_comeFirstAndPastOnesOnlyToCheck() {
        let result = lines([
            pair("Chicken", amount: "500 g", expiresDay: 9),
            pair("Milk", amount: "1 l", openLeft: 400, expiresDay: 7),
            pair("Rice", amount: "1 kg", place: .pantry),
        ])
        XCTAssertEqual(result, [
            "Use first: Chicken, 500 g (use by tomorrow).",
            "Past use-by, the user should check before eating: Milk, 400 ml left.",
            "In the cupboard: Rice, 1 kg.",
        ])
    }

    func test_itemsAreGroupedByPlace() {
        let result = lines([
            pair("Peas", place: .freezer, expiresDay: 30),
            pair("Eggs", amount: "6 st", count: 2, expiresDay: 20),
        ])
        XCTAssertEqual(result, [
            "In the fridge: Eggs, 2 × 6 pcs.",
            "In the freezer: Peas.",
        ])
    }

    func test_longPlaceList_isCutWithACount() {
        let many = (0..<(FridgeBriefEngine.maxItems + 3)).map { pair("Item \($0)", place: .pantry) }
        let line = lines(many).first ?? ""
        XCTAssertTrue(line.hasSuffix(" and 3 more."), line)
    }

    func test_described_readsKilosAndLitresOverAThousand() {
        let (item, product) = pair("Oats", amount: "1.5 kg", openLeft: 1200)
        XCTAssertEqual(FridgeBriefEngine.described(item, product), "Oats, 1.2 kg left")
    }
}
