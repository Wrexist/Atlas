import XCTest
@testable import Peptide

final class FridgeEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(day: Int = 29, month: Int = 10, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func ingredient(_ key: String, name: String? = nil, nameSV: String? = nil) -> LibraryRecipe.Ingredient {
        LibraryRecipe.Ingredient(name: name ?? key.capitalized, nameSV: nameSV ?? key, grams: 100, pantryKey: key)
    }

    private func recipe(_ id: String, keys: [String]) -> LibraryRecipe {
        LibraryRecipe(
            id: id, name: id.capitalized, nameSV: id, category: .dinner, mealPrep: true, minutes: 30, servings: 4,
            fridgeDays: 4, tags: [], ingredients: keys.map { ingredient($0) }, steps: [], stepsSV: [],
            calories: 500, proteinG: 40, carbsG: 50, fatG: 10, fiberG: 6,
            micros: LibraryRecipe.Micros(sodiumMg: 0, potassiumMg: 0, ironMg: 0, calciumMg: 0, vitaminDUg: 0, vitaminB12Ug: 0),
            image: "recipe-\(id)"
        )
    }

    private func item(_ product: FridgeProduct, expiresOn: Date?) -> FridgeItem {
        FridgeItem(productID: product.id, place: .fridge, expiresOn: expiresOn, addedAt: date())
    }

    // MARK: - Freshness

    func test_freshness_countsWholeDaysFromToday() {
        let now = date(hour: 22)
        XCTAssertEqual(FridgeEngine.freshness(date(day: 27, hour: 0), now: now, calendar: calendar), .expired(daysAgo: 2))
        XCTAssertEqual(FridgeEngine.freshness(date(day: 29, hour: 0), now: now, calendar: calendar), .today)
        XCTAssertEqual(FridgeEngine.freshness(date(day: 30, hour: 0), now: now, calendar: calendar), .soon(daysLeft: 1))
        XCTAssertEqual(FridgeEngine.freshness(date(day: 31, hour: 0), now: now, calendar: calendar), .soon(daysLeft: 2))
        XCTAssertEqual(FridgeEngine.freshness(date(day: 1, month: 11, hour: 0), now: now, calendar: calendar), .fresh(daysLeft: 3))
        XCTAssertEqual(FridgeEngine.freshness(nil, now: now, calendar: calendar), .unknown)
    }

    func test_needsUse_coversExpiredTodayAndSoonOnly() {
        XCTAssertTrue(FridgeEngine.Freshness.expired(daysAgo: 1).needsUse)
        XCTAssertTrue(FridgeEngine.Freshness.today.needsUse)
        XCTAssertTrue(FridgeEngine.Freshness.soon(daysLeft: 2).needsUse)
        XCTAssertFalse(FridgeEngine.Freshness.fresh(daysLeft: 5).needsUse)
        XCTAssertFalse(FridgeEngine.Freshness.unknown.needsUse)
    }

    func test_useFirstName_picksTheSoonestNotPastItsDateNorFrozen() {
        let milk = FridgeProduct(name: "Mjölk", pantryKey: "milk")
        let chicken = FridgeProduct(name: "Kyckling", pantryKey: "chicken")
        let old = FridgeProduct(name: "Gräddfil")
        let peas = FridgeProduct(name: "Ärtor")
        var frozen = item(peas, expiresOn: date(day: 29, hour: 0))
        frozen.place = .freezer
        let items = [
            item(milk, expiresOn: date(day: 31, hour: 0)),
            item(chicken, expiresOn: date(day: 30, hour: 0)),
            item(old, expiresOn: date(day: 27, hour: 0)),
            frozen,
        ]
        let products = Dictionary(uniqueKeysWithValues: [milk, chicken, old, peas].map { ($0.id, $0) })
        XCTAssertEqual(FridgeEngine.useFirstName(items: items, products: products, now: date(), calendar: calendar), "Kyckling")
        XCTAssertNil(FridgeEngine.useFirstName(items: [items[2], frozen], products: products, now: date(), calendar: calendar))
    }

    func test_pantryKeys_leaveOutTheLastBitOfAPackage() {
        let milk = FridgeProduct(name: "Mjölk", pantryKey: "milk", amount: "1 l")
        let rice = FridgeProduct(name: "Ris", pantryKey: "rice", amount: "1 kg")
        var lastDrop = item(milk, expiresOn: date(day: 31, hour: 0))
        lastDrop.openLeft = 100
        var half = item(rice, expiresOn: nil)
        half.openLeft = 500
        let products = Dictionary(uniqueKeysWithValues: [milk, rice].map { ($0.id, $0) })
        XCTAssertEqual(FridgeEngine.pantryKeys(items: [lastDrop, half], products: products, now: date(), calendar: calendar), ["rice"])
    }

    func test_heldAmounts_sumWhatIsLeftByKey_skippingExpiredAndPieces() {
        let milk = FridgeProduct(name: "Mjölk", pantryKey: "milk", amount: "1 l")
        let chicken = FridgeProduct(name: "Kycklingbröst", pantryKey: "chicken breast", amount: "500 g")
        let eggs = FridgeProduct(name: "Ägg", pantryKey: "egg", amount: "12 st")
        var opened = item(milk, expiresOn: date(day: 31, hour: 0))
        opened.count = 2
        opened.openLeft = 400
        let old = item(chicken, expiresOn: date(day: 27, hour: 0))
        let fresh = item(chicken, expiresOn: date(day: 31, hour: 0))
        let products = Dictionary(uniqueKeysWithValues: [milk, chicken, eggs].map { ($0.id, $0) })

        let held = FridgeEngine.heldAmounts(
            items: [opened, old, fresh, item(eggs, expiresOn: nil)], products: products, now: date(), calendar: calendar
        )

        XCTAssertEqual(held, ["milk": ShoppingQuantity(millilitres: 1400), "chicken breast": ShoppingQuantity(grams: 500)])
    }

    func test_defaultShelfDays_longKeepersGetWeeksNotTheProduceGuess() {
        XCTAssertEqual(FridgeEngine.defaultShelfDays(place: .fridge, pantryKey: "onion"), 30)
        XCTAssertEqual(FridgeEngine.defaultShelfDays(place: .fridge, pantryKey: "garlic"), 30)
        XCTAssertEqual(FridgeEngine.defaultShelfDays(place: .fridge, pantryKey: "olive"), 21)
        XCTAssertEqual(FridgeEngine.defaultShelfDays(place: .fridge, pantryKey: "spinach"), 6)
        XCTAssertNil(FridgeEngine.defaultShelfDays(place: .pantry, pantryKey: "onion"))
    }

    func test_defaultShelfDays_isCautiousAndNeverInventsCupboardDates() {
        XCTAssertEqual(FridgeEngine.defaultShelfDays(place: .fridge, pantryKey: "chicken breast"), 3)
        XCTAssertEqual(FridgeEngine.defaultShelfDays(place: .fridge, pantryKey: "milk"), 10)
        XCTAssertEqual(FridgeEngine.defaultShelfDays(place: .freezer, pantryKey: "chicken breast"), 90)
        XCTAssertNil(FridgeEngine.defaultShelfDays(place: .pantry, pantryKey: "pasta"))
        XCTAssertNil(FridgeEngine.defaultShelfDays(place: .fridge, pantryKey: nil))
    }

    // MARK: - Recipe keys

    func test_pantryKey_matchesSwedishCompoundsByTheirHead() {
        let ingredients = [
            ingredient("milk", nameSV: "Mellanmjölk"),
            ingredient("garlic", nameSV: "Vitlök"),
            ingredient("onion", nameSV: "Lök"),
            ingredient("cream", nameSV: "Vispgrädde 40 %"),
        ]
        XCTAssertEqual(FridgeEngine.pantryKey(for: "Mjölk", ingredients: ingredients), "milk")
        XCTAssertEqual(FridgeEngine.pantryKey(for: "Vitlök", ingredients: ingredients), "garlic")
        XCTAssertEqual(FridgeEngine.pantryKey(for: "Rödlök", ingredients: ingredients), "onion")
        XCTAssertEqual(FridgeEngine.pantryKey(for: "Garlic", ingredients: ingredients), "garlic")
        XCTAssertNil(FridgeEngine.pantryKey(for: "Diskmedel", ingredients: ingredients))
    }

    func test_pantryKey_everydaySwedishMeatBuys_matchTheirRecipeKey() {
        let ingredients = [
            ingredient("chicken stock", nameSV: "Kycklingbuljong"),
            ingredient("lamb mince", nameSV: "Lammfärs"),
            ingredient("minced beef", nameSV: "Nötfärs"),
            ingredient("chicken thigh", nameSV: "Kycklinglårfilé"),
            ingredient("chicken breast", nameSV: "Kycklingbröstfilé"),
        ]
        XCTAssertEqual(FridgeEngine.pantryKey(for: "Köttfärs", ingredients: ingredients), "minced beef")
        XCTAssertEqual(FridgeEngine.pantryKey(for: "Blandfärs 500 g", ingredients: ingredients), "minced beef")
        XCTAssertEqual(FridgeEngine.pantryKey(for: "Kycklingfilé", ingredients: ingredients), "chicken breast")
    }

    func test_pantryKeys_leaveOutExpiredItems() {
        let milk = FridgeProduct(name: "Mjölk", pantryKey: "milk")
        let cream = FridgeProduct(name: "Grädde", pantryKey: "cream")
        let products = [milk.id: milk, cream.id: cream]
        let items = [item(milk, expiresOn: date(day: 31)), item(cream, expiresOn: date(day: 27))]

        let keys = FridgeEngine.pantryKeys(items: items, products: products, now: date(), calendar: calendar)

        XCTAssertEqual(keys, ["milk"])
    }

    // MARK: - Cooking from the fridge

    func test_suggestions_putRecipesSavingExpiringFoodFirst() {
        let recipes = [
            recipe("pasta", keys: ["pasta", "cream", "salmon"]),
            recipe("curry", keys: ["chicken breast", "rice", "coconut milk"]),
        ]
        let suggestions = FridgeEngine.suggestions(
            recipes: recipes,
            have: ["pasta", "cream", "salmon", "chicken breast", "rice"],
            fridgeKeys: ["cream", "salmon", "chicken breast"],
            expiringKeys: ["chicken breast"]
        )

        XCTAssertEqual(suggestions.map(\.recipe.id), ["curry", "pasta"])
        XCTAssertEqual(suggestions.first?.missing.map(\.pantryKey), ["coconut milk"])
        XCTAssertEqual(suggestions.last?.missing, [])
    }

    func test_reminderRecipe_usesWhatIsDueNotJustWhatIsHome() {
        let salmon = FridgeProduct(name: "Lax", pantryKey: "salmon")
        let chicken = FridgeProduct(name: "Kyckling", pantryKey: "chicken breast")
        let items = [item(salmon, expiresOn: date(day: 30, hour: 0)), item(chicken, expiresOn: date(day: 5, month: 11, hour: 0))]
        let products = Dictionary(uniqueKeysWithValues: [salmon, chicken].map { ($0.id, $0) })
        let recipes = [recipe("curry", keys: ["chicken breast", "rice"]), recipe("poke", keys: ["salmon", "rice"])]
        let reminder = FridgeEngine.Reminder(fireDate: date(hour: 18), useBy: date(day: 30, hour: 0), itemIDs: [items[0].id])

        let picked = FridgeEngine.reminderRecipe(
            for: reminder, items: items, products: products, recipes: recipes, now: date(), calendar: calendar
        )

        XCTAssertEqual(picked?.id, "poke")
    }

    func test_suggestions_needTheFridgeToContribute() {
        let recipes = [recipe("toast", keys: ["whole grain bread", "butter"])]
        let suggestions = FridgeEngine.suggestions(
            recipes: recipes, have: ["whole grain bread", "butter"], fridgeKeys: ["milk"], expiringKeys: []
        )
        XCTAssertTrue(suggestions.isEmpty)
    }

    func test_suggestions_skipMostlyMissingRecipesUnlessTheySaveSomething() {
        let recipes = [recipe("stew", keys: ["beef", "potato", "carrot", "onion"])]
        let notSaving = FridgeEngine.suggestions(recipes: recipes, have: ["beef"], fridgeKeys: ["beef"], expiringKeys: [])
        let saving = FridgeEngine.suggestions(recipes: recipes, have: ["beef"], fridgeKeys: ["beef"], expiringKeys: ["beef"])

        XCTAssertTrue(notSaving.isEmpty)
        XCTAssertEqual(saving.first?.missing.count, 3)
    }

    // MARK: - Listing

    func test_sorted_putsSoonestFirstAndUndatedLast() {
        let a = FridgeProduct(name: "Ägg")
        let b = FridgeProduct(name: "Banan")
        let c = FridgeProduct(name: "Citron")
        let products = [a.id: a, b.id: b, c.id: c]
        let items = [item(c, expiresOn: nil), item(b, expiresOn: date(day: 31)), item(a, expiresOn: date(day: 30))]

        let sorted = FridgeEngine.sorted(items, products: products)

        XCTAssertEqual(sorted.map(\.productID), [a.id, b.id, c.id])
    }

    func test_search_matchesEveryWordAndListsRecentFirst() {
        var old = FridgeProduct(name: "Mellanmjölk", brand: "Arla")
        old.lastAddedAt = date(day: 1)
        var recent = FridgeProduct(name: "Mjölk laktosfri", brand: "Arla")
        recent.lastAddedAt = date(day: 20)
        let other = FridgeProduct(name: "Smör", brand: "Bregott")

        XCTAssertEqual(FridgeEngine.search([old, recent, other], query: "arla mjölk").map(\.id), [recent.id, old.id])
        XCTAssertEqual(FridgeEngine.search([old, recent, other], query: "").count, 3)
    }

    // MARK: - Reminders

    func test_nextReminder_firesTheEveningBeforeAndGroupsTheDay() {
        let milk = FridgeProduct(name: "Mjölk")
        let cream = FridgeProduct(name: "Grädde")
        let late = FridgeProduct(name: "Ost")
        let items = [item(milk, expiresOn: date(day: 31, hour: 0)), item(cream, expiresOn: date(day: 31, hour: 0)),
                     item(late, expiresOn: date(day: 5, month: 11, hour: 0))]

        let reminder = FridgeEngine.nextReminder(for: items, now: date(), calendar: calendar)

        XCTAssertEqual(reminder?.fireDate, date(day: 30, hour: FridgeEngine.eveningHour))
        XCTAssertEqual(reminder?.itemIDs.count, 2)
    }

    func test_nextReminder_fallsBackToThatMorningWhenTheEveningHasPassed() {
        let milk = FridgeProduct(name: "Mjölk")
        let items = [item(milk, expiresOn: date(day: 30, hour: 0))]

        let reminder = FridgeEngine.nextReminder(for: items, now: date(day: 29, hour: 20), calendar: calendar)

        XCTAssertEqual(reminder?.fireDate, date(day: 30, hour: FridgeEngine.morningHour))
        XCTAssertEqual(reminder?.useBy, date(day: 30, hour: 0))
    }

    func test_nextReminder_leavesTheFreezerOut() {
        let peas = FridgeProduct(name: "Ärtor")
        let milk = FridgeProduct(name: "Mjölk")
        let frozen = FridgeItem(productID: peas.id, place: .freezer, expiresOn: date(day: 31, hour: 0), addedAt: date())
        let fresh = item(milk, expiresOn: date(day: 5, month: 11, hour: 0))

        let reminder = FridgeEngine.nextReminder(for: [frozen, fresh], now: date(), calendar: calendar)

        XCTAssertEqual(reminder?.itemIDs, [fresh.id])
        XCTAssertNil(FridgeEngine.nextReminder(for: [frozen], now: date(), calendar: calendar))
    }

    func test_nextReminder_skipsDaysAlreadyGone() {
        let milk = FridgeProduct(name: "Mjölk")
        let items = [item(milk, expiresOn: date(day: 28, hour: 0))]
        XCTAssertNil(FridgeEngine.nextReminder(for: items, now: date(), calendar: calendar))
    }

    func test_storedDay_survivesATimeZoneChangeOfElevenHours() {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let useBy = stockholm.date(from: DateComponents(year: 2026, month: 11, day: 5))!

        let stored = FridgeEngine.storedDay(useBy, calendar: stockholm)

        XCTAssertEqual(newYork.component(.day, from: stored), 5)
        XCTAssertEqual(stockholm.component(.day, from: stored), 5)
    }

    func test_migratedDay_midnightSavedEastAndReadWest_keepsItsDay() {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        var london = Calendar(identifier: .gregorian)
        london.timeZone = TimeZone(identifier: "Europe/London")!
        let savedMidnight = stockholm.date(from: DateComponents(year: 2026, month: 11, day: 5))!

        let migrated = FridgeEngine.migratedDay(savedMidnight, calendar: london)

        XCTAssertEqual(london.component(.day, from: migrated), 5)
        XCTAssertEqual(london.component(.hour, from: migrated), 12)
    }

    func test_search_ignoresAccents() {
        let milk = FridgeProduct(name: "Mjölk")
        let creme = FridgeProduct(name: "Crème fraîche")

        XCTAssertEqual(FridgeEngine.search([milk, creme], query: "mjolk").map(\.id), [milk.id])
        XCTAssertEqual(FridgeEngine.search([milk, creme], query: "CREME").map(\.id), [creme.id])
    }

    func test_freezerExpiry_usesTheFreezerShelfLifeItKeptLastTime() {
        var chicken = FridgeProduct(name: "Kyckling")
        chicken.learnShelfLife(60, in: .freezer)

        let frozen = FridgeEngine.freezerExpiry(from: date(day: 31, hour: 12), product: chicken, now: date(), calendar: calendar)

        XCTAssertEqual(frozen, calendar.date(byAdding: .day, value: 60, to: date(hour: 0)))
    }

    func test_freezerExpiry_withoutAShelfLife_givesTheFreezerDefault() {
        let frozen = FridgeEngine.freezerExpiry(from: nil, product: nil, now: date(), calendar: calendar)

        XCTAssertEqual(frozen, calendar.date(byAdding: .day, value: 90, to: date(hour: 0)))
    }

    func test_freezerExpiry_pastItsUseBy_keepsTheExpiredDate() {
        let expired = date(day: 27, hour: 12)

        let frozen = FridgeEngine.freezerExpiry(from: expired, product: nil, now: date(), calendar: calendar)

        XCTAssertEqual(frozen, expired)
    }

    func test_movedExpiry_freezerToFridge_getsAFreshFridgeDate() {
        let chicken = FridgeProduct(name: "Kyckling")
        let frozen = FridgeItem(productID: chicken.id, place: .freezer, expiresOn: date(day: 28, month: 1), addedAt: date())

        let thawed = FridgeEngine.movedExpiry(
            of: frozen, to: .fridge, product: chicken, pantryKey: "chicken breast", now: date(), calendar: calendar
        )

        XCTAssertEqual(thawed, calendar.date(byAdding: .day, value: 3, to: date(hour: 0)))
    }

    func test_movedExpiry_fridgeToFreezerAndBack_restoresItsOwnDate() {
        let milk = FridgeProduct(name: "Mjölk")
        let useBy = date(day: 31)
        let row = FridgeItem(productID: milk.id, place: .fridge, expiresOn: useBy, addedAt: date())

        let frozen = FridgeEngine.movedExpiry(of: row, to: .freezer, product: milk, pantryKey: "milk", now: date(), calendar: calendar)
        let back = FridgeEngine.movedExpiry(of: row, to: .fridge, product: milk, pantryKey: "milk", now: date(), calendar: calendar)

        XCTAssertEqual(frozen, calendar.date(byAdding: .day, value: 90, to: date(hour: 0)))
        XCTAssertEqual(back, useBy)
    }

    // MARK: - Delivered reminder

    func test_deliveredReminderStale_useByDayPassed_isStale() {
        XCTAssertTrue(FridgeEngine.isDeliveredReminderStale(
            useBy: date(day: 29, hour: 0), itemIDs: nil, deliveredAt: date(day: 28, hour: 18),
            items: [], now: date(day: 30, hour: 12), calendar: calendar
        ))
    }

    func test_deliveredReminderStale_onUseByDayWithItemKept_staysDelivered() {
        let kept = FridgeItem(productID: UUID(), place: .fridge, expiresOn: date(day: 29, hour: 0), addedAt: date())
        XCTAssertFalse(FridgeEngine.isDeliveredReminderStale(
            useBy: date(day: 29, hour: 0), itemIDs: [kept.id.uuidString], deliveredAt: date(day: 28, hour: 18),
            items: [kept], now: date(day: 29, hour: 12), calendar: calendar
        ))
    }

    func test_deliveredReminderStale_everyNamedItemUsedUp_isStale() {
        XCTAssertTrue(FridgeEngine.isDeliveredReminderStale(
            useBy: date(day: 29, hour: 0), itemIDs: [UUID().uuidString], deliveredAt: date(day: 28, hour: 18),
            items: [], now: date(day: 29, hour: 12), calendar: calendar
        ))
    }
}
