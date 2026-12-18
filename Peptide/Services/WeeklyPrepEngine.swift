import Foundation

/// Weekly meal prep: which dishes to cook this week, what to buy, the
/// order to cook it in on prep day and how long each box keeps.
///
/// Pure and deterministic like `RecipeLibraryEngine`, whose ranking it
/// reuses: the clock, the calendar, the pantry and earlier weeks are all
/// passed in. Ties break on the recipe id.
enum WeeklyPrepEngine {

    /// Dishes for a week with no shifts to size the prep by.
    static let defaultDishesPerWeek = 2
    static let dishRange = 1...3
    static let servingRange = 1...12

    // MARK: - Dishes for the work week

    /// The work lunches a prep made now has to cover: a box for every
    /// shift in the week it feeds (`fedWeekStart`), 0 without a schedule.
    static func boxesNeeded(for now: Date, schedule: WorkSchedule?, calendar: Calendar) -> Int {
        WorkScheduleEngine.workdays(
            inWeekStarting: fedWeekStart(for: now, calendar: calendar), schedule: schedule, calendar: calendar
        )
    }

    /// Boxes a dish is counted on: the fewest servings any prep dish in
    /// `recipes` makes, so the boxes are covered whichever dishes are
    /// picked. 0 when there are none.
    static func portionsPerDish(_ recipes: [LibraryRecipe]) -> Int {
        candidates(recipes).map(\.servings).min() ?? 0
    }

    /// Dishes to cover `boxes` at `portionsPerDish` boxes each, within
    /// `dishRange`; the default two when there are no boxes to size by
    /// (no work schedule, or a week without shifts).
    static func dishesPerWeek(boxes: Int, portionsPerDish: Int) -> Int {
        guard boxes > 0, portionsPerDish > 0 else { return defaultDishesPerWeek }
        let needed = (boxes + portionsPerDish - 1) / portionsPerDish
        return min(dishRange.upperBound, max(dishRange.lowerBound, needed))
    }

    /// Dishes a week may hold when picked by hand: the suggested count,
    /// but never fewer than the default two, so a short week can still
    /// take a second dish.
    static func dishLimit(suggested: Int) -> Int {
        max(suggested, defaultDishesPerWeek)
    }

    // MARK: - Weeks

    /// `calendar` with ISO 8601 week rules (weeks start on Monday, week 1
    /// holds the first Thursday), keeping its time zone and locale.
    static func isoCalendar(_ calendar: Calendar) -> Calendar {
        var iso = calendar
        iso.firstWeekday = 2
        iso.minimumDaysInFirstWeek = 4
        return iso
    }

    /// Monday 00:00 of the ISO week holding `date`.
    static func weekStart(for date: Date, calendar: Calendar) -> Date {
        let iso = isoCalendar(calendar)
        return iso.dateInterval(of: .weekOfYear, for: date)?.start ?? iso.startOfDay(for: date)
    }

    static func weekNumber(for date: Date, calendar: Calendar) -> Int {
        isoCalendar(calendar).component(.weekOfYear, from: date)
    }

    /// The plan for the week holding `now`; else last week's when its
    /// boxes were prepped at the weekend for this one; else an empty one,
    /// so a new week starts clean.
    /// A plan found keeps the `weekStart` it was saved with, so writing it
    /// back replaces it rather than adding a second plan for the week.
    static func plan(for now: Date, in plans: [PrepWeek], calendar: Calendar) -> PrepWeek {
        let start = weekStart(for: now, calendar: calendar)
        return savedPlan(startingAt: start, in: plans, calendar: calendar)
            ?? weekendPrep(feeding: now, in: plans, calendar: calendar)
            ?? PrepWeek(weekStart: start)
    }

    /// Days from Monday that start the weekend: a prep finished from then
    /// on cooks for the week after, and the week is free to plan it.
    static let weekendStartDay = 4

    /// Monday of the week a prep made now feeds: this one, or from Friday
    /// the next.
    static func fedWeekStart(for now: Date, calendar: Calendar) -> Date {
        let iso = isoCalendar(calendar)
        let start = weekStart(for: now, calendar: calendar)
        guard let weekend = iso.date(byAdding: .day, value: weekendStartDay, to: start), now >= weekend else { return start }
        return iso.date(byAdding: .day, value: 7, to: start) ?? start
    }

    /// Last week's plan when it was prepped from its Friday on, shown from
    /// Monday to Thursday of the week those boxes feed, so Sunday's prep
    /// reads as this week's rather than as lost. From Friday the week is
    /// free to plan the next weekend's prep.
    static func weekendPrep(feeding now: Date, in plans: [PrepWeek], calendar: Calendar) -> PrepWeek? {
        let iso = isoCalendar(calendar)
        let start = weekStart(for: now, calendar: calendar)
        guard let weekend = iso.date(byAdding: .day, value: weekendStartDay, to: start), now < weekend,
              let previousStart = iso.date(byAdding: .day, value: -7, to: start),
              let previousWeekend = iso.date(byAdding: .day, value: weekendStartDay, to: previousStart),
              let previous = savedPlan(startingAt: previousStart, in: plans, calendar: calendar),
              let preppedAt = previous.preppedAt, preppedAt >= previousWeekend else { return nil }
        return previous
    }

    private static func savedPlan(startingAt start: Date, in plans: [PrepWeek], calendar: Calendar) -> PrepWeek? {
        plans.first { isWeek($0.weekStart, startingAt: start, calendar: calendar) }
    }

    /// Whether a saved `weekStart` (Monday 00:00 in the zone it was saved
    /// in) is the week starting at `start` here. Its Monday noon stays on
    /// that Monday after a time-zone change, where the midnight may not.
    static func isWeek(_ saved: Date, startingAt start: Date, calendar: Calendar) -> Bool {
        weekStart(for: saved.addingTimeInterval(12 * 60 * 60), calendar: calendar) == start
    }

    static let varietyWeeks = 2
    static let keptWeeks = 8

    /// Recipes planned in the `varietyWeeks` weeks before the one holding `now`.
    static func recentRecipeIDs(in plans: [PrepWeek], before now: Date, calendar: Calendar) -> Set<String> {
        let start = weekStart(for: now, calendar: calendar)
        guard let earliest = calendar.date(byAdding: .day, value: -7 * varietyWeeks, to: start) else { return [] }
        return Set(plans.filter { $0.weekStart >= earliest && $0.weekStart < start }.flatMap(\.recipeIDs))
    }

    /// Drops plans older than `keptWeeks`: they only ever feed variety.
    static func pruned(_ plans: [PrepWeek], now: Date, calendar: Calendar) -> [PrepWeek] {
        let start = weekStart(for: now, calendar: calendar)
        guard let earliest = calendar.date(byAdding: .day, value: -7 * keptWeeks, to: start) else { return plans }
        return plans.filter { $0.weekStart >= earliest }
    }

    /// Last week's dishes at last week's servings, to plan again in one
    /// tap: "last week" is the ISO week before the one holding `now`.
    /// Dishes no longer in `recipes` are left out. Nil when there is
    /// nothing to offer: this week is already prepped (or shows last
    /// weekend's prep), its shopping or prep has started, last week had
    /// no plan or none of its dishes are left, or this week already holds
    /// the same dishes. Sits beside the
    /// suggestion, which keeps steering away from repeats.
    static func lastWeekDishes(
        for now: Date,
        in plans: [PrepWeek],
        recipes: [String: LibraryRecipe],
        limit: Int = dishRange.upperBound,
        calendar: Calendar
    ) -> [PrepDish]? {
        let current = plan(for: now, in: plans, calendar: calendar)
        let start = weekStart(for: now, calendar: calendar)
        guard current.preppedAt == nil, current.bought.isEmpty, current.doneTasks.isEmpty,
              let previousStart = isoCalendar(calendar).date(byAdding: .day, value: -7, to: start),
              let previous = savedPlan(startingAt: previousStart, in: plans, calendar: calendar)
        else { return nil }
        let dishes = previous.dishes
            .filter { recipes[$0.recipeID] != nil }
            .prefix(max(0, limit))
            .map { dish -> PrepDish in
                let servings = min(servingRange.upperBound, max(servingRange.lowerBound, dish.servings))
                return PrepDish(recipeID: dish.recipeID, servings: servings)
            }
        guard !dishes.isEmpty, Set(dishes) != Set(current.dishes) else { return nil }
        return dishes
    }

    // MARK: - Suggestion

    /// Where a dish's protein comes from, so a week doesn't get two
    /// chicken boxes.
    enum ProteinSource: String, Sendable {
        case chicken, turkey, beef, pork, lamb, fish, legumes, soy, egg, cheese
    }

    private static let proteinSources: [String: ProteinSource] = [
        "chicken breast": .chicken, "chicken thigh": .chicken, "chicken mince": .chicken,
        "turkey mince": .turkey, "turkey breast": .turkey,
        "minced beef": .beef, "beef chuck": .beef, "beef": .beef,
        "pork tenderloin": .pork, "ham": .pork, "pork chop": .pork, "pork loin": .pork,
        "smoked pork loin": .pork, "bacon": .pork,
        "lamb mince": .lamb,
        "salmon": .fish, "cod": .fish, "pollock": .fish, "tuna": .fish, "shrimp": .fish,
        "smoked salmon": .fish, "sardine": .fish, "mackerel in tomato sauce": .fish, "pickled herring": .fish,
        "black bean": .legumes, "chickpea": .legumes, "green lentil": .legumes, "lentil": .legumes,
        "white bean": .legumes, "kidney bean": .legumes, "yellow pea": .legumes,
        "tofu": .soy, "tempeh": .soy, "soy mince": .soy, "edamame": .soy,
        "egg": .egg,
        "halloumi": .cheese, "cottage cheese": .cheese, "quark": .cheese,
    ]

    /// The first protein in the ingredient list; recipes list their main
    /// ingredient first.
    static func mainProtein(of recipe: LibraryRecipe) -> ProteinSource? {
        recipe.ingredients.lazy.compactMap { proteinSources[$0.pantryKey] }.first
    }

    /// Lunch and dinner boxes. Breakfast prep (overnight oats) isn't one
    /// of the week's main dishes.
    static func candidates(_ recipes: [LibraryRecipe]) -> [LibraryRecipe] {
        recipes.filter(isCandidate)
    }

    /// A lunch or dinner prep dish: breakfast prep (overnight oats, egg
    /// muffins) never takes one of the week's main boxes.
    static func isCandidate(_ recipe: LibraryRecipe) -> Bool {
        recipe.mealPrep && (recipe.category == .lunch || recipe.category == .dinner)
    }

    /// A box planned in the last two weeks scores this much lower.
    static let repeatPenalty = 30.0

    /// Meal-prep recipes, best first: the library's ranking (favourites,
    /// protein density, the pantry, meals eaten lately) without its
    /// time-of-day nudge — a box gets eaten at any meal — and lower for
    /// boxes planned in the last two weeks.
    static func ranked(
        _ recipes: [LibraryRecipe],
        context: RecipeLibraryEngine.Context,
        recentRecipeIDs: Set<String>
    ) -> [LibraryRecipe] {
        let slot = MealCategory.auto(for: context.now, calendar: context.calendar)
        return candidates(recipes)
            .map { recipe -> (recipe: LibraryRecipe, score: Double) in
                var score = RecipeLibraryEngine.recommendation(for: recipe, context: context).score
                if recipe.category == slot { score -= RecipeLibraryEngine.timeOfDayBonus }
                if recentRecipeIDs.contains(recipe.id) { score -= repeatPenalty }
                return (recipe, score)
            }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.recipe.id < $1.recipe.id }
            .map { $0.recipe }
    }

    /// The week's `count` dishes: the best-ranked recipe, then the best
    /// ones each built on a protein not picked yet. Each at the servings
    /// it is written for.
    static func suggestWeek(from ranked: [LibraryRecipe], count: Int = defaultDishesPerWeek) -> [PrepDish] {
        var picked: [LibraryRecipe] = []
        for recipe in ranked where picked.count < count {
            let protein = mainProtein(of: recipe)
            let clashes = picked.contains { protein != nil && mainProtein(of: $0) == protein }
            if !clashes { picked.append(recipe) }
        }
        // A library too small to vary still fills the week.
        for recipe in ranked where picked.count < count && !picked.contains(recipe) {
            picked.append(recipe)
        }
        return picked.map { PrepDish(recipeID: $0.id, servings: $0.servings) }
    }

    // MARK: - Shopping list

    /// Where an ingredient is kept in the shop, which sets how long the
    /// fridge expects it to keep (`FridgeEngine.defaultShelfDays`). The
    /// shopping list files by the finer `ShoppingListEngine.Aisle`.
    enum ShoppingSection: Int, CaseIterable, Sendable {
        case produce, meatAndFish, dairy, frozen, pantry
    }

    private static let sectionKeys: [ShoppingSection: Set<String>] = [
        .produce: [
            "apple", "asparagus", "avocado", "banana", "beetroot", "bell pepper", "blueberry", "broccoli",
            "butternut squash", "cabbage", "carrot", "cauliflower", "cucumber", "eggplant", "garlic", "ginger",
            "green bean", "kale", "leek", "lemon", "lettuce", "lime", "mango", "mushroom", "onion", "orange",
            "parsnip", "pear", "potato", "raspberry", "spinach", "strawberry", "sugar snap pea", "sweet potato",
            "tomato", "zucchini", "chanterelle", "dill", "parsley",
        ],
        .meatAndFish: [
            "beef", "beef chuck", "chicken breast", "chicken thigh", "cod", "ham", "lamb mince", "minced beef",
            "pollock", "pork tenderloin", "salmon", "shrimp", "smoked salmon", "turkey breast", "turkey mince",
            "bacon", "pork chop", "pork loin", "smoked pork loin",
        ],
        .dairy: [
            "cheese", "cottage cheese", "creme fraiche", "egg", "feta", "halloumi", "milk", "oat drink", "parmesan",
            "quark", "skyr", "soy yogurt", "yogurt", "tofu", "tempeh", "soy mince", "hummus", "pesto",
            "pickled herring", "butter", "cooking cream", "cream", "full-fat cheese", "full-fat creme fraiche",
            "greek yogurt", "gorgonzola", "mozzarella", "sour cream",
        ],
        .frozen: ["frozen berries", "green pea", "edamame"],
    ]

    static func section(for pantryKey: String) -> ShoppingSection {
        sectionKeys.first { $0.value.contains(pantryKey) }?.key ?? .pantry
    }

    struct ShoppingItem: Hashable, Identifiable, Sendable {
        let pantryKey: String
        let name: String
        let nameSV: String
        /// The whole week's amount.
        let grams: Double

        var id: String { pantryKey }

        func displayName(locale: Locale) -> String {
            LibraryRecipe.isSwedish(locale) ? nameSV : name
        }
    }

    /// Every ingredient of the week once: grams summed across the dishes at
    /// their servings and merged on the pantry key. In recipe order, the
    /// week's first dish first.
    static func shoppingList(for dishes: [PrepDish], recipes: [String: LibraryRecipe]) -> [ShoppingItem] {
        var order: [String] = []
        var first: [String: LibraryRecipe.Ingredient] = [:]
        var grams: [String: Double] = [:]
        for dish in dishes {
            guard let recipe = recipes[dish.recipeID] else { continue }
            for ingredient in recipe.ingredients {
                let key = ingredient.pantryKey
                if first[key] == nil {
                    first[key] = ingredient
                    order.append(key)
                }
                grams[key, default: 0] += RecipeLibraryEngine.grams(ingredient, servings: dish.servings)
            }
        }
        return order.compactMap { key -> ShoppingItem? in
            guard let ingredient = first[key] else { return nil }
            return ShoppingItem(
                pantryKey: key,
                name: ingredient.name,
                nameSV: ingredient.nameSV,
                grams: grams[key] ?? 0
            )
        }
    }

    // MARK: - Prep day

    struct PrepTask: Hashable, Identifiable, Sendable {
        enum Phase: Int, CaseIterable, Sendable {
            /// What takes longest: the oven, the pot of rice, the stew.
            case start
            case cook
            case pack
        }

        enum Kind: Hashable, Sendable {
            /// The recipe's own step at this index.
            case step(Int)
            /// Divide the dish into this many boxes.
            case portion(boxes: Int)
            /// Cool everything before the lids go on.
            case cool
        }

        let recipeID: String?
        let kind: Kind
        let phase: Phase

        var id: String {
            switch kind {
            case .step(let index): "\(recipeID ?? "")#step\(index)"
            case .portion:         "\(recipeID ?? "")#portion"
            case .cool:            "cool"
            }
        }
    }

    private static let longCookWords = [
        "simmer", "bake", "roast", "boil", "oven", "°c", "hour",
        "cook the rice", "cook the quinoa", "cook the bulgur", "cook the pasta", "cook the barley",
    ]
    private static let packWords = ["box", "pack", "divide"]

    /// A step that needs the oven or a pot on for a while.
    static func isLongCook(_ step: String) -> Bool {
        let text = step.lowercased()
        return longCookWords.contains { text.contains($0) }
    }

    static func isPackStep(_ step: String) -> Bool {
        let text = step.lowercased()
        return packWords.contains { text.contains($0) }
    }

    /// Prep day in order. The longest recipe goes first. A recipe that
    /// opens with something slow (rice, the oven, a stew) gets that step
    /// started before anything else; the rest of each recipe follows in its
    /// own order, and packing comes last, then cooling.
    ///
    /// Steps are matched in English, which every recipe carries; the view
    /// shows them in the user's language by index.
    static func prepTasks(for dishes: [PrepDish], recipes: [String: LibraryRecipe]) -> [PrepTask] {
        let planned = dishes
            .compactMap { dish in recipes[dish.recipeID].map { (recipe: $0, servings: dish.servings) } }
            .sorted { $0.recipe.minutes != $1.recipe.minutes ? $0.recipe.minutes > $1.recipe.minutes : $0.recipe.id < $1.recipe.id }
        guard !planned.isEmpty else { return [] }

        var start: [PrepTask] = []
        var cook: [PrepTask] = []
        var pack: [PrepTask] = []
        for (recipe, servings) in planned {
            var indices = Array(recipe.steps.indices)
            let packIndex = indices.last.flatMap { isPackStep(recipe.steps[$0]) ? $0 : nil }
            if packIndex != nil { indices.removeLast() }
            if let first = indices.first, isLongCook(recipe.steps[first]) {
                start.append(PrepTask(recipeID: recipe.id, kind: .step(first), phase: .start))
                indices.removeFirst()
            }
            cook += indices.map { PrepTask(recipeID: recipe.id, kind: .step($0), phase: .cook) }
            if let packIndex {
                pack.append(PrepTask(recipeID: recipe.id, kind: .step(packIndex), phase: .pack))
            }
            pack.append(PrepTask(recipeID: recipe.id, kind: .portion(boxes: servings), phase: .pack))
        }
        pack.append(PrepTask(recipeID: nil, kind: .cool, phase: .pack))
        return start + cook + pack
    }

    // MARK: - Boxes

    /// Months a box keeps in the freezer.
    static let freezerMonths = 3
    /// For a recipe that doesn't say how long it keeps.
    static let defaultFridgeDays = 3

    /// Settings switch for offering to box a recipe's leftovers after a
    /// serving is logged; on by default. Device-local.
    static let leftoverOfferKey = "atlas.leftoverBoxes.offer"

    /// Servings left to box after eating `eaten` of `cooked`, capped to
    /// what prep allows; nil when nothing is left.
    static func leftoverServings(cooked: Int, eaten: Int = 1) -> Int? {
        let left = min(cooked, servingRange.upperBound) - eaten
        return left >= servingRange.lowerBound ? left : nil
    }

    /// The boxes prep day makes: one batch per dish, a box per serving.
    static func boxes(for dishes: [PrepDish], cookedAt: Date) -> [PrepBoxBatch] {
        dishes.filter { $0.servings > 0 }.map {
            PrepBoxBatch(id: UUID(), recipeID: $0.recipeID, cookedAt: cookedAt, frozenAt: nil, count: $0.servings)
        }
    }

    /// Start of the last day the batch should be eaten: cooked day plus the
    /// recipe's fridge days, or three months from the day it was frozen.
    static func eatBy(_ batch: PrepBoxBatch, fridgeDays: Int?, calendar: Calendar) -> Date {
        if let frozenAt = batch.frozenAt {
            let day = calendar.startOfDay(for: frozenAt)
            return calendar.date(byAdding: .month, value: freezerMonths, to: day) ?? day
        }
        let day = calendar.startOfDay(for: batch.cookedAt)
        return calendar.date(byAdding: .day, value: fridgeDays ?? defaultFridgeDays, to: day) ?? day
    }

    enum Freshness: Hashable, Sendable {
        case fresh
        /// Eat today or tomorrow.
        case soon
        case expired
    }

    static func freshness(eatBy: Date, now: Date, calendar: Calendar) -> Freshness {
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: today, to: eatBy).day ?? 0
        if days < 0 { return .expired }
        return days <= 1 ? .soon : .fresh
    }

    /// The box to eat from `fresh` (soonest eat-by first) under last
    /// night's close: the one it picked while still good, else the
    /// soonest. A close that chose "No box" offers none.
    static func boxToEat(from fresh: [PrepBoxBatch], plan: EveningClose?) -> PrepBoxBatch? {
        guard let plan else { return fresh.first }
        guard let planned = plan.boxBatchID else { return nil }
        return fresh.first { $0.id == planned } ?? fresh.first
    }

    /// Hour from which today's lunch is taken as eaten.
    static let lunchOverHour = 14

    /// Lunches of the `days` days from `now`'s that a fridge box can be:
    /// each day takes the box going off soonest that is still good on it.
    /// With a `schedule` only shift days take a box; today's lunch counts
    /// until `lunchOverHour`. Frozen boxes wait for a later week and
    /// aren't counted.
    static func lunchesCovered(
        by batches: [PrepBoxBatch],
        recipes: [String: LibraryRecipe],
        days: Int,
        schedule: WorkSchedule?,
        now: Date,
        calendar: Calendar
    ) -> Int {
        let eatBys = batches
            .filter { !$0.isFrozen }
            .flatMap { batch in
                Array(
                    repeating: eatBy(batch, fridgeDays: recipes[batch.recipeID]?.fridgeDays, calendar: calendar),
                    count: max(0, batch.count)
                )
            }
            .sorted()
        let today = calendar.startOfDay(for: now)
        let firstDay = calendar.component(.hour, from: now) >= lunchOverHour ? 1 : 0
        var next = 0
        var covered = 0
        for offset in firstDay..<max(firstDay, days) {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  schedule.map({ $0.shift(on: day, calendar: calendar) != nil }) ?? true
            else { continue }
            while next < eatBys.count, eatBys[next] < day { next += 1 }
            guard next < eatBys.count else { break }
            covered += 1
            next += 1
        }
        return covered
    }

    /// One box fewer; the batch goes when it is empty.
    static func removingOne(from batches: [PrepBoxBatch], id: UUID) -> [PrepBoxBatch] {
        batches.compactMap { batch -> PrepBoxBatch? in
            guard batch.id == id else { return batch }
            guard batch.count > 1 else { return nil }
            var rest = batch
            rest.count -= 1
            return rest
        }
    }

    /// Puts back one box taken from `box`'s batch, bringing the batch back
    /// when its last box was the one taken.
    static func returningOne(_ box: PrepBoxBatch, to batches: [PrepBoxBatch]) -> [PrepBoxBatch] {
        var result = batches
        if let index = result.firstIndex(where: { $0.id == box.id }) {
            result[index].count += 1
        } else {
            var restored = box
            restored.count = 1
            result.append(restored)
        }
        return result
    }

    /// Moves one box of a fridge batch into the freezer, joining the frozen
    /// boxes from the same cook when there are any.
    static func freezingOne(from batches: [PrepBoxBatch], id: UUID, at now: Date) -> [PrepBoxBatch] {
        guard let batch = batches.first(where: { $0.id == id }), !batch.isFrozen else { return batches }
        var result = removingOne(from: batches, id: id)
        if let index = result.firstIndex(where: {
            $0.isFrozen && $0.recipeID == batch.recipeID && $0.cookedAt == batch.cookedAt
        }) {
            result[index].count += 1
        } else {
            result.append(PrepBoxBatch(id: UUID(), recipeID: batch.recipeID, cookedAt: batch.cookedAt, frozenAt: now, count: 1))
        }
        return result
    }

    /// Takes back `freezingOne` on `box`'s fridge batch: one box leaves the
    /// frozen batch from the same cook and rejoins the fridge batch.
    static func unfreezingOne(_ box: PrepBoxBatch, from batches: [PrepBoxBatch]) -> [PrepBoxBatch] {
        guard !box.isFrozen, let frozen = batches.first(where: {
            $0.isFrozen && $0.recipeID == box.recipeID && $0.cookedAt == box.cookedAt
        }) else { return batches }
        return returningOne(box, to: removingOne(from: batches, id: frozen.id))
    }

    /// Fridge boxes before frozen ones, each soonest-to-expire first.
    static func sorted(
        _ batches: [PrepBoxBatch],
        recipes: [String: LibraryRecipe],
        calendar: Calendar
    ) -> [PrepBoxBatch] {
        batches.sorted { lhs, rhs in
            if lhs.isFrozen != rhs.isFrozen { return !lhs.isFrozen }
            let left = eatBy(lhs, fridgeDays: recipes[lhs.recipeID]?.fridgeDays, calendar: calendar)
            let right = eatBy(rhs, fridgeDays: recipes[rhs.recipeID]?.fridgeDays, calendar: calendar)
            return left != right ? left < right : lhs.recipeID < rhs.recipeID
        }
    }

    /// Days past eat-by an expired batch stays on screen to be thrown out.
    static let expiredGraceDays = 7

    static func pruned(
        _ batches: [PrepBoxBatch],
        recipes: [String: LibraryRecipe],
        now: Date,
        calendar: Calendar
    ) -> [PrepBoxBatch] {
        let today = calendar.startOfDay(for: now)
        guard let cutoff = calendar.date(byAdding: .day, value: -expiredGraceDays, to: today) else { return batches }
        return batches.filter {
            $0.count >= 1 && eatBy($0, fridgeDays: recipes[$0.recipeID]?.fridgeDays, calendar: calendar) >= cutoff
        }
    }

    // MARK: - Reminder

    static let reminderHour = 18
    static let morningHour = 8

    /// Whether a delivered "eat by" reminder has had its day. The evening
    /// one rings the day before the eat-by day and the morning fallback
    /// rings on it, so it is stale once that eat-by day ends.
    static func isDeliveredReminderStale(deliveredAt: Date, now: Date, calendar: Calendar) -> Bool {
        let deliveredDay = calendar.startOfDay(for: deliveredAt)
        let ringsDayBefore = calendar.component(.hour, from: deliveredAt) >= reminderHour
        guard let eatByDay = calendar.date(byAdding: .day, value: ringsDayBefore ? 1 : 0, to: deliveredDay) else { return false }
        return calendar.startOfDay(for: now) > eatByDay
    }

    /// The evening before the soonest fridge eat-by still ahead, or that
    /// morning when the evening is gone, with the batches due that day.
    /// Frozen boxes don't need one.
    static func nextReminder(
        for batches: [PrepBoxBatch],
        recipes: [String: LibraryRecipe],
        now: Date,
        calendar: Calendar
    ) -> (fireDate: Date, eatBy: Date, recipeIDs: [String])? {
        let due = Dictionary(grouping: batches.filter { !$0.isFrozen }) {
            eatBy($0, fridgeDays: recipes[$0.recipeID]?.fridgeDays, calendar: calendar)
        }
        for day in due.keys.sorted() {
            guard let fireDate = reminderDate(for: day, now: now, calendar: calendar) else { continue }
            var seen: Set<String> = []
            let ids = (due[day] ?? []).map(\.recipeID).sorted().filter { seen.insert($0).inserted }
            return (fireDate, day, ids)
        }
        return nil
    }

    private static func reminderDate(for day: Date, now: Date, calendar: Calendar) -> Date? {
        if let dayBefore = calendar.date(byAdding: .day, value: -1, to: day),
           let evening = calendar.date(bySettingHour: reminderHour, minute: 0, second: 0, of: dayBefore),
           evening > now {
            return evening
        }
        if let morning = calendar.date(bySettingHour: morningHour, minute: 0, second: 0, of: day), morning > now {
            return morning
        }
        return nil
    }
}
