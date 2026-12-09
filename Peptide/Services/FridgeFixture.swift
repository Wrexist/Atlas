#if DEBUG
import Foundation

/// Screenshot runs only: a lived-in fridge with a long past-use-by list,
/// an opened carton and a few of each place, so the fridge's rows, quick
/// actions and "Use some" sheet can be captured.
@MainActor
enum FridgeFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--fridge-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    private static var isSeeded = false

    static func seedIfRequested(locale: Locale) {
        guard isRequested, !isSeeded else { return }
        isSeeded = true
        let swedish = LibraryRecipe.isSwedish(locale)
        let calendar = Calendar.current
        let now = Date()
        var products: [FridgeProduct] = []
        var items: [FridgeItem] = []
        func put(
            _ sv: String, _ en: String, key: String? = nil, amount: String? = nil, brand: String? = nil,
            place: FridgePlace = .fridge, days: Int?, count: Int = 1, openLeft: Double? = nil, uses: [Double]? = nil
        ) {
            var product = FridgeProduct(name: swedish ? sv : en, brand: brand, pantryKey: key, amount: amount, place: place)
            product.recentUses = uses
            products.append(product)
            let expiresOn = days.flatMap { calendar.date(byAdding: .day, value: $0, to: now) }
                .map { FridgeEngine.storedDay($0, calendar: calendar) }
            items.append(FridgeItem(productID: product.id, count: count, openLeft: openLeft, place: place, expiresOn: expiresOn, addedAt: now))
        }
        put("Nötfärs", "Beef mince", key: "beef", amount: "500 g", days: -36)
        put("Körsbärstomater", "Cherry tomatoes", key: "tomato", amount: "250 g", days: -31)
        put("Fetaost", "Feta cheese", key: "feta", amount: "150 g", brand: "Arla", days: -8)
        put("Lök", "Onion", key: "onion", days: -8, count: 2)
        put("Oliver", "Olives", key: "olive", amount: "340 g", days: -8)
        put("Proteinpudding", "Protein pudding", amount: "200 g", days: -8)
        put("Mellanmjölk", "Semi-skimmed milk", key: "milk", amount: "1 l", days: 1, openLeft: 300, uses: [150, 200, 200])
        put("Kvarg", "Quark", key: "quark", amount: "500 g", days: 9, count: 2)
        put("Kycklingfilé", "Chicken breast", key: "chicken breast", amount: "1 kg", days: 3, openLeft: 600)
        put("Ägg", "Eggs", key: "egg", amount: "12 st", days: 14, openLeft: 7)
        put("Frysta hallon", "Frozen raspberries", key: "raspberry", amount: "500 g", place: .freezer, days: 80)
        put("Jasminris", "Jasmine rice", key: "rice", amount: "1 kg", place: .pantry, days: nil)
        FridgeStore.shared.restore(products: products, items: items)
    }
}
#endif
