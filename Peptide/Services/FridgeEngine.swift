import Foundation

/// The fridge's rules: how fresh each item is, what it counts as in the
/// recipe library, which recipes it can make, and when to remind.
///
/// Pure: the clock, the calendar and the recipes are passed in.
enum FridgeEngine {

    // MARK: - Freshness

    enum Freshness: Equatable, Sendable {
        case expired(daysAgo: Int)
        case today
        case soon(daysLeft: Int)
        case fresh(daysLeft: Int)
        case unknown

        var isExpired: Bool {
            if case .expired = self { return true }
            return false
        }

        /// Expired, today or soon: what the "Use soon" section holds.
        var needsUse: Bool {
            switch self {
            case .expired, .today, .soon: true
            case .fresh, .unknown: false
            }
        }
    }

    /// Days left at or under which an item counts as "use soon".
    static let soonDays = 2

    /// How long "Still good" keeps something past its date: long enough
    /// to cook it, short enough that it comes up again.
    static let stillGoodDays = 3

    static func freshness(_ expiresOn: Date?, now: Date, calendar: Calendar) -> Freshness {
        guard let expiresOn else { return .unknown }
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: expiresOn)
        ).day ?? 0
        switch days {
        case ..<0: return .expired(daysAgo: -days)
        case 0: return .today
        case 1...soonDays: return .soon(daysLeft: days)
        default: return .fresh(daysLeft: days)
        }
    }

    /// The use-by day `shelfDays` after `day`, at its start.
    static func expiry(from day: Date, shelfDays: Int?, calendar: Calendar) -> Date? {
        guard let shelfDays else { return nil }
        return calendar.date(byAdding: .day, value: shelfDays, to: calendar.startOfDay(for: day))
    }

    /// How a use-by day is stored: its noon, so the same calendar day is
    /// read back after a time-zone change of up to eleven hours either way.
    /// Compare stored days with `calendar.startOfDay(for:)`.
    static func storedDay(_ day: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: calendar.startOfDay(for: day)) ?? day
    }

    /// A use-by day saved before days were stored at noon: the midnight it
    /// was saved at, possibly read in another zone, moved to its day's noon.
    static func migratedDay(_ midnight: Date, calendar: Calendar) -> Date {
        storedDay(midnight.addingTimeInterval(12 * 60 * 60), calendar: calendar)
    }

    /// The use-by day once an item goes in the freezer: as long as the
    /// product kept frozen last time, else the freezer default. Something
    /// already past its use-by keeps its date, since freezing it now doesn't
    /// make it safe again.
    static func freezerExpiry(from expiresOn: Date?, product: FridgeProduct?, now: Date, calendar: Calendar) -> Date? {
        if case .expired = freshness(expiresOn, now: now, calendar: calendar) { return expiresOn }
        let days = product?.shelfLife(in: .freezer) ?? defaultShelfDays(place: .freezer, pantryKey: nil)
        return expiry(from: now, shelfDays: days, calendar: calendar)
    }

    /// The use-by day of a saved item moved to `place` in the editor, until
    /// the user sets one: into the freezer it gets its freezer date; out
    /// of the freezer (thawing) it gets a fresh one for the new place;
    /// back to where it was, its own date again.
    static func movedExpiry(
        of item: FridgeItem,
        to place: FridgePlace,
        product: FridgeProduct?,
        pantryKey: String?,
        now: Date,
        calendar: Calendar
    ) -> Date? {
        if place == .freezer, item.place != .freezer {
            return freezerExpiry(from: item.expiresOn, product: product, now: now, calendar: calendar)
        }
        if item.place == .freezer, place != .freezer {
            let days = product?.shelfLife(in: place) ?? defaultShelfDays(place: place, pantryKey: pantryKey)
            return expiry(from: now, shelfDays: days, calendar: calendar)
        }
        return item.expiresOn
    }

    /// A cautious guess for a product with no printed date: fresh meat
    /// and fish keep a few days, dairy about a week, the freezer months.
    /// Cupboard goods and anything unrecognised get no date rather than
    /// an invented one.
    static func defaultShelfDays(place: FridgePlace, pantryKey: String?) -> Int? {
        switch place {
        case .freezer: return 90
        case .pantry: return nil
        case .fridge:
            guard let pantryKey else { return nil }
            if let days = longKeepers[pantryKey] { return days }
            switch WeeklyPrepEngine.section(for: pantryKey) {
            case .meatAndFish: return 3
            case .dairy: return 10
            case .produce: return 6
            case .frozen: return 2
            case .pantry: return 21
            }
        }
    }

    /// Fridge foods that keep far longer than their aisle's guess: roots,
    /// alliums, citrus and hard cheese go weeks, not the six days of soft
    /// produce, and an onion flagged "expired" after a week teaches the
    /// user to ignore the fridge's dates.
    static let longKeepers: [String: Int] = [
        "onion": 30, "garlic": 30, "potato": 30, "apple": 30, "butter": 30, "parmesan": 30,
        "carrot": 21, "beetroot": 21, "parsnip": 21, "cabbage": 21, "ginger": 21,
        "lemon": 21, "lime": 21, "orange": 21, "olive": 21, "cheese": 21,
    ]

    // MARK: - Recipe keys

    /// The recipe ingredient a product name counts as, or nil when nothing
    /// fits. A whole word scores highest; a Swedish compound sharing its
    /// head or its start ("mellanmjölk" ~ "mjölk", "vitlök" over "lök")
    /// counts for less.
    static func pantryKey(for name: String, ingredients: [LibraryRecipe.Ingredient]) -> String? {
        let nameWords = RecipeLibraryEngine.words(name)
        guard !nameWords.isEmpty else { return nil }
        let keys = Set(ingredients.map(\.pantryKey))
        if let key = nameWords.lazy.compactMap({ synonyms[$0] }).first(where: keys.contains) { return key }
        var best: (key: String, score: Int)?
        var seen: Set<String> = []
        for ingredient in ingredients where seen.insert(ingredient.pantryKey).inserted {
            let ingredientWords = RecipeLibraryEngine.words("\(ingredient.pantryKey) \(ingredient.name) \(ingredient.nameSV)")
            let score = nameWords.map { word in ingredientWords.map { matchScore(word, $0) }.max() ?? 0 }.reduce(0, +)
            if score > (best?.score ?? 0) { best = (ingredient.pantryKey, score) }
        }
        return best?.key
    }

    /// Everyday Swedish buys that share neither a head nor a start with
    /// the recipe's own word ("köttfärs" vs "nötfärs"), so scoring alone
    /// would miss them or tie them with every other mince.
    private static let synonyms: [String: String] = [
        "köttfärs": "minced beef", "blandfärs": "minced beef", "nötfärs": "minced beef",
        "kycklingfilé": "chicken breast", "kycklingbröst": "chicken breast",
        "kycklinglårfilé": "chicken thigh", "kycklinglår": "chicken thigh",
    ]

    private static func matchScore(_ lhs: String, _ rhs: String) -> Int {
        if lhs == rhs { return 3 }
        let (short, long) = lhs.count <= rhs.count ? (lhs, rhs) : (rhs, lhs)
        if long.hasSuffix(short) { return 2 }
        if long.hasPrefix(short) { return 1 }
        return 0
    }

    /// Keys of everything at home, not past its date and not nearly used
    /// up: the last bit of milk shouldn't keep it off the shopping list.
    static func pantryKeys(items: [FridgeItem], products: [UUID: FridgeProduct], now: Date, calendar: Calendar) -> Set<String> {
        Set(items.compactMap { item -> String? in
            if case .expired = freshness(item.expiresOn, now: now, calendar: calendar) { return nil }
            guard let product = products[item.productID] else { return nil }
            if let package = FridgeAmountEngine.package(product.amount),
               FridgeAmountEngine.isNearlyEmpty(item, package: package) { return nil }
            return product.pantryKey
        })
    }

    /// How much is at home of each recipe key, in grams and millilitres,
    /// from what is not past its date and whose amount reads as a weight
    /// or volume ("500 g", "1 l"). Pieces aren't counted: a pack of six
    /// says nothing about how many portions a meal plan means.
    static func heldAmounts(
        items: [FridgeItem],
        products: [UUID: FridgeProduct],
        now: Date,
        calendar: Calendar
    ) -> [String: ShoppingQuantity] {
        items.reduce(into: [:]) { held, item in
            guard !freshness(item.expiresOn, now: now, calendar: calendar).isExpired,
                  let product = products[item.productID], let key = product.pantryKey,
                  let package = FridgeAmountEngine.package(product.amount), package.unit != .piece
            else { return }
            let left = FridgeAmountEngine.left(item, package: package)
            held[key, default: ShoppingQuantity()] += package.unit == .gram
                ? ShoppingQuantity(grams: left)
                : ShoppingQuantity(millilitres: left)
        }
    }

    /// Keys of what should be eaten within `soonDays`.
    /// Frozen food isn't going off, and the last bit of a package is
    /// already missing at home, so neither is something to rescue.
    static func expiringKeys(items: [FridgeItem], products: [UUID: FridgeProduct], now: Date, calendar: Calendar) -> Set<String> {
        Set(items.compactMap { item -> String? in
            guard item.place != .freezer, let product = products[item.productID] else { return nil }
            switch freshness(item.expiresOn, now: now, calendar: calendar) {
            case .today, .soon: break
            default: return nil
            }
            if let package = FridgeAmountEngine.package(product.amount),
               FridgeAmountEngine.isNearlyEmpty(item, package: package) { return nil }
            return product.pantryKey
        })
    }

    /// The fridge or cupboard item to eat first: going off today or in
    /// the next days, soonest first. Past its date is left out, since
    /// that is for checking, not for a meal nudge, and so is the freezer.
    static func useFirstName(items: [FridgeItem], products: [UUID: FridgeProduct], now: Date, calendar: Calendar) -> String? {
        let candidates = items.filter { item in
            guard item.place != .freezer else { return false }
            switch freshness(item.expiresOn, now: now, calendar: calendar) {
            case .today, .soon: return true
            default: return false
            }
        }
        return sorted(candidates, products: products).lazy.compactMap { products[$0.productID]?.name }.first
    }

    // MARK: - Cooking from the fridge

    struct Suggestion: Identifiable, Hashable, Sendable {
        let recipe: LibraryRecipe
        let have: Int
        let total: Int
        /// Ingredients to buy to complete it, in recipe order.
        let missing: [LibraryRecipe.Ingredient]
        /// It uses something that should be eaten soon.
        let rescuesExpiring: Bool

        var id: String { recipe.id }
    }

    /// Share of a recipe that must already be at home to be suggested,
    /// unless it saves something about to go off.
    static let suggestionThreshold = 0.5

    /// Recipes that cook from the fridge: ones saving food about to go off
    /// first, then the most complete. `fridgeKeys` must contribute, or a
    /// recipe made only of cupboard ticks would be "from your fridge".
    static func suggestions(
        recipes: [LibraryRecipe],
        have: Set<String>,
        fridgeKeys: Set<String>,
        expiringKeys: Set<String>,
        limit: Int = 6
    ) -> [Suggestion] {
        guard !fridgeKeys.isEmpty else { return [] }
        let candidates = recipes.compactMap { recipe -> Suggestion? in
            let keys = recipe.pantryKeys
            guard !keys.isEmpty, keys.contains(where: fridgeKeys.contains) else { return nil }
            let haveCount = keys.filter(have.contains).count
            let rescues = keys.contains(where: expiringKeys.contains)
            guard rescues || Double(haveCount) / Double(keys.count) >= suggestionThreshold else { return nil }
            var seen: Set<String> = []
            let missing = recipe.ingredients.filter { !have.contains($0.pantryKey) && seen.insert($0.pantryKey).inserted }
            return Suggestion(recipe: recipe, have: haveCount, total: keys.count, missing: missing, rescuesExpiring: rescues)
        }
        return Array(candidates.sorted(by: ranksBefore).prefix(limit))
    }

    private static func ranksBefore(_ lhs: Suggestion, _ rhs: Suggestion) -> Bool {
        if lhs.rescuesExpiring != rhs.rescuesExpiring { return lhs.rescuesExpiring }
        if lhs.missing.count != rhs.missing.count { return lhs.missing.count < rhs.missing.count }
        if lhs.have != rhs.have { return lhs.have > rhs.have }
        return lhs.recipe.id < rhs.recipe.id
    }

    // MARK: - Listing

    /// Soonest use-by first; undated items last, by name.
    static func sorted(_ items: [FridgeItem], products: [UUID: FridgeProduct]) -> [FridgeItem] {
        items.sorted { lhs, rhs in
            switch (lhs.expiresOn, rhs.expiresOn) {
            case let (l?, r?) where l != r: return l < r
            case (.some, nil): return true
            case (nil, .some): return false
            default:
                let lName = products[lhs.productID]?.name ?? ""
                let rName = products[rhs.productID]?.name ?? ""
                return lName.localizedCaseInsensitiveCompare(rName) == .orderedAscending
            }
        }
    }

    /// Saved products matching every typed word in name, brand or barcode;
    /// the most recently bought first, ignoring case and accents as recipe
    /// search does. An empty query lists them all.
    static func search(_ products: [FridgeProduct], query: String) -> [FridgeProduct] {
        let terms = RecipeLibraryEngine.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        return products
            .filter { product in
                let haystack = RecipeLibraryEngine.fold("\(product.name) \(product.brand ?? "") \(product.barcode ?? "")")
                return terms.allSatisfy { haystack.contains($0) }
            }
            .sorted { ($0.lastAddedAt ?? .distantPast) > ($1.lastAddedAt ?? .distantPast) }
    }

    // MARK: - Reminders

    /// Hour of the evening-before reminder, and of the morning-of one used
    /// when the evening has already passed.
    static let eveningHour = 18
    static let morningHour = 8

    struct Reminder: Equatable, Sendable {
        let fireDate: Date
        /// The use-by day; the same day as `fireDate` for a morning-of one.
        let useBy: Date
        let itemIDs: [UUID]
    }

    /// Whether a delivered use-by reminder no longer asks for anything: its
    /// use-by day has passed, or nothing it named is still kept. One from
    /// before the reminder carried its day goes once the day after its
    /// delivery is over.
    static func isDeliveredReminderStale(
        useBy: Date?,
        itemIDs: [String]?,
        deliveredAt: Date,
        items: [FridgeItem],
        now: Date,
        calendar: Calendar
    ) -> Bool {
        let today = calendar.startOfDay(for: now)
        if let useBy {
            if calendar.startOfDay(for: useBy) < today { return true }
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), deliveredAt < yesterday {
            return true
        }
        guard let itemIDs else { return false }
        let kept = Set(items.map(\.id.uuidString))
        return !itemIDs.contains(where: kept.contains)
    }

    /// The next "use by tomorrow" reminder: the evening before the soonest
    /// use-by day still ahead, or that morning when the evening is gone.
    /// Covers every item due that day. The freezer is left out, as it is
    /// from "use first": its dates are months off and nothing there spoils
    /// by tomorrow.
    static func nextReminder(for items: [FridgeItem], now: Date, calendar: Calendar) -> Reminder? {
        let due = Dictionary(grouping: items.filter { $0.expiresOn != nil && $0.place != .freezer }) {
            calendar.startOfDay(for: $0.expiresOn ?? now)
        }
        for day in due.keys.sorted() {
            guard let fireDate = fireDate(for: day, now: now, calendar: calendar) else { continue }
            return Reminder(fireDate: fireDate, useBy: day, itemIDs: (due[day] ?? []).map(\.id))
        }
        return nil
    }

    /// A recipe for the reminder: the most complete one that uses what is
    /// due, so the notification says what to make, not only what spoils.
    static func reminderRecipe(
        for reminder: Reminder,
        items: [FridgeItem],
        products: [UUID: FridgeProduct],
        recipes: [LibraryRecipe],
        now: Date,
        calendar: Calendar
    ) -> LibraryRecipe? {
        let dueIDs = Set(reminder.itemIDs)
        let dueKeys = Set(items.filter { dueIDs.contains($0.id) }.compactMap { products[$0.productID]?.pantryKey })
        guard !dueKeys.isEmpty else { return nil }
        let atHome = pantryKeys(items: items, products: products, now: now, calendar: calendar).union(dueKeys)
        return suggestions(recipes: recipes, have: atHome, fridgeKeys: atHome, expiringKeys: dueKeys, limit: 1)
            .first { $0.rescuesExpiring }?.recipe
    }

    private static func fireDate(for day: Date, now: Date, calendar: Calendar) -> Date? {
        if let dayBefore = calendar.date(byAdding: .day, value: -1, to: day),
           let evening = calendar.date(bySettingHour: eveningHour, minute: 0, second: 0, of: dayBefore),
           evening > now {
            return evening
        }
        if let morning = calendar.date(bySettingHour: morningHour, minute: 0, second: 0, of: day), morning > now {
            return morning
        }
        return nil
    }
}
