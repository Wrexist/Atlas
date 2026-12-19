import XCTest
@testable import Peptide

final class WeeklyPrepEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2026-10-28 is a Wednesday in ISO week 44.
    private func date(day: Int = 28, month: Int = 10, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func ingredient(_ key: String, grams: Double = 100) -> LibraryRecipe.Ingredient {
        LibraryRecipe.Ingredient(name: key.capitalized, nameSV: "\(key) sv", grams: grams, pantryKey: key)
    }

    private func recipe(
        _ id: String,
        ingredients: [LibraryRecipe.Ingredient],
        protein: Double = 40,
        category: MealCategory = .lunch,
        mealPrep: Bool = true,
        minutes: Int = 30,
        servings: Int = 4,
        fridgeDays: Int? = 4,
        steps: [String] = ["Chop.", "Fry.", "Divide into boxes."]
    ) -> LibraryRecipe {
        LibraryRecipe(
            id: id,
            name: id.capitalized,
            nameSV: "\(id) sv",
            category: category,
            mealPrep: mealPrep,
            minutes: minutes,
            servings: servings,
            fridgeDays: fridgeDays,
            tags: ["meal-prep"],
            ingredients: ingredients,
            steps: steps,
            stepsSV: steps,
            calories: 500,
            proteinG: protein,
            carbsG: 50,
            fatG: 10,
            fiberG: 6,
            micros: LibraryRecipe.Micros(sodiumMg: 0, potassiumMg: 0, ironMg: 0, calciumMg: 0, vitaminDUg: 0, vitaminB12Ug: 0),
            image: "recipe-\(id)"
        )
    }

    private func context(now: Date? = nil, pantry: Set<String> = []) -> RecipeLibraryEngine.Context {
        RecipeLibraryEngine.Context(now: now ?? date(), calendar: calendar, pantry: pantry)
    }

    private func byID(_ recipes: [LibraryRecipe]) -> [String: LibraryRecipe] {
        Dictionary(uniqueKeysWithValues: recipes.map { ($0.id, $0) })
    }

    // MARK: - Weeks

    func test_section_bundledPerishables_neverFileUnderPantry() {
        let perishables = ["pork chop", "pork loin", "smoked pork loin", "bacon", "cooking cream", "cream",
                           "butter", "full-fat cheese", "full-fat creme fraiche", "greek yogurt", "sour cream",
                           "mozzarella", "gorgonzola", "dill", "parsley", "chanterelle"]
        let bundledKeys = Set(RecipeLibraryEngine.bundled.flatMap { $0.ingredients.map(\.pantryKey) })
        for key in perishables {
            XCTAssertTrue(bundledKeys.contains(key), "\(key) is a bundled key")
            XCTAssertNotEqual(WeeklyPrepEngine.section(for: key), .pantry, key)
        }
        XCTAssertEqual(FridgeEngine.defaultShelfDays(place: .fridge, pantryKey: "pork loin"), 3)
    }

    func test_mainProtein_everyBundledPrepCandidate_hasOne() {
        for recipe in WeeklyPrepEngine.candidates(RecipeLibraryEngine.bundled) {
            XCTAssertNotNil(WeeklyPrepEngine.mainProtein(of: recipe), recipe.id)
        }
        let porkLoin = RecipeLibraryEngine.bundled.first { $0.id == "prep-pork-loin-apple-cream-sauce" }
        XCTAssertEqual(porkLoin.flatMap(WeeklyPrepEngine.mainProtein(of:)), .pork)
    }

    func test_unfreezingOne_undoesFreezingOne() {
        let cooked = date(day: 25)
        let fridge = PrepBoxBatch(id: UUID(), recipeID: "chili", cookedAt: cooked, frozenAt: nil, count: 3)
        let frozen = WeeklyPrepEngine.freezingOne(from: [fridge], id: fridge.id, at: date(day: 26))

        let back = WeeklyPrepEngine.unfreezingOne(fridge, from: frozen)

        XCTAssertEqual(back, [fridge])
    }

    func test_unfreezingOne_lastFridgeBox_bringsTheBatchBack() {
        let cooked = date(day: 25)
        let fridge = PrepBoxBatch(id: UUID(), recipeID: "chili", cookedAt: cooked, frozenAt: nil, count: 1)
        let frozen = WeeklyPrepEngine.freezingOne(from: [fridge], id: fridge.id, at: date(day: 26))

        let back = WeeklyPrepEngine.unfreezingOne(fridge, from: frozen)

        XCTAssertEqual(back, [fridge])
    }

    func test_weekStart_midweek_isMondayMidnight() {
        let start = WeeklyPrepEngine.weekStart(for: date(), calendar: calendar)
        XCTAssertEqual(start, calendar.date(from: DateComponents(year: 2026, month: 10, day: 26)))
        XCTAssertEqual(WeeklyPrepEngine.weekNumber(for: date(), calendar: calendar), 44)
    }

    func test_fedWeekStart_beforeFriday_isThisWeek() {
        XCTAssertEqual(
            WeeklyPrepEngine.fedWeekStart(for: date(day: 29, month: 10, hour: 23), calendar: calendar),
            calendar.date(from: DateComponents(year: 2026, month: 10, day: 26))
        )
    }

    func test_fedWeekStart_fromFriday_isNextWeek() {
        XCTAssertEqual(
            WeeklyPrepEngine.fedWeekStart(for: date(day: 30, month: 10, hour: 0), calendar: calendar),
            calendar.date(from: DateComponents(year: 2026, month: 11, day: 2))
        )
        XCTAssertEqual(
            WeeklyPrepEngine.fedWeekStart(for: date(day: 1, month: 11, hour: 20), calendar: calendar),
            calendar.date(from: DateComponents(year: 2026, month: 11, day: 2))
        )
    }

    func test_weekStart_sunday_staysInSameISOWeek() {
        let sunday = date(day: 1, month: 11, hour: 20)
        XCTAssertEqual(
            WeeklyPrepEngine.weekStart(for: sunday, calendar: calendar),
            WeeklyPrepEngine.weekStart(for: date(), calendar: calendar)
        )
    }

    func test_plan_newWeek_startsEmptyAndLastWeekFeedsVariety() {
        let lastWeek = PrepWeek(
            weekStart: WeeklyPrepEngine.weekStart(for: date(), calendar: calendar),
            dishes: [PrepDish(recipeID: "a", servings: 4)],
            bought: ["rice"]
        )
        let nextMonday = date(day: 2, month: 11, hour: 8)

        let plan = WeeklyPrepEngine.plan(for: nextMonday, in: [lastWeek], calendar: calendar)

        XCTAssertTrue(plan.dishes.isEmpty)
        XCTAssertTrue(plan.bought.isEmpty)
        XCTAssertEqual(plan.weekStart, calendar.date(from: DateComponents(year: 2026, month: 11, day: 2)))
        XCTAssertEqual(WeeklyPrepEngine.recentRecipeIDs(in: [lastWeek], before: nextMonday, calendar: calendar), ["a"])
    }

    func test_plan_savedInAnotherTimeZone_isStillThisWeeksPlan() {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        var london = Calendar(identifier: .gregorian)
        london.timeZone = TimeZone(identifier: "Europe/London")!
        let saved = PrepWeek(
            weekStart: WeeklyPrepEngine.weekStart(for: date(), calendar: stockholm),
            dishes: [PrepDish(recipeID: "a", servings: 4)]
        )

        let plan = WeeklyPrepEngine.plan(for: date(), in: [saved], calendar: london)

        XCTAssertEqual(plan.recipeIDs, ["a"])
        XCTAssertEqual(plan.weekStart, saved.weekStart, "keeps its stored start, so writing it back replaces it")
    }

    /// Last week's plan, prepped at `preppedAt`; 2026-10-19 starts week 43.
    private func lastWeek(preppedAt: Date?) -> PrepWeek {
        PrepWeek(
            weekStart: WeeklyPrepEngine.weekStart(for: date(day: 21), calendar: calendar),
            dishes: [PrepDish(recipeID: "a", servings: 4)],
            preppedAt: preppedAt
        )
    }

    func test_plan_preppedLastSunday_isThisWeeksPlanMondayToThursday() {
        let prepped = lastWeek(preppedAt: date(day: 25, hour: 15))

        let monday = WeeklyPrepEngine.plan(for: date(day: 26, hour: 8), in: [prepped], calendar: calendar)
        let thursday = WeeklyPrepEngine.plan(for: date(day: 29, hour: 21), in: [prepped], calendar: calendar)

        XCTAssertEqual(monday.recipeIDs, ["a"])
        XCTAssertEqual(monday.preppedAt, prepped.preppedAt)
        XCTAssertEqual(monday.weekStart, prepped.weekStart, "writing it back replaces last week's plan")
        XCTAssertEqual(thursday.recipeIDs, ["a"])
    }

    func test_plan_fridayAfterAWeekendPrep_isFreeToPlanTheNextOne() {
        let prepped = lastWeek(preppedAt: date(day: 25, hour: 15))

        let friday = WeeklyPrepEngine.plan(for: date(day: 30, hour: 9), in: [prepped], calendar: calendar)

        XCTAssertTrue(friday.dishes.isEmpty)
        XCTAssertEqual(friday.weekStart, WeeklyPrepEngine.weekStart(for: date(), calendar: calendar))
    }

    func test_plan_lastWeekPreppedMidweek_isNotCarriedForward() {
        let prepped = lastWeek(preppedAt: date(day: 21, hour: 18))

        let plan = WeeklyPrepEngine.plan(for: date(day: 26, hour: 8), in: [prepped], calendar: calendar)

        XCTAssertTrue(plan.dishes.isEmpty)
    }

    func test_plan_thisWeeksOwnPlan_winsOverLastWeekendsPrep() {
        let prepped = lastWeek(preppedAt: date(day: 25, hour: 15))
        let own = PrepWeek(
            weekStart: WeeklyPrepEngine.weekStart(for: date(), calendar: calendar),
            dishes: [PrepDish(recipeID: "b", servings: 2)]
        )

        let plan = WeeklyPrepEngine.plan(for: date(day: 27), in: [prepped, own], calendar: calendar)

        XCTAssertEqual(plan.recipeIDs, ["b"])
    }

    func test_recentRecipeIDs_threeWeeksAgo_isForgotten() {
        let old = PrepWeek(
            weekStart: WeeklyPrepEngine.weekStart(for: date(day: 7), calendar: calendar),
            dishes: [PrepDish(recipeID: "old", servings: 4)]
        )
        XCTAssertTrue(WeeklyPrepEngine.recentRecipeIDs(in: [old], before: date(), calendar: calendar).isEmpty)
    }

    // MARK: - Same as last week

    private var abRecipes: [String: LibraryRecipe] {
        byID([recipe("a", ingredients: [ingredient("rice")]), recipe("b", ingredients: [ingredient("tofu")])])
    }

    /// Week 43's plan (2026-10-19), the week before `date()`.
    private func weekBefore(_ dishes: [PrepDish], preppedAt: Date? = nil) -> PrepWeek {
        PrepWeek(weekStart: WeeklyPrepEngine.weekStart(for: date(day: 21), calendar: calendar), dishes: dishes, preppedAt: preppedAt)
    }

    func test_lastWeekDishes_emptyWeek_offersLastWeeksDishesAndServings() {
        let dishes = [PrepDish(recipeID: "a", servings: 6), PrepDish(recipeID: "b", servings: 3)]

        let offered = WeeklyPrepEngine.lastWeekDishes(
            for: date(), in: [weekBefore(dishes)], recipes: abRecipes, calendar: calendar
        )

        XCTAssertEqual(offered, dishes)
    }

    func test_lastWeekDishes_moreThanThisWeekHolds_offersOnlyTheFirst() {
        let dishes = [PrepDish(recipeID: "a", servings: 6), PrepDish(recipeID: "b", servings: 3)]

        let offered = WeeklyPrepEngine.lastWeekDishes(
            for: date(), in: [weekBefore(dishes)], recipes: abRecipes, limit: 1, calendar: calendar
        )

        XCTAssertEqual(offered, [dishes[0]])
    }

    func test_lastWeekDishes_thisWeekAlreadyTheSame_isNil() {
        let dishes = [PrepDish(recipeID: "a", servings: 6), PrepDish(recipeID: "b", servings: 3)]
        let thisWeek = PrepWeek(
            weekStart: WeeklyPrepEngine.weekStart(for: date(), calendar: calendar),
            dishes: dishes.reversed()
        )

        XCTAssertNil(WeeklyPrepEngine.lastWeekDishes(
            for: date(), in: [weekBefore(dishes), thisWeek], recipes: abRecipes, calendar: calendar
        ))
    }

    func test_lastWeekDishes_thisWeekDiffers_isOffered() {
        let dishes = [PrepDish(recipeID: "a", servings: 6), PrepDish(recipeID: "b", servings: 3)]
        let thisWeek = PrepWeek(
            weekStart: WeeklyPrepEngine.weekStart(for: date(), calendar: calendar),
            dishes: [PrepDish(recipeID: "a", servings: 4), PrepDish(recipeID: "b", servings: 3)]
        )

        let offered = WeeklyPrepEngine.lastWeekDishes(
            for: date(), in: [weekBefore(dishes), thisWeek], recipes: abRecipes, calendar: calendar
        )

        XCTAssertEqual(offered, dishes)
    }

    func test_lastWeekDishes_recipeDeletedSince_isLeftOut() {
        let dishes = [PrepDish(recipeID: "gone", servings: 4), PrepDish(recipeID: "b", servings: 3)]

        let offered = WeeklyPrepEngine.lastWeekDishes(
            for: date(), in: [weekBefore(dishes)], recipes: abRecipes, calendar: calendar
        )

        XCTAssertEqual(offered, [PrepDish(recipeID: "b", servings: 3)])
    }

    func test_lastWeekDishes_everyRecipeDeletedSince_isNil() {
        let dishes = [PrepDish(recipeID: "gone", servings: 4)]

        XCTAssertNil(WeeklyPrepEngine.lastWeekDishes(
            for: date(), in: [weekBefore(dishes)], recipes: abRecipes, calendar: calendar
        ))
    }

    func test_lastWeekDishes_noPlanLastWeek_isNil() {
        let twoWeeksAgo = PrepWeek(
            weekStart: WeeklyPrepEngine.weekStart(for: date(day: 14), calendar: calendar),
            dishes: [PrepDish(recipeID: "a", servings: 4)]
        )

        XCTAssertNil(WeeklyPrepEngine.lastWeekDishes(
            for: date(), in: [twoWeeksAgo], recipes: abRecipes, calendar: calendar
        ))
        XCTAssertNil(WeeklyPrepEngine.lastWeekDishes(for: date(), in: [], recipes: abRecipes, calendar: calendar))
    }

    func test_lastWeekDishes_lastWeekendsPrepFeedsThisWeek_isNilUntilFriday() {
        let prepped = weekBefore([PrepDish(recipeID: "a", servings: 4)], preppedAt: date(day: 25, hour: 15))

        let monday = WeeklyPrepEngine.lastWeekDishes(
            for: date(day: 26, hour: 8), in: [prepped], recipes: abRecipes, calendar: calendar
        )
        let friday = WeeklyPrepEngine.lastWeekDishes(
            for: date(day: 30, hour: 9), in: [prepped], recipes: abRecipes, calendar: calendar
        )

        XCTAssertNil(monday, "Monday to Thursday this week shows those prepped boxes")
        XCTAssertEqual(friday, [PrepDish(recipeID: "a", servings: 4)])
    }

    func test_lastWeekDishes_thisWeekPrepped_isNil() {
        let thisWeek = PrepWeek(
            weekStart: WeeklyPrepEngine.weekStart(for: date(), calendar: calendar),
            dishes: [PrepDish(recipeID: "b", servings: 4)],
            preppedAt: date(day: 27)
        )

        XCTAssertNil(WeeklyPrepEngine.lastWeekDishes(
            for: date(), in: [weekBefore([PrepDish(recipeID: "a", servings: 4)]), thisWeek],
            recipes: abRecipes, calendar: calendar
        ))
    }

    func test_lastWeekDishes_thisWeeksShoppingOrPrepStarted_isNil() {
        let start = WeeklyPrepEngine.weekStart(for: date(), calendar: calendar)
        let lastWeek = weekBefore([PrepDish(recipeID: "a", servings: 4)])
        var shopping = PrepWeek(weekStart: start, dishes: [PrepDish(recipeID: "b", servings: 4)])
        shopping.bought = ["tofu"]
        var cooking = PrepWeek(weekStart: start, dishes: [PrepDish(recipeID: "b", servings: 4)])
        cooking.doneTasks = ["task"]

        for thisWeek in [shopping, cooking] {
            XCTAssertNil(WeeklyPrepEngine.lastWeekDishes(
                for: date(), in: [lastWeek, thisWeek], recipes: abRecipes, calendar: calendar
            ))
        }
    }

    func test_lastWeekDishes_acrossNewYear_findsWeek52And53() {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        let dishes = [PrepDish(recipeID: "a", servings: 5)]
        // 2027-12-29 is in ISO week 52; 2028-01-05 in week 1.
        // 2026-12-30 is in ISO week 53; 2027-01-05 in week 1.
        let cases = [
            (last: DateComponents(year: 2027, month: 12, day: 29, hour: 12), now: DateComponents(year: 2028, month: 1, day: 5, hour: 12), week: 52),
            (last: DateComponents(year: 2026, month: 12, day: 30, hour: 12), now: DateComponents(year: 2027, month: 1, day: 5, hour: 12), week: 53),
        ]
        for item in cases {
            let last = stockholm.date(from: item.last)!
            let now = stockholm.date(from: item.now)!
            XCTAssertEqual(WeeklyPrepEngine.weekNumber(for: last, calendar: stockholm), item.week)
            XCTAssertEqual(WeeklyPrepEngine.weekNumber(for: now, calendar: stockholm), 1)
            let plan = PrepWeek(weekStart: WeeklyPrepEngine.weekStart(for: last, calendar: stockholm), dishes: dishes)

            let offered = WeeklyPrepEngine.lastWeekDishes(for: now, in: [plan], recipes: abRecipes, calendar: stockholm)

            XCTAssertEqual(offered, dishes, "week \(item.week)")
        }
    }

    // MARK: - Suggestion

    func test_suggestWeek_picksTwoDistinctMealPrepDishesWithDifferentProteins() {
        let recipes = [
            recipe("chicken-a", ingredients: [ingredient("chicken breast"), ingredient("rice")], protein: 50),
            recipe("chicken-b", ingredients: [ingredient("chicken thigh"), ingredient("rice")], protein: 48),
            recipe("salmon", ingredients: [ingredient("salmon"), ingredient("potato")], protein: 35),
            recipe("oats", ingredients: [ingredient("oat")], protein: 60, category: .breakfast),
            recipe("not-prep", ingredients: [ingredient("beef")], protein: 70, mealPrep: false),
        ]

        let ranked = WeeklyPrepEngine.ranked(recipes, context: context(), recentRecipeIDs: [])
        let week = WeeklyPrepEngine.suggestWeek(from: ranked)

        XCTAssertEqual(week.map(\.recipeID), ["chicken-a", "salmon"])
        XCTAssertEqual(week.map(\.servings), [4, 4])
    }

    func test_suggestWeek_recentDish_isRankedBelowFreshOne() {
        let recipes = [
            recipe("chicken", ingredients: [ingredient("chicken breast")], protein: 50),
            recipe("beef", ingredients: [ingredient("minced beef")], protein: 45),
            recipe("lentils", ingredients: [ingredient("lentil")], protein: 30),
        ]

        let ranked = WeeklyPrepEngine.ranked(recipes, context: context(), recentRecipeIDs: ["chicken"])
        let week = WeeklyPrepEngine.suggestWeek(from: ranked)

        XCTAssertEqual(week.map(\.recipeID), ["beef", "lentils"])
    }

    func test_suggestWeek_onlyOneProtein_stillFillsTheWeek() {
        let recipes = [
            recipe("chicken-a", ingredients: [ingredient("chicken breast")]),
            recipe("chicken-b", ingredients: [ingredient("chicken thigh")]),
        ]
        let week = WeeklyPrepEngine.suggestWeek(from: recipes)
        XCTAssertEqual(week.count, 2)
    }

    func test_suggestWeek_bundledLibrary_givesTwoMealPrepBoxes() {
        let library = RecipeLibraryEngine.bundled
        XCTAssertFalse(library.isEmpty, "recipe-library.json failed to load")
        let week = WeeklyPrepEngine.suggestWeek(
            from: WeeklyPrepEngine.ranked(library, context: context(), recentRecipeIDs: [])
        )
        let recipes = byID(library)
        let picked = week.compactMap { recipes[$0.recipeID] }
        guard picked.count == 2 else {
            return XCTFail("expected 2 meal-prep boxes, got \(picked.count)")
        }
        XCTAssertTrue(picked.allSatisfy(\.mealPrep))
        XCTAssertNotEqual(WeeklyPrepEngine.mainProtein(of: picked[0]), WeeklyPrepEngine.mainProtein(of: picked[1]))
    }

    // MARK: - Shopping list

    func test_shoppingList_sharedIngredient_mergesAndScalesByServings() {
        let first = recipe("a", ingredients: [ingredient("chicken breast", grams: 150), ingredient("brown rice", grams: 70)])
        let second = recipe("b", ingredients: [ingredient("salmon", grams: 120), ingredient("brown rice", grams: 60)])
        let dishes = [PrepDish(recipeID: "a", servings: 4), PrepDish(recipeID: "b", servings: 2)]

        let list = WeeklyPrepEngine.shoppingList(for: dishes, recipes: byID([first, second]))

        XCTAssertEqual(list.map(\.pantryKey), ["chicken breast", "brown rice", "salmon"])
        XCTAssertEqual(list.first { $0.pantryKey == "brown rice" }?.grams, 70 * 4 + 60 * 2)
        XCTAssertEqual(list.first { $0.pantryKey == "chicken breast" }?.grams, 600)
    }

    func test_section_followsTheIngredientsShelf() {
        XCTAssertEqual(WeeklyPrepEngine.section(for: "broccoli"), .produce)
        XCTAssertEqual(WeeklyPrepEngine.section(for: "salmon"), .meatAndFish)
        XCTAssertEqual(WeeklyPrepEngine.section(for: "yogurt"), .dairy)
        XCTAssertEqual(WeeklyPrepEngine.section(for: "green pea"), .frozen)
        XCTAssertEqual(WeeklyPrepEngine.section(for: "soy sauce"), .pantry)
    }

    // MARK: - Prep day

    func test_prepTasks_slowStepsFirstThenCookingThenPacking() {
        let stew = recipe("stew", ingredients: [ingredient("beef")], minutes: 90, steps: [
            "Brown the beef.", "Simmer for an hour.", "Divide into boxes.",
        ])
        let bowl = recipe("bowl", ingredients: [ingredient("chicken breast")], minutes: 30, steps: [
            "Cook the rice.", "Fry the chicken.", "Pack.",
        ])
        let dishes = [PrepDish(recipeID: "bowl", servings: 4), PrepDish(recipeID: "stew", servings: 5)]

        let tasks = WeeklyPrepEngine.prepTasks(for: dishes, recipes: byID([stew, bowl]))

        XCTAssertEqual(tasks.map(\.id), [
            "bowl#step0",
            "stew#step0", "stew#step1", "bowl#step1",
            "stew#step2", "stew#portion", "bowl#step2", "bowl#portion", "cool",
        ])
        XCTAssertEqual(tasks.first { $0.id == "stew#portion" }?.kind, .portion(boxes: 5))
        XCTAssertEqual(tasks.first?.phase, .start)
        XCTAssertEqual(tasks.last?.kind, .cool)
    }

    // MARK: - Boxes

    func test_eatBy_fridgeBox_isCookedDayPlusFridgeDays() {
        let batch = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 1, month: 11, hour: 15), frozenAt: nil, count: 4)
        let eatBy = WeeklyPrepEngine.eatBy(batch, fridgeDays: 4, calendar: calendar)

        XCTAssertEqual(eatBy, calendar.date(from: DateComponents(year: 2026, month: 11, day: 5)))
        XCTAssertEqual(WeeklyPrepEngine.freshness(eatBy: eatBy, now: date(day: 2, month: 11), calendar: calendar), .fresh)
        XCTAssertEqual(WeeklyPrepEngine.freshness(eatBy: eatBy, now: date(day: 4, month: 11), calendar: calendar), .soon)
        XCTAssertEqual(WeeklyPrepEngine.freshness(eatBy: eatBy, now: date(day: 5, month: 11, hour: 22), calendar: calendar), .soon)
        XCTAssertEqual(WeeklyPrepEngine.freshness(eatBy: eatBy, now: date(day: 6, month: 11), calendar: calendar), .expired)
    }

    func test_eatBy_frozenBox_keepsThreeMonths() {
        let batch = PrepBoxBatch(
            id: UUID(), recipeID: "a", cookedAt: date(day: 1, month: 11), frozenAt: date(day: 2, month: 11), count: 1
        )
        let eatBy = WeeklyPrepEngine.eatBy(batch, fridgeDays: 4, calendar: calendar)

        XCTAssertEqual(eatBy, calendar.date(from: DateComponents(year: 2027, month: 2, day: 2)))
        XCTAssertEqual(WeeklyPrepEngine.freshness(eatBy: eatBy, now: date(day: 20, month: 12), calendar: calendar), .fresh)
    }

    func test_boxes_afterPrep_makeOneBatchPerDishWithItsServings() {
        let batches = WeeklyPrepEngine.boxes(
            for: [PrepDish(recipeID: "a", servings: 4), PrepDish(recipeID: "b", servings: 5)],
            cookedAt: date()
        )
        XCTAssertEqual(batches.map(\.count), [4, 5])
        XCTAssertTrue(batches.allSatisfy { !$0.isFrozen })
    }

    func test_removingOne_decrementsAndDropsEmptyBatch() {
        let batch = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(), frozenAt: nil, count: 2)

        let once = WeeklyPrepEngine.removingOne(from: [batch], id: batch.id)
        XCTAssertEqual(once.first?.count, 1)

        let twice = WeeklyPrepEngine.removingOne(from: once, id: batch.id)
        XCTAssertTrue(twice.isEmpty)
    }

    func test_returningOne_toLiveBatch_incrementsCount() {
        let batch = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(), frozenAt: nil, count: 3)
        let eaten = WeeklyPrepEngine.removingOne(from: [batch], id: batch.id)
        let returned = WeeklyPrepEngine.returningOne(batch, to: eaten)
        XCTAssertEqual(returned, [batch])
    }

    func test_returningOne_afterLastBoxEaten_restoresBatchOfOne() {
        let batch = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(), frozenAt: nil, count: 1)
        let eaten = WeeklyPrepEngine.removingOne(from: [batch], id: batch.id)
        XCTAssertTrue(eaten.isEmpty)
        let returned = WeeklyPrepEngine.returningOne(batch, to: eaten)
        XCTAssertEqual(returned.map(\.id), [batch.id])
        XCTAssertEqual(returned.first?.count, 1)
        XCTAssertEqual(returned.first?.cookedAt, batch.cookedAt)
    }

    func test_freezingOne_movesABoxAndJoinsFrozenBatch() {
        let fridge = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(), frozenAt: nil, count: 4)

        let once = WeeklyPrepEngine.freezingOne(from: [fridge], id: fridge.id, at: date(day: 29))
        let twice = WeeklyPrepEngine.freezingOne(from: once, id: fridge.id, at: date(day: 30))

        XCTAssertEqual(twice.first { !$0.isFrozen }?.count, 2)
        XCTAssertEqual(twice.filter(\.isFrozen).count, 1)
        XCTAssertEqual(twice.first(where: \.isFrozen)?.count, 2)
        XCTAssertEqual(twice.first(where: \.isFrozen)?.frozenAt, date(day: 29))
    }

    func test_pruned_longExpiredBatch_isDropped() {
        let dish = recipe("a", ingredients: [ingredient("rice")], fridgeDays: 3)
        let stale = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 1), frozenAt: nil, count: 2)
        let recent = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 25), frozenAt: nil, count: 2)

        let kept = WeeklyPrepEngine.pruned([stale, recent], recipes: byID([dish]), now: date(), calendar: calendar)

        XCTAssertEqual(kept.map(\.id), [recent.id])
    }

    func test_nextReminder_isEveningBeforeSoonestFridgeEatBy() {
        let dish = recipe("a", ingredients: [ingredient("rice")], fridgeDays: 3)
        let fridge = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 1, month: 11), frozenAt: nil, count: 2)
        let frozen = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(), frozenAt: date(), count: 1)

        let reminder = WeeklyPrepEngine.nextReminder(
            for: [frozen, fridge], recipes: byID([dish]), now: date(day: 1, month: 11, hour: 18), calendar: calendar
        )

        XCTAssertEqual(reminder?.fireDate, date(day: 3, month: 11, hour: 18))
        XCTAssertEqual(reminder?.recipeIDs, ["a"])
    }

    func test_nextReminder_afterTheEveningBefore_fallsBackToThatMorning() {
        let dish = recipe("a", ingredients: [ingredient("rice")], fridgeDays: 3)
        let fridge = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 1, month: 11), frozenAt: nil, count: 2)

        let reminder = WeeklyPrepEngine.nextReminder(
            for: [fridge], recipes: byID([dish]), now: date(day: 3, month: 11, hour: 20), calendar: calendar
        )

        XCTAssertEqual(reminder?.fireDate, date(day: 4, month: 11, hour: 8))
        XCTAssertEqual(reminder?.eatBy, calendar.startOfDay(for: date(day: 4, month: 11)))
        XCTAssertEqual(reminder?.recipeIDs, ["a"])
    }

    // MARK: - Dishes for the work week

    /// Monday to Friday, 8 to 17, switched on.
    private func weekdaySchedule(daysOff: Set<String> = []) -> WorkSchedule {
        WorkSchedule(
            isEnabled: true,
            weekly: Dictionary(uniqueKeysWithValues: (2...6).map {
                ($0, WorkSchedule.Shift(start: 8 * 60, end: 17 * 60, breakStart: 12 * 60, breakMinutes: 30))
            }),
            extraShifts: [:],
            daysOff: daysOff,
            commuteMinutes: 0,
            updatedAt: date(day: 1)
        )
    }

    func test_fiveWorkdays_needFiveBoxes_andTwoOrThreeDishes() {
        let boxes = WeeklyPrepEngine.boxesNeeded(for: date(), schedule: weekdaySchedule(), calendar: calendar)

        XCTAssertEqual(boxes, 5)
        XCTAssertEqual(WeeklyPrepEngine.dishesPerWeek(boxes: boxes, portionsPerDish: 4), 2)
        XCTAssertEqual(WeeklyPrepEngine.dishesPerWeek(boxes: boxes, portionsPerDish: 2), 3)
    }

    func test_noSchedule_keepsTwoDishes() {
        let boxes = WeeklyPrepEngine.boxesNeeded(for: date(), schedule: nil, calendar: calendar)

        XCTAssertEqual(boxes, 0)
        XCTAssertEqual(WeeklyPrepEngine.dishesPerWeek(boxes: boxes, portionsPerDish: 4), 2)
        XCTAssertEqual(WeeklyPrepEngine.dishesPerWeek(boxes: 5, portionsPerDish: 0), 2, "no prep dishes to size by")
    }

    func test_dishesPerWeek_staysWithinOneToThree() {
        XCTAssertEqual(WeeklyPrepEngine.dishesPerWeek(boxes: 2, portionsPerDish: 4), 1)
        XCTAssertEqual(WeeklyPrepEngine.dishesPerWeek(boxes: 14, portionsPerDish: 4), 3)
    }

    func test_dishLimit_shortWeek_stillTakesASecondDishByHand() {
        XCTAssertEqual(WeeklyPrepEngine.dishLimit(suggested: 1), 2)
        XCTAssertEqual(WeeklyPrepEngine.dishLimit(suggested: 3), 3)
    }

    func test_boxesNeeded_fromFriday_countsNextWeeksShifts() {
        let schedule = weekdaySchedule(daysOff: [DayKey.dashed(date(day: 3, month: 11), calendar: calendar)])

        XCTAssertEqual(WeeklyPrepEngine.boxesNeeded(for: date(day: 30), schedule: schedule, calendar: calendar), 4)
        XCTAssertEqual(WeeklyPrepEngine.boxesNeeded(for: date(day: 29), schedule: schedule, calendar: calendar), 5)
    }

    func test_portionsPerDish_isTheFewestServingsOfAPrepDish() {
        let recipes = [
            recipe("five", ingredients: [ingredient("rice")], servings: 5),
            recipe("four", ingredients: [ingredient("rice")], servings: 4),
            recipe("oats", ingredients: [ingredient("oat")], category: .breakfast, servings: 2),
        ]

        XCTAssertEqual(WeeklyPrepEngine.portionsPerDish(recipes), 4)
        XCTAssertEqual(WeeklyPrepEngine.portionsPerDish([]), 0)
    }

    func test_suggestWeek_threeDishes_eachOnItsOwnProtein() {
        let recipes = [
            recipe("chicken-a", ingredients: [ingredient("chicken breast")], protein: 50),
            recipe("chicken-b", ingredients: [ingredient("chicken thigh")], protein: 48),
            recipe("salmon", ingredients: [ingredient("salmon")], protein: 40),
            recipe("lentils", ingredients: [ingredient("lentil")], protein: 30),
        ]

        let ranked = WeeklyPrepEngine.ranked(recipes, context: context(), recentRecipeIDs: [])
        let week = WeeklyPrepEngine.suggestWeek(from: ranked, count: 3)

        XCTAssertEqual(week.map(\.recipeID), ["chicken-a", "salmon", "lentils"])
    }

    // MARK: - Lunches the boxes cover

    func test_lunchesCovered_countsFridgeBoxesStillGoodOnEachDay() {
        let dish = recipe("a", ingredients: [ingredient("rice")], fridgeDays: 3)
        // Cooked on the 27th: good through the 30th.
        let fridge = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 27), frozenAt: nil, count: 5)
        let frozen = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 27), frozenAt: date(day: 27), count: 4)

        let recipes = byID([dish])

        XCTAssertEqual(
            WeeklyPrepEngine.lunchesCovered(by: [fridge, frozen], recipes: recipes, days: 1, schedule: nil, now: date(), calendar: calendar), 1
        )
        XCTAssertEqual(
            WeeklyPrepEngine.lunchesCovered(by: [fridge, frozen], recipes: recipes, days: 7, schedule: nil, now: date(), calendar: calendar), 3,
            "the 28th to the 30th; the rest go off and the freezer waits"
        )
    }

    func test_lunchesCovered_noBoxes_coversNothing() {
        XCTAssertEqual(
            WeeklyPrepEngine.lunchesCovered(by: [], recipes: [:], days: 3, schedule: nil, now: date(), calendar: calendar), 0
        )
    }

    func test_lunchesCovered_withSchedule_onlyShiftDaysTakeABox() {
        let dish = recipe("a", ingredients: [ingredient("rice")], fridgeDays: 10)
        let fridge = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 27), frozenAt: nil, count: 5)

        // Friday the 30th to Monday 2 November: Friday and Monday are shifts.
        XCTAssertEqual(
            WeeklyPrepEngine.lunchesCovered(
                by: [fridge], recipes: byID([dish]), days: 4, schedule: weekdaySchedule(), now: date(day: 30), calendar: calendar
            ),
            2
        )
    }

    func test_lunchesCovered_afterLunchTime_skipsToday() {
        let dish = recipe("a", ingredients: [ingredient("rice")], fridgeDays: 10)
        let fridge = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 27), frozenAt: nil, count: 5)

        XCTAssertEqual(
            WeeklyPrepEngine.lunchesCovered(
                by: [fridge], recipes: byID([dish]), days: 3, schedule: nil, now: date(hour: 15), calendar: calendar
            ),
            2
        )
    }
}

@MainActor
final class WeeklyPrepStoreTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))!
    }

    private func recipe() -> LibraryRecipe {
        LibraryRecipe(
            id: "chili", name: "Chili", nameSV: "Chili", category: .dinner, mealPrep: true,
            minutes: 40, servings: 2, fridgeDays: 4, tags: ["meal-prep"],
            ingredients: [LibraryRecipe.Ingredient(name: "Beans", nameSV: "Bönor", grams: 200, pantryKey: "beans")],
            steps: ["Cook."], stepsSV: ["Koka."], calories: 500, proteinG: 40, carbsG: 50, fatG: 10, fiberG: 6,
            micros: LibraryRecipe.Micros(sodiumMg: 0, potassiumMg: 0, ironMg: 0, calciumMg: 0, vitaminDUg: 0, vitaminB12Ug: 0),
            image: "recipe-chili"
        )
    }

    private func recipe(id: String, pantryKey: String) -> LibraryRecipe {
        LibraryRecipe(
            id: id, name: id.capitalized, nameSV: id, category: .lunch, mealPrep: true,
            minutes: 30, servings: 4, fridgeDays: 4, tags: ["meal-prep"],
            ingredients: [LibraryRecipe.Ingredient(name: pantryKey, nameSV: pantryKey, grams: 200, pantryKey: pantryKey)],
            steps: ["Cook."], stepsSV: ["Koka."], calories: 500, proteinG: 40, carbsG: 50, fatG: 10, fiberG: 6,
            micros: LibraryRecipe.Micros(sodiumMg: 0, potassiumMg: 0, ironMg: 0, calciumMg: 0, vitaminDUg: 0, vitaminB12Ug: 0),
            image: "recipe-\(id)"
        )
    }

    private func preppedStore(defaults: UserDefaults, cookedAt: Date) -> WeeklyPrepStore {
        let store = WeeklyPrepStore(defaults: defaults, library: [recipe()])
        store.replace(nil, with: recipe(), schedule: nil, now: cookedAt, calendar: calendar)
        store.finishPrep(now: cookedAt, calendar: calendar)
        return store
    }

    private func scratchDefaults() -> (UserDefaults, String) {
        let suite = "WeeklyPrepStoreTests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    func test_stateWithOneDamagedBox_keepsThePlanAndSetsTheBlobAside() throws {
        let (defaults, suite) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = preppedStore(defaults: defaults, cookedAt: date(day: 26))
        let plans = store.plans
        let saved = try XCTUnwrap(defaults.data(forKey: "weeklyPrep.state"))
        var state = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        var boxes = try XCTUnwrap(state["boxes"] as? [[String: Any]])
        boxes[0]["id"] = "not-a-uuid"
        state["boxes"] = boxes
        let damaged = try JSONSerialization.data(withJSONObject: state)
        defaults.set(damaged, forKey: "weeklyPrep.state")

        let relaunched = WeeklyPrepStore(defaults: defaults, library: [recipe()])

        XCTAssertEqual(relaunched.plans, plans)
        XCTAssertTrue(relaunched.boxes.isEmpty)
        XCTAssertEqual(defaults.data(forKey: WeeklyPrepStore.corruptKey), damaged)
    }

    func test_deletingMealEatenFromBox_givesTheBoxBack() throws {
        let (defaults, suite) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let cooked = date(day: 26)
        let store = preppedStore(defaults: defaults, cookedAt: cooked)
        let batch = try XCTUnwrap(store.boxes.first)
        XCTAssertEqual(batch.count, 2)
        let meal = UUID()

        store.eatOne(batch.id, loggedAs: meal, now: date(day: 27), calendar: calendar)
        XCTAssertEqual(store.boxes.first?.count, 1)
        store.returnBox(forMeal: meal, now: date(day: 27), calendar: calendar)

        XCTAssertEqual(store.boxes.first?.count, 2)
        store.returnBox(forMeal: meal, now: date(day: 27), calendar: calendar)
        XCTAssertEqual(store.boxes.first?.count, 2, "a second delete of the same meal returns nothing")
    }

    func test_deletingMealFromLastBox_afterRelaunch_restoresBatch() throws {
        let (defaults, suite) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = preppedStore(defaults: defaults, cookedAt: date(day: 26))
        let batch = try XCTUnwrap(store.boxes.first)
        let first = UUID(), second = UUID()
        store.eatOne(batch.id, loggedAs: first, now: date(day: 27), calendar: calendar)
        store.eatOne(batch.id, loggedAs: second, now: date(day: 27), calendar: calendar)
        XCTAssertTrue(store.boxes.isEmpty)

        let relaunched = WeeklyPrepStore(defaults: defaults, library: [recipe()])
        relaunched.returnBox(forMeal: second, now: date(day: 28), calendar: calendar)

        XCTAssertEqual(relaunched.boxes.map(\.id), [batch.id])
        XCTAssertEqual(relaunched.boxes.first?.count, 1)
    }

    func test_deletingUnrelatedMeal_leavesBoxesAlone() throws {
        let (defaults, suite) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = preppedStore(defaults: defaults, cookedAt: date(day: 26))
        let before = store.boxes

        store.returnBox(forMeal: UUID(), now: date(day: 27), calendar: calendar)

        XCTAssertEqual(store.boxes, before)
    }

    func test_unfinishPrep_takesTheBoxesOutAndOpensThePlan() {
        let (defaults, suite) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let cooked = date(day: 26)
        let store = preppedStore(defaults: defaults, cookedAt: cooked)
        XCTAssertFalse(store.boxes.isEmpty)

        store.unfinishPrep(now: date(day: 26, hour: 13), calendar: calendar)

        XCTAssertTrue(store.boxes.isEmpty)
        XCTAssertNil(store.plan(now: date(day: 26, hour: 13), calendar: calendar).preppedAt)
        XCTAssertEqual(store.plans.count, 1)
    }

    func test_removeBatch_thenRestore_putsTheWholeBatchBack() throws {
        let (defaults, suite) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = preppedStore(defaults: defaults, cookedAt: date(day: 26))
        let batch = try XCTUnwrap(store.boxes.first)

        store.removeBatch(batch.id, now: date(day: 27), calendar: calendar)
        XCTAssertTrue(store.boxes.isEmpty)
        store.restoreBatch(batch, now: date(day: 27), calendar: calendar)
        store.restoreBatch(batch, now: date(day: 27), calendar: calendar)

        XCTAssertEqual(store.boxes, [batch], "a second restore adds nothing")
    }

    func test_removeOne_thenPutBack_restoresTheCount() throws {
        let (defaults, suite) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = preppedStore(defaults: defaults, cookedAt: date(day: 26))
        let batch = try XCTUnwrap(store.boxes.first)
        XCTAssertEqual(batch.count, 2)

        store.removeOne(batch.id, now: date(day: 27), calendar: calendar)
        store.putBackOne(batch, now: date(day: 27), calendar: calendar)

        XCTAssertEqual(store.boxes, [batch])
    }

    func test_removeLastBox_thenPutBack_bringsTheBatchBack() throws {
        let (defaults, suite) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = preppedStore(defaults: defaults, cookedAt: date(day: 26))
        let batch = try XCTUnwrap(store.boxes.first)
        store.removeOne(batch.id, now: date(day: 27), calendar: calendar)
        let last = try XCTUnwrap(store.boxes.first)

        store.removeOne(last.id, now: date(day: 27), calendar: calendar)
        XCTAssertTrue(store.boxes.isEmpty)
        store.putBackOne(last, now: date(day: 27), calendar: calendar)

        XCTAssertEqual(store.boxes.map(\.id), [batch.id])
        XCTAssertEqual(store.boxes.first?.count, 1)
    }

    func test_replace_breakfastPrep_isNotPlannedAsMainBox() {
        let (defaults, suite) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let oats = LibraryRecipe(
            id: "overnight-oats", name: "Overnight oats", nameSV: "Overnight oats", category: .breakfast, mealPrep: true,
            minutes: 10, servings: 4, fridgeDays: 3, tags: ["meal-prep"],
            ingredients: [LibraryRecipe.Ingredient(name: "Oats", nameSV: "Havregryn", grams: 200, pantryKey: "oats")],
            steps: ["Mix."], stepsSV: ["Blanda."], calories: 400, proteinG: 25, carbsG: 50, fatG: 10, fiberG: 6,
            micros: LibraryRecipe.Micros(sodiumMg: 0, potassiumMg: 0, ironMg: 0, calciumMg: 0, vitaminDUg: 0, vitaminB12Ug: 0),
            image: "recipe-overnight-oats"
        )
        let store = WeeklyPrepStore(defaults: defaults, library: [recipe(), oats])
        let now = date(day: 27)

        store.replace(nil, with: oats, schedule: nil, now: now, calendar: calendar)

        XCTAssertFalse(WeeklyPrepEngine.isCandidate(oats))
        XCTAssertTrue(store.plan(now: now, calendar: calendar).dishes.isEmpty)
    }

    func test_setDishes_bringsBackHandSetBoxCounts() {
        let (defaults, suite) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WeeklyPrepStore(defaults: defaults, library: [recipe()])
        let now = date(day: 27)
        store.replace(nil, with: recipe(), schedule: nil, now: now, calendar: calendar)
        store.setServings(6, for: "chili", now: now, calendar: calendar)
        let picked = store.plan(now: now, calendar: calendar).dishes

        store.setDishes([], now: now, calendar: calendar)
        store.setDishes(picked, now: now, calendar: calendar)

        XCTAssertEqual(store.plan(now: now, calendar: calendar).dishes, [PrepDish(recipeID: "chili", servings: 6)])
    }

    func test_repeatLastWeek_replacesHandPickedPlan_andUndoBringsItBack() {
        let (defaults, suite) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WeeklyPrepStore(defaults: defaults, library: [recipe(), recipe(id: "dal", pantryKey: "lentil")])
        let lastWeek = [PrepDish(recipeID: "chili", servings: 6)]
        store.setDishes(lastWeek, now: date(day: 21), calendar: calendar)
        let now = date(day: 28)
        store.setDishes([PrepDish(recipeID: "dal", servings: 2)], now: now, calendar: calendar)
        let handPicked = store.plan(now: now, calendar: calendar).dishes

        store.repeatLastWeek(schedule: nil, now: now, calendar: calendar)
        let repeated = store.plan(now: now, calendar: calendar)

        XCTAssertEqual(repeated.dishes, lastWeek)
        XCTAssertEqual(WeeklyPrepEngine.shoppingList(for: repeated.dishes, recipes: store.recipes).map(\.pantryKey), ["beans"])
        XCTAssertNil(store.lastWeekDishes(schedule: nil, now: now, calendar: calendar), "nothing left to offer once copied")
        XCTAssertEqual(store.plans.count, 2, "last week's plan is kept as it was")

        store.setDishes(handPicked, now: now, calendar: calendar)

        XCTAssertEqual(store.plan(now: now, calendar: calendar).dishes, handPicked)
    }

    // MARK: - Box to eat

    private func close(box: UUID?) -> EveningClose {
        EveningClose(closedOn: date(day: 27), routineID: nil, isRestDay: false, boxBatchID: box, bedtimeMinute: 23 * 60)
    }

    func test_boxToEat_noClose_isTheSoonest() {
        let soonest = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 26), frozenAt: nil, count: 2)
        let later = PrepBoxBatch(id: UUID(), recipeID: "b", cookedAt: date(day: 27), frozenAt: nil, count: 2)
        XCTAssertEqual(WeeklyPrepEngine.boxToEat(from: [soonest, later], plan: nil), soonest)
    }

    func test_boxToEat_closePickedABox_isThatBox() {
        let soonest = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 26), frozenAt: nil, count: 2)
        let later = PrepBoxBatch(id: UUID(), recipeID: "b", cookedAt: date(day: 27), frozenAt: nil, count: 2)
        XCTAssertEqual(WeeklyPrepEngine.boxToEat(from: [soonest, later], plan: close(box: later.id)), later)
    }

    func test_boxToEat_closeChoseNoBox_isNone() {
        let soonest = PrepBoxBatch(id: UUID(), recipeID: "a", cookedAt: date(day: 26), frozenAt: nil, count: 2)
        XCTAssertNil(WeeklyPrepEngine.boxToEat(from: [soonest], plan: close(box: nil)))
    }

    func test_deliveredReminderStale_onEatByDay_staysAndGoesTheDayAfter() throws {
        let delivered = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 18)))
        let eatByNoon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 12)))
        let dayAfter = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 5, hour: 9)))

        XCTAssertFalse(WeeklyPrepEngine.isDeliveredReminderStale(deliveredAt: delivered, now: eatByNoon, calendar: calendar))
        XCTAssertTrue(WeeklyPrepEngine.isDeliveredReminderStale(deliveredAt: delivered, now: dayAfter, calendar: calendar))
    }
}
