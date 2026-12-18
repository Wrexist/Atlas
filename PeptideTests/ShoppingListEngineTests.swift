import XCTest
@testable import Peptide

final class ShoppingListEngineTests: XCTestCase {

    private typealias Engine = ShoppingListEngine

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let week = Date(timeIntervalSince1970: 1_799_900_000)

    private func entry(
        _ name: String,
        key: String? = nil,
        grams: Double = 0,
        millilitres: Double = 0,
        pieces: Double = 0,
        origin: ShoppingEntry.Origin = .manual,
        checkedAt: Date? = nil,
        buyAnyway: Bool = false
    ) -> ShoppingEntry {
        ShoppingEntry(
            name: name,
            pantryKey: key,
            quantity: ShoppingQuantity(grams: grams, millilitres: millilitres, pieces: pieces),
            origin: origin,
            addedAt: now,
            checkedAt: checkedAt,
            buyAnyway: buyAnyway
        )
    }

    private func prepItem(_ key: String, sv: String, grams: Double) -> WeeklyPrepEngine.ShoppingItem {
        WeeklyPrepEngine.ShoppingItem(pantryKey: key, name: key.capitalized, nameSV: sv, grams: grams)
    }

    // MARK: - Aisles

    func test_swedishAndEnglishNames_landInTheirAisles() {
        let expected: [String: Engine.Aisle] = [
            "Banan": .produce,
            "Cherry tomatoes": .produce,
            "Rödlök": .produce,
            "Sockerärtor": .produce,
            "Surdegsbröd": .bakery,
            "Knäckebröd": .bakery,
            "Kycklingfilé": .meat,
            "Fläskfilé": .meat,
            "Laxfilé": .fish,
            "Torskfilé": .fish,
            "Räkor": .fish,
            "Mellanmjölk 1,5%": .dairy,
            "Fetaost": .dairy,
            "Greek yogurt": .dairy,
            "Ägg": .dairy,
            "Hummus": .chilled,
            "Jasminris": .dryGoods,
            "Fullkornspasta": .dryGoods,
            "Krossade tomater": .cansAndSpices,
            "Kokosmjölk": .cansAndSpices,
            "Havregryn": .breakfastAndBaking,
            "Jordnötssmör": .breakfastAndBaking,
            "Cashewnötter": .snacks,
            "Kaffe": .drinks,
            "Proteinpulver": .health,
            "Fiskolja": .health,
            "Diskmedel": .household,
            "Gröna ärtor": .frozen,
            "Frysta blåbär": .frozen,
            "Fryst lax": .frozen,
            "Ice cream": .frozen,
            "Present": .other,
            "Chopped tomatoes": .cansAndSpices,
            "Tomatoes": .produce,
        ]
        for (name, aisle) in expected {
            XCTAssertEqual(Engine.aisle(for: name), aisle, name)
        }
    }

    func test_supplementWithAnUnknownName_isShelvedWithHealth() {
        let row = ShoppingListEngine.rows([entry("Ashwagandha", origin: .supplement(id: UUID()))], pantry: [])[0]
        XCTAssertEqual(row.aisle, .health)
        XCTAssertEqual(ShoppingListEngine.rows([entry("Ashwagandha")], pantry: [])[0].aisle, .other)
    }

    func test_nameThatSaysNothing_fallsBackToThePantryKey() {
        XCTAssertEqual(Engine.aisle(for: "Kalles favorit", pantryKey: "salmon"), .fish)
        XCTAssertEqual(Engine.aisle(for: "Kalles favorit"), .other)
    }

    func test_aisles_walkTheStoreFromProduceToFrozen() {
        XCTAssertEqual(Engine.Aisle.allCases.first, .produce)
        XCTAssertEqual(Engine.Aisle.allCases.dropLast().last, .frozen)
        XCTAssertLessThan(Engine.Aisle.meat.rawValue, Engine.Aisle.dairy.rawValue)
        XCTAssertLessThan(Engine.Aisle.dairy.rawValue, Engine.Aisle.dryGoods.rawValue)
    }

    // MARK: - Typed items

    func test_parseTyped_readsAmountBeforeOrAfterTheName() {
        let cream = Engine.parseTyped("2 dl grädde")
        XCTAssertEqual(cream?.name, "Grädde")
        XCTAssertEqual(cream?.quantity, ShoppingQuantity(millilitres: 200))

        let quark = Engine.parseTyped("kvarg 1 kg")
        XCTAssertEqual(quark?.name, "Kvarg")
        XCTAssertEqual(quark?.quantity, ShoppingQuantity(grams: 1000))

        XCTAssertEqual(Engine.parseTyped("3 st avokado")?.quantity, ShoppingQuantity(pieces: 3))
        XCTAssertEqual(Engine.parseTyped("2 avokado")?.name, "Avokado")
        XCTAssertEqual(Engine.parseTyped("500g lax")?.quantity, ShoppingQuantity(grams: 500))
    }

    func test_parseTyped_nameAloneHasNoQuantityAndBlankIsRejected() {
        XCTAssertEqual(Engine.parseTyped("  mjölk ")?.name, "Mjölk")
        XCTAssertEqual(Engine.parseTyped("mjölk")?.quantity.isEmpty, true)
        XCTAssertNil(Engine.parseTyped("   "))
        XCTAssertNil(Engine.parseTyped("2 dl"))
    }

    // MARK: - Quantities

    func test_quantityText_roundsUpToWhatYouCanBuy() {
        XCTAssertEqual(Engine.quantityText(ShoppingQuantity(grams: 42)), "50 g")
        XCTAssertEqual(Engine.quantityText(ShoppingQuantity(grams: 420)), "450 g")
        XCTAssertEqual(Engine.quantityText(ShoppingQuantity(grams: 1210)).hasSuffix("kg"), true)
        XCTAssertEqual(Engine.quantityText(ShoppingQuantity(millilitres: 240)).hasSuffix("dl"), true)
        XCTAssertTrue(Engine.quantityText(ShoppingQuantity(grams: 200, pieces: 1)).contains(" + "))
        XCTAssertEqual(Engine.quantityText(ShoppingQuantity()), "")
    }

    // MARK: - Rows

    func test_rows_mergeTheSameFoodFromEverySource() {
        let rows = Engine.rows([
            entry("Kycklingfilé", key: "chicken breast", grams: 600, origin: .weeklyPrep(weekStart: week)),
            entry("Chicken breast", key: "chicken breast", grams: 300, origin: .askAtlas),
            entry("mjölk", millilitres: 500),
            entry("Mjölk ", millilitres: 1000, origin: .mealPlan),
        ], pantry: [])

        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first?.name, "Kycklingfilé")
        XCTAssertEqual(rows.first?.quantity.grams, 900)
        XCTAssertEqual(rows.first?.origins.count, 2)
        XCTAssertEqual(rows.last?.quantity.millilitres, 1500)
    }

    func test_row_isInTheBasketOnlyWhenEveryEntryIs() {
        let half = Engine.rows([
            entry("Lax", key: "salmon", grams: 300, checkedAt: now),
            entry("Lax", key: "salmon", grams: 200, origin: .askAtlas),
        ], pantry: [])
        XCTAssertNil(half.first?.checkedAt)

        let all = Engine.rows([
            entry("Lax", key: "salmon", grams: 300, checkedAt: now),
            entry("Lax", key: "salmon", grams: 200, origin: .askAtlas, checkedAt: now.addingTimeInterval(60)),
        ], pantry: [])
        XCTAssertEqual(all.first?.checkedAt, now.addingTimeInterval(60))
    }

    func test_layout_aislesInStoreOrderBasketLatestFirstHomeApart() {
        let layout = Engine.layout(Engine.rows([
            entry("Glass", pieces: 1),
            entry("Lax", key: "salmon", grams: 300),
            entry("Äpple", pieces: 4),
            entry("Banan", pieces: 2),
            entry("Gurka", pieces: 1, checkedAt: now),
            entry("Mjölk", millilitres: 1000, checkedAt: now.addingTimeInterval(30)),
            entry("Rapsolja", key: "rapeseed oil", millilitres: 100),
        ], pantry: ["rapeseed oil"]))

        XCTAssertEqual(layout.toBuy.map(\.aisle), [.produce, .fish, .frozen])
        XCTAssertEqual(layout.toBuy.first?.rows.map(\.name), ["Äpple", "Banan"].sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        })
        XCTAssertEqual(layout.inBasket.map(\.name), ["Mjölk", "Gurka"])
        XCTAssertEqual(layout.atHome.map(\.name), ["Rapsolja"])
        XCTAssertEqual(layout.toBuyCount, 4)
        XCTAssertEqual(layout.progress, 2.0 / 6.0, accuracy: 0.0001)
    }

    func test_buyAnyway_bringsAnAtHomeRowBackOnTheList() {
        let layout = Engine.layout(Engine.rows([
            entry("Rapsolja", key: "rapeseed oil", millilitres: 100, buyAnyway: true),
        ], pantry: ["rapeseed oil"]))

        XCTAssertTrue(layout.atHome.isEmpty)
        XCTAssertEqual(layout.toBuyCount, 1)
    }

    func test_plainText_listsWhatIsLeftByAisle() {
        let text = Engine.plainText(Engine.layout(Engine.rows([
            entry("Banan", pieces: 2),
            entry("Lax", key: "salmon", grams: 300),
            entry("Gurka", pieces: 1, checkedAt: now),
        ], pantry: [])))

        XCTAssertTrue(text.contains("Banan"))
        XCTAssertTrue(text.contains(Engine.Aisle.fish.title))
        XCTAssertFalse(text.contains("Gurka"))
    }

    // MARK: - Adding

    func test_adding_sameFoodSameSourceSumsInsteadOfDuplicating() {
        let first = Engine.adding([entry("Grädde", millilitres: 200)], to: [])
        let second = Engine.adding([entry("grädde", millilitres: 200)], to: first)

        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(second.first?.quantity.millilitres, 400)
    }

    func test_adding_afterTheFirstIsInTheBasket_startsAFreshEntry() {
        let basket = [entry("Grädde", millilitres: 200, checkedAt: now)]
        let result = Engine.adding([entry("Grädde", millilitres: 200)], to: basket)

        XCTAssertEqual(result.count, 2)
        XCTAssertNil(Engine.rows(result, pantry: []).first?.checkedAt)
    }

    // MARK: - Weekly prep

    func test_syncingPrep_addsTheWeeksIngredientsOnce() {
        let items = [prepItem("chicken breast", sv: "Kycklingbröst", grams: 600), prepItem("rice", sv: "Ris", grams: 280)]
        let once = Engine.syncingPrep([], items: items, bought: [], weekStart: week, locale: Locale(identifier: "sv"), now: now)
        let twice = Engine.syncingPrep(once, items: items, bought: [], weekStart: week, locale: Locale(identifier: "sv"), now: now)

        XCTAssertEqual(once.map(\.name), ["Kycklingbröst", "Ris"])
        XCTAssertEqual(twice, once)
    }

    func test_syncingPrep_followsServingChangesAndDroppedDishes() {
        let start = Engine.syncingPrep(
            [], items: [prepItem("chicken breast", sv: "Kyckling", grams: 600), prepItem("rice", sv: "Ris", grams: 280)],
            bought: [], weekStart: week, locale: Locale(identifier: "sv"), now: now
        )
        let changed = Engine.syncingPrep(
            start, items: [prepItem("chicken breast", sv: "Kyckling", grams: 900)],
            bought: [], weekStart: week, locale: Locale(identifier: "sv"), now: now
        )

        XCTAssertEqual(changed.count, 1)
        XCTAssertEqual(changed.first?.quantity.grams, 900)
        XCTAssertEqual(changed.first?.id, start.first?.id)
    }

    func test_syncingPrep_keepsTheBasketAndSkipsWhatWasBought() {
        var start = Engine.syncingPrep(
            [], items: [prepItem("chicken breast", sv: "Kyckling", grams: 600), prepItem("rice", sv: "Ris", grams: 280)],
            bought: [], weekStart: week, locale: Locale(identifier: "sv"), now: now
        )
        start[0].checkedAt = now
        let items = [prepItem("chicken breast", sv: "Kyckling", grams: 600), prepItem("rice", sv: "Ris", grams: 280)]

        let synced = Engine.syncingPrep(start, items: items, bought: ["chicken breast"], weekStart: week, locale: .current, now: now)
        XCTAssertEqual(synced, start)

        let afterTrip = Engine.syncingPrep(
            synced.filter { !$0.isChecked }, items: items, bought: ["chicken breast"], weekStart: week, locale: .current, now: now
        )
        XCTAssertEqual(afterTrip.map(\.pantryKey), ["rice"])
    }

    func test_syncingPrep_newWeekDropsLastWeeksUntickedButNotOtherSources() {
        let lastWeek = [
            entry("Kyckling", key: "chicken breast", grams: 600, origin: .weeklyPrep(weekStart: week)),
            entry("Lax", key: "salmon", grams: 400, origin: .weeklyPrep(weekStart: week), checkedAt: now),
            entry("Mjölk", millilitres: 1000),
        ]
        let nextWeek = week.addingTimeInterval(7 * 86_400)

        let synced = Engine.syncingPrep(lastWeek, items: [], bought: [], weekStart: nextWeek, locale: .current, now: now)

        XCTAssertEqual(synced.map(\.name), ["Lax", "Mjölk"])
    }

    // MARK: - What is at home

    private let homeIngredients = [
        LibraryRecipe.Ingredient(name: "Chicken breast", nameSV: "Kycklingbröst", grams: 100, pantryKey: "chicken breast"),
        LibraryRecipe.Ingredient(name: "Milk", nameSV: "Mjölk", grams: 100, pantryKey: "milk"),
    ]

    func test_subtractingHeld_fridgeCoversAll_isNotAddedAgain() {
        let new = [entry("Kycklingbröst", key: "chicken breast", grams: 300, origin: .mealPlan)]

        let needed = Engine.subtractingHeld(new, held: ["chicken breast": ShoppingQuantity(grams: 500)], listed: [], ingredients: homeIngredients)

        XCTAssertTrue(needed.isEmpty)
    }

    func test_subtractingHeld_fridgeCoversPart_keepsTheRest() {
        let new = [entry("Mjölk", key: "milk", millilitres: 1500, origin: .mealPlan)]

        let needed = Engine.subtractingHeld(new, held: ["milk": ShoppingQuantity(millilitres: 1000)], listed: [], ingredients: homeIngredients)

        XCTAssertEqual(needed.map(\.quantity), [ShoppingQuantity(millilitres: 500)])
    }

    func test_subtractingHeld_fridgeAlreadyTakenByTheList_isNotCountedTwice() {
        var listed = entry("Kycklingbröst", key: "chicken breast", grams: 100, origin: .mealPlan)
        listed.coveredByHome = ShoppingQuantity(grams: 400)
        let new = [entry("Kycklingbröst", key: "chicken breast", grams: 300, origin: .mealPlan)]

        let needed = Engine.subtractingHeld(new, held: ["chicken breast": ShoppingQuantity(grams: 500)], listed: [listed], ingredients: homeIngredients)

        XCTAssertEqual(needed.map(\.quantity), [ShoppingQuantity(grams: 200)])
        XCTAssertEqual(needed.map(\.coveredByHome), [ShoppingQuantity(grams: 100)])
    }

    func test_subtractingHeld_listedWithoutLookingAtHome_claimsNoFridgeStock() {
        let listed = [entry("Chicken breast", key: "chicken breast", grams: 400, origin: .weeklyPrep(weekStart: week))]
        let new = [entry("Kycklingbröst", key: "chicken breast", grams: 300, origin: .mealPlan)]

        let needed = Engine.subtractingHeld(new, held: ["chicken breast": ShoppingQuantity(grams: 500)], listed: listed, ingredients: homeIngredients)

        XCTAssertTrue(needed.isEmpty)
    }

    func test_subtractingHeld_nearMatchOrOtherMeasure_isLeftAsAsked() {
        let fuzzy = entry("Kycklingfilé", key: "chicken breast", grams: 300, origin: .mealPlan)
        let portions = entry("Mjölk", key: "milk", pieces: 2, origin: .mealPlan)

        let needed = Engine.subtractingHeld(
            [fuzzy, portions],
            held: ["chicken breast": ShoppingQuantity(grams: 500), "milk": ShoppingQuantity(millilitres: 1000)],
            listed: [],
            ingredients: homeIngredients
        )

        XCTAssertEqual(needed, [fuzzy, portions])
    }
}

@MainActor
final class ShoppingListStoreTests: XCTestCase {

    private func makeStore() -> (ShoppingListStore, UserDefaults) {
        let suite = "ShoppingListStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (ShoppingListStore(defaults: defaults), defaults)
    }

    private let ingredients = [
        LibraryRecipe.Ingredient(name: "Chicken breast", nameSV: "Kycklingbröst", grams: 150, pantryKey: "chicken breast"),
    ]

    func test_add_resolvesTheRecipeIngredientSoSourcesMerge() {
        let (store, _) = makeStore()

        store.add([(name: "kycklingbröst", quantity: ShoppingQuantity(grams: 300))], origin: .askAtlas, ingredients: ingredients)
        store.add([(name: "Chicken breast", quantity: ShoppingQuantity(grams: 600))], origin: .mealPlan, ingredients: ingredients)

        XCTAssertEqual(store.entries.map(\.pantryKey), ["chicken breast", "chicken breast"])
        XCTAssertEqual(store.layout(pantry: []).toBuyCount, 1)
    }

    func test_add_planPartlyInTheFridge_addsOnlyTheRest() {
        let (store, _) = makeStore()
        let held = ["chicken breast": ShoppingQuantity(grams: 500)]

        store.add([(name: "Kycklingbröst", quantity: ShoppingQuantity(grams: 300))], origin: .mealPlan, held: held, ingredients: ingredients)
        XCTAssertTrue(store.entries.isEmpty)

        store.add([(name: "Kycklingbröst", quantity: ShoppingQuantity(grams: 900))], origin: .mealPlan, held: held, ingredients: ingredients)
        XCTAssertEqual(store.entries.map(\.quantity), [ShoppingQuantity(grams: 400)])
    }

    func test_add_samePlanTwice_buysTheSecondNeedInFull() {
        let (store, _) = makeStore()
        let held = ["chicken breast": ShoppingQuantity(grams: 500)]
        let plan = [(name: "Kycklingbröst", quantity: ShoppingQuantity(grams: 900))]

        store.add(plan, origin: .mealPlan, held: held, ingredients: ingredients)
        XCTAssertEqual(store.entries.map(\.quantity), [ShoppingQuantity(grams: 400)])

        store.add(plan, origin: .mealPlan, held: held, ingredients: ingredients)
        XCTAssertEqual(store.entries.map(\.quantity), [ShoppingQuantity(grams: 1300)])
        XCTAssertEqual(store.entries.map(\.coveredByHome), [ShoppingQuantity(grams: 500)])
    }

    func test_finishTrip_emptiesTheBasketAndPutBackUndoesIt() {
        let (store, _) = makeStore()
        store.add([(name: "Lax", quantity: ShoppingQuantity(grams: 400)), (name: "Ris", quantity: ShoppingQuantity())],
                  origin: .manual, ingredients: [])
        let lax = store.entries[0].id
        store.setChecked([lax], true)

        let bought = store.finishTrip()

        XCTAssertEqual(bought.map(\.id), [lax])
        XCTAssertEqual(store.entries.map(\.name), ["Ris"])
        store.putBack(bought)
        XCTAssertEqual(store.entries.count, 2)
    }

    func test_entries_persistAcrossInstances() {
        let (store, defaults) = makeStore()
        store.addTyped("2 dl grädde")
        store.setChecked(store.entries.map(\.id), true)

        let relaunched = ShoppingListStore(defaults: defaults)

        XCTAssertEqual(relaunched.entries, store.entries)
    }

    func test_listWithOneDamagedEntry_keepsTheRestAndSetsTheBlobAside() throws {
        let (store, defaults) = makeStore()
        store.addTyped("mjölk")
        store.addTyped("ägg")
        let saved = try XCTUnwrap(defaults.data(forKey: "shoppingList.entries.v1"))
        var entries = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [[String: Any]])
        entries[0]["id"] = "not-a-uuid"
        let damaged = try JSONSerialization.data(withJSONObject: entries)
        defaults.set(damaged, forKey: "shoppingList.entries.v1")

        let relaunched = ShoppingListStore(defaults: defaults)

        XCTAssertEqual(relaunched.entries, [store.entries[1]])
        XCTAssertEqual(defaults.data(forKey: ShoppingListStore.corruptKey), damaged)
    }

    func test_deleteAll_leavesNothingForTheNextLaunch() {
        let (store, defaults) = makeStore()
        store.addTyped("mjölk")
        defaults.set(["mjolk"], forKey: "com.peptidesai.app.grocery-list.checked.v1")

        store.deleteAll()

        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertTrue(ShoppingListStore(defaults: defaults).entries.isEmpty)
        XCTAssertNil(defaults.object(forKey: "com.peptidesai.app.grocery-list.checked.v1"))
    }
}

final class ShoppingListHomeTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }()

    private func row(_ name: String, key: String? = nil) -> ShoppingListEngine.Row {
        ShoppingListEngine.rows([ShoppingEntry(name: name, pantryKey: key, origin: .manual)], pantry: [])[0]
    }

    func test_homePlace_freshInFridgeFrozenInFreezerDryInCupboard() {
        XCTAssertEqual(ShoppingListEngine.homePlace(for: .fish), .fridge)
        XCTAssertEqual(ShoppingListEngine.homePlace(for: .frozen), .freezer)
        XCTAssertEqual(ShoppingListEngine.homePlace(for: .dryGoods), .pantry)
        XCTAssertNil(ShoppingListEngine.homePlace(for: .household))
    }

    func test_fridgeAmount_withPieces_isTheAmountPerPiece() {
        XCTAssertEqual(ShoppingListEngine.fridgeAmount(ShoppingQuantity(grams: 450, pieces: 3)), "150 g")
        XCTAssertEqual(ShoppingListEngine.fridgeAmount(ShoppingQuantity(grams: 400)), "400 g")
    }

    func test_fridgeAmount_withBothWeightAndVolumeOrNeither_isNil() {
        XCTAssertNil(ShoppingListEngine.fridgeAmount(ShoppingQuantity(grams: 500, millilitres: 200)))
        XCTAssertNil(ShoppingListEngine.fridgeAmount(ShoppingQuantity(pieces: 3)))
    }

    func test_useBy_prefersWhatTheSameProductKeptLastTime() {
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 18))!
        let salmon = row("Laxfilé", key: "salmon")
        var saved = FridgeProduct(name: "Laxfilé", pantryKey: "salmon", place: .fridge)
        saved.learnShelfLife(5, in: .fridge)

        let learned = ShoppingListEngine.useBy(salmon, place: .fridge, saved: saved, now: now, calendar: calendar)
        let fallback = ShoppingListEngine.useBy(salmon, place: .fridge, saved: nil, now: now, calendar: calendar)

        XCTAssertEqual(learned, calendar.date(from: DateComponents(year: 2026, month: 12, day: 13)))
        XCTAssertEqual(fallback, calendar.date(from: DateComponents(year: 2026, month: 12, day: 11)))
        XCTAssertNil(ShoppingListEngine.useBy(row("Ris"), place: .pantry, saved: nil, now: now, calendar: calendar))
    }
}
