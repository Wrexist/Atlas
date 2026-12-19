import Foundation

/// The one shopping list: entries from every source merged into one row per
/// food, filed under the aisle it sits in and ordered the way a Swedish
/// supermarket (ICA, Coop, Willys, Hemköp) is walked: fruit and veg at the
/// door, bread, meat and fish, dairy along the back wall, dry goods and
/// tins in the middle aisles, and the freezer last, by the tills, so the
/// cold chain is broken for as short a time as possible. Sources are in
/// /mnt/project-files/atlas-inkopslista/research-butiksordning.md.
///
/// Pure and deterministic: the pantry, the prep week and the clock are
/// passed in.
enum ShoppingListEngine {

    // MARK: - Aisles

    enum Aisle: Int, CaseIterable, Identifiable, Hashable, Sendable {
        case produce, bakery, meat, fish, dairy, chilled, dryGoods, cansAndSpices,
             breakfastAndBaking, snacks, drinks, health, household, frozen, other

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .produce:            String(localized: "Fruit & veg", comment: "Shopping list aisle")
            case .bakery:             String(localized: "Bread", comment: "Shopping list aisle")
            case .meat:               String(localized: "Meat & deli", comment: "Shopping list aisle")
            case .fish:               String(localized: "Fish & seafood", comment: "Shopping list aisle")
            case .dairy:              String(localized: "Dairy, cheese & eggs", comment: "Shopping list aisle")
            case .chilled:            String(localized: "Chilled", comment: "Shopping list aisle: hummus, pesto, tofu, fresh pasta")
            case .dryGoods:           String(localized: "Pasta, rice & pulses", comment: "Shopping list aisle")
            case .cansAndSpices:      String(localized: "Tins, sauces & spices", comment: "Shopping list aisle")
            case .breakfastAndBaking: String(localized: "Breakfast & baking", comment: "Shopping list aisle")
            case .snacks:             String(localized: "Nuts & snacks", comment: "Shopping list aisle")
            case .drinks:             String(localized: "Drinks", comment: "Shopping list aisle")
            case .health:             String(localized: "Health & supplements", comment: "Shopping list aisle")
            case .household:          String(localized: "Household", comment: "Shopping list aisle")
            case .frozen:             String(localized: "Frozen food", comment: "Shopping list aisle")
            case .other:              String(localized: "Other", comment: "Shopping list aisle")
            }
        }

        var icon: String {
            switch self {
            case .produce:            "carrot.fill"
            case .bakery:             "oven.fill"
            case .meat:               "frying.pan.fill"
            case .fish:               "fish.fill"
            case .dairy:              "drop.fill"
            case .chilled:            "refrigerator.fill"
            case .dryGoods:           "takeoutbag.and.cup.and.straw.fill"
            case .cansAndSpices:      "cylinder.fill"
            case .breakfastAndBaking: "sunrise.fill"
            case .snacks:             "popcorn.fill"
            case .drinks:             "waterbottle.fill"
            case .health:             "pills.fill"
            case .household:          "sparkles"
            case .frozen:             "snowflake"
            case .other:              "basket.fill"
            }
        }
    }

    /// The aisle whose longest keyword matches the name, or the pantry
    /// key's when the name says nothing. "Fryst"/"frozen" in a name wins
    /// outright: frozen salmon is in the freezer, not the fish counter.
    static func aisle(for name: String, pantryKey: String? = nil) -> Aisle {
        let byName = aisle(matching: name)
        guard byName == .other, let pantryKey else { return byName }
        return aisle(matching: pantryKey)
    }

    private static func aisle(matching name: String) -> Aisle {
        let text = normalizedName(name)
        let words = text.split(whereSeparator: { !$0.isLetter }).map(String.init)
        if frozenMarkers.contains(where: { matches($0, text: text, words: words) }) { return .frozen }
        var best: (aisle: Aisle, length: Int)?
        for (aisle, list) in keywords {
            for keyword in list where keyword.count > (best?.length ?? 0) && matches(keyword, text: text, words: words) {
                best = (aisle, keyword.count)
            }
        }
        return best?.aisle ?? .other
    }

    /// A one-word keyword matches the start or end of any word, so Swedish
    /// compounds land ("kycklingfilé", "jasminris"); a phrase matches as
    /// written.
    private static func matches(_ keyword: String, text: String, words: [String]) -> Bool {
        if keyword.contains(" ") { return text.contains(keyword) }
        return words.contains { $0.hasPrefix(keyword) || $0.hasSuffix(keyword) }
    }

    private static let frozenMarkers = ["fryst", "frysta", "djupfryst", "frozen"]

    private static let keywords: [(Aisle, [String])] = [
        (.produce, [
            "frukt", "fruit", "grönsak", "vegetable", "banan", "banana", "äpple", "apple", "päron", "pear",
            "apelsin", "orange", "citron", "lemon", "lime", "bär", "berry", "berries", "jordgubb", "strawberry",
            "hallon", "raspberry", "blueberry", "druv", "grape", "melon", "mango", "ananas", "pineapple", "kiwi",
            "avokado", "avocado", "persika", "peach", "plommon", "plum", "granatäpple", "tomat", "tomato", "gurk",
            "cucumber", "sallad", "salad", "lettuce", "spenat", "spinach", "ruccola", "rocket", "broccoli", "kål",
            "cabbage", "kale", "cauliflower", "morot", "morötter", "carrot", "lök", "onion", "garlic", "leek",
            "shallot", "potatis", "potato", "sweet potato", "palsternacka", "parsnip", "paprika", "bell pepper",
            "zucchini", "squash", "svamp", "champinjon", "kantarell", "chanterelle", "mushroom", "ingefära",
            "ginger", "persilja", "parsley", "basilika", "basil", "koriander", "cilantro", "dill", "gräslök",
            "örter", "herbs", "majs", "corn", "sparris", "asparagus", "rödbet", "beetroot", "selleri", "celery",
            "aubergine", "eggplant", "fänkål", "fennel", "rädis", "radish", "sockerärt", "sugar snap",
            "haricots verts", "green bean", "grönkål",
        ]),
        (.bakery, [
            "bröd", "bread", "limpa", "fralla", "frallor", "baguette", "bulle", "bullar", "tortilla", "wrap",
            "pitabröd", "pita", "naan", "bagel", "croissant", "knäcke", "crispbread", "surdeg", "sourdough",
            "tunnbröd", "hamburgerbröd",
        ]),
        (.meat, [
            "kött", "meat", "nötkött", "nötfärs", "beef", "färs", "mince", "fläsk", "pork", "skinka", "ham",
            "bacon", "korv", "sausage", "kyckling", "chicken", "kalkon", "turkey", "lamm", "lamb", "biff",
            "steak", "entrecote", "entrecôte", "kotlett", "chop", "pålägg", "salami", "kassler", "högrev",
            "chuck", "tenderloin", "loin", "älg", "hjort", "vilt", "kebab", "pulled pork",
        ]),
        (.fish, [
            "fisk", "fish", "lax", "salmon", "torsk", "cod", "tonfisk", "tuna", "sej", "pollock", "makrill",
            "mackerel", "sill", "herring", "räk", "shrimp", "prawn", "kolja", "haddock", "rödspätta", "plaice",
            "skaldjur", "seafood", "mussl", "mussel", "kräft", "crayfish", "kaviar", "surimi",
        ]),
        (.dairy, [
            "mjölk", "milk", "filmjölk", "fil", "yoghurt", "yogurt", "kvarg", "quark", "keso", "kesella",
            "cottage", "skyr", "ost", "cheese", "mozzarella", "parmesan", "feta", "halloumi", "gorgonzola",
            "ricotta", "mascarpone", "färskost", "cream cheese", "smör", "butter", "bregott", "margarin", "grädde",
            "cream", "gräddfil", "sour cream", "crème fraiche", "creme fraiche", "ägg", "egg", "havredryck",
            "oat drink", "sojadryck", "soy drink", "soy yogurt", "mjölkdryck",
        ]),
        (.chilled, [
            "hummus", "pesto", "tofu", "tempeh", "quorn", "sojafärs", "soy mince", "färdigmat", "ready meal",
            "färsk pasta", "fresh pasta", "gnocchi", "tzatziki", "guacamole", "röra", "pickled herring",
        ]),
        (.dryGoods, [
            "pasta", "spaghetti", "penne", "makaroner", "lasagneplattor", "nudl", "noodle", "ris", "rice",
            "bulgur", "couscous", "quinoa", "gryn", "matvete", "linser", "lentil", "bönor", "beans", "kikärt",
            "chickpea", "potatismos",
        ]),
        (.cansAndSpices, [
            "konserv", "canned", "tinned", "krossade tomater", "chopped tomatoes", "crushed tomatoes", "passata", "tomatpuré", "buljong", "fond", "stock", "krydd",
            "spice", "salt", "peppar", "olja", "oil", "vinäger", "vinegar", "soja", "soy sauce", "sås", "sauce",
            "ketchup", "senap", "mustard", "majonnäs", "mayo", "kokosmjölk", "coconut milk", "curry",
            "paprikapulver", "kanel", "cinnamon", "oregano", "timjan", "thyme", "tacokrydda", "oliver", "olive",
            "kapris", "capers", "honung", "honey", "sylt", "jam", "sirap", "syrup",
        ]),
        (.breakfastAndBaking, [
            "havregryn", "oats", "oat", "müsli", "muesli", "granola", "flingor", "cereal", "cornflakes", "mjöl",
            "flour", "socker", "sugar", "bakpulver", "baking powder", "jäst", "yeast", "vaniljsocker", "kakao",
            "cocoa", "jordnötssmör", "peanut butter",
        ]),
        (.snacks, [
            "nötter", "nuts", "mandel", "almond", "cashew", "jordnöt", "peanut", "chips", "godis", "candy",
            "choklad", "chocolate", "proteinbar", "protein bar", "kex", "biscuit", "popcorn", "riskak",
            "rice cake", "frö", "seed", "chia", "russin", "raisin", "dadlar", "dates", "torkad", "dried",
        ]),
        (.drinks, [
            "dricka", "läsk", "soda", "juice", "must", "vatten", "water", "kaffe", "coffee", "tepåsar", "tea",
            "kombucha", "energidryck", "energy drink", "öl", "beer", "cider", "saft", "sportdryck",
        ]),
        (.health, [
            "whey", "proteinpulver", "protein powder", "kreatin", "creatine", "vitamin", "multivitamin", "omega",
            "fiskolja", "fish oil", "magnesium", "zink", "zinc", "kosttillskott", "supplement", "elektrolyt",
            "electrolyte", "kollagen", "collagen",
        ]),
        (.household, [
            "diskmedel", "tvättmedel", "toapapper", "toalettpapper", "hushållspapper", "tandkräm", "toothpaste",
            "schampo", "shampoo", "tvål", "soap", "deodorant", "bakplåtspapper", "folie", "fryspåsar",
            "plastpåsar", "sopsäckar", "batteri", "rengöring",
        ]),
        (.frozen, [
            "glass", "ice cream", "ärtor", "green pea", "edamame", "wokgrönsaker", "pommes", "fiskpinnar",
            "fish fingers", "frozen berries",
        ]),
    ]

    // MARK: - Names

    /// Lowercased, trimmed, inner whitespace collapsed to one space.
    static func normalizedName(_ name: String) -> String {
        name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The name as typed with its whitespace tidied and a capital first
    /// letter, the way the rest of the list reads.
    static func displayName(_ name: String) -> String {
        let tidy = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return tidy.prefix(1).uppercased() + tidy.dropFirst()
    }

    /// The recipe ingredient a typed or suggested name counts as: an exact
    /// match on the key or either language's name first, then the fridge's
    /// own matcher ("kycklingfilé" → chicken breast).
    static func pantryKey(for name: String, ingredients: [LibraryRecipe.Ingredient]) -> String? {
        exactPantryKey(for: name, ingredients: ingredients) ?? FridgeEngine.pantryKey(for: name, ingredients: ingredients)
    }

    /// The recipe ingredient whose key or name in either language is
    /// exactly `name`, ignoring case and spacing.
    static func exactPantryKey(for name: String, ingredients: [LibraryRecipe.Ingredient]) -> String? {
        let key = normalizedName(name)
        guard !key.isEmpty else { return nil }
        return ingredients.first {
            normalizedName($0.pantryKey) == key || normalizedName($0.nameSV) == key || normalizedName($0.name) == key
        }?.pantryKey
    }

    /// "2 dl grädde", "grädde 2 dl", "kvarg 1 kg", "3 st avokado" or just
    /// "mjölk": the food's name and how much, if a plain amount is there.
    static func parseTyped(_ text: String) -> (name: String, quantity: ShoppingQuantity)? {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return nil }
        let count = words.count
        let candidates = [0..<2, 0..<1, (count - 2)..<count, (count - 1)..<count]
            .filter { $0.lowerBound >= 0 && $0.upperBound <= count && $0.count < count }
        var quantity = ShoppingQuantity()
        for range in candidates {
            let phrase = words[range].joined(separator: " ")
            if let parsed = GroceryListEngine.parseQuantity(phrase) {
                quantity = ShoppingQuantity(amount: parsed.amount, unit: parsed.unit)
            } else if let pieces = pieceCount(phrase) {
                quantity = ShoppingQuantity(pieces: pieces)
            } else {
                continue
            }
            words.removeSubrange(range)
            break
        }
        let name = words.joined(separator: " ")
        guard name.contains(where: \.isLetter), !unitWords.contains(name.lowercased()) else { return nil }
        return (displayName(name), quantity)
    }

    /// What's left of "2 dl" once the number is read: a unit, not a food.
    private static let unitWords: Set<String> = ["g", "kg", "ml", "cl", "dl", "l", "st", "pcs", "x", "förp", "paket"]

    /// "3 st", "2 pcs", "4x" or a bare "2": a count of things.
    private static func pieceCount(_ phrase: String) -> Double? {
        let text = phrase.lowercased()
        guard let match = text.wholeMatch(of: #/(\d+)\s*(?:st|pcs|x|stycken|förp|paket)?/#),
              let count = Double(match.1), count > 0 else { return nil }
        return count
    }

    // MARK: - Quantities

    /// What to pick up, rounded up to a sensible amount to buy: tens of
    /// grams under 100 g, fifties under a kilo, then tenths of a kilo;
    /// half decilitres under a litre; whole pieces.
    static func quantityText(_ quantity: ShoppingQuantity) -> String {
        var parts: [String] = []
        if quantity.grams > 0 { parts.append(massText(quantity.grams)) }
        if quantity.millilitres > 0 { parts.append(volumeText(quantity.millilitres)) }
        if quantity.pieces > 0 {
            let count = Int(quantity.pieces.rounded(.up))
            parts.append(String(localized: "\(count) pcs", comment: "Shopping list amount: a count of things"))
        }
        return parts.joined(separator: " + ")
    }

    private static func massText(_ grams: Double) -> String {
        if grams >= 1000 {
            let kilos = (grams / 100).rounded(.up) / 10
            return "\(kilos.formatted(.number.precision(.fractionLength(0...1)))) kg"
        }
        let step: Double = grams < 100 ? 10 : 50
        return "\(Int((grams / step).rounded(.up) * step)) g"
    }

    private static func volumeText(_ millilitres: Double) -> String {
        if millilitres >= 1000 {
            let litres = (millilitres / 100).rounded(.up) / 10
            return String(localized: "\(litres.formatted(.number.precision(.fractionLength(0...1)))) L")
        }
        if millilitres < 100 { return String(localized: "\(Int(millilitres.rounded(.up))) mL") }
        let decilitres = (millilitres / 50).rounded(.up) / 2
        return String(localized: "\(decilitres.formatted(.number.precision(.fractionLength(0...1)))) dl",
                      comment: "Shopping list amount in decilitres")
    }

    // MARK: - Rows

    /// Every entry for one food as the store sees it.
    struct Row: Hashable, Identifiable, Sendable {
        let key: String
        let name: String
        let pantryKey: String?
        let quantity: ShoppingQuantity
        let aisle: Aisle
        let entryIDs: [UUID]
        let origins: [ShoppingEntry.Origin]
        /// When the last of its entries went in the basket; nil while any
        /// is still to buy.
        let checkedAt: Date?
        /// The fridge or an "At home" tick has it and nobody asked to buy
        /// it anyway.
        let isAtHome: Bool

        var id: String { key }
        var isChecked: Bool { checkedAt != nil }
        var quantityText: String { ShoppingListEngine.quantityText(quantity) }
    }

    /// What merges entries: the pantry key when known, else the name.
    static func mergeKey(_ entry: ShoppingEntry) -> String {
        entry.pantryKey.map { "key:\($0)" } ?? "name:\(normalizedName(entry.name))"
    }

    /// One row per merge key, quantities summed, in the order each food
    /// was first added. The first entry's name is the row's name.
    static func rows(_ entries: [ShoppingEntry], pantry: Set<String>) -> [Row] {
        var order: [String] = []
        var members: [String: [ShoppingEntry]] = [:]
        for entry in entries where !normalizedName(entry.name).isEmpty {
            let key = mergeKey(entry)
            if members[key] == nil { order.append(key) }
            members[key, default: []].append(entry)
        }
        return order.compactMap { key in
            guard let group = members[key], let first = group.first else { return nil }
            let allChecked = group.allSatisfy(\.isChecked)
            let atHome = first.pantryKey.map(pantry.contains) == true && !group.contains(where: \.buyAnyway)
            return Row(
                key: key,
                name: first.name,
                pantryKey: first.pantryKey,
                quantity: group.reduce(ShoppingQuantity()) { $0 + $1.quantity },
                aisle: group.contains(where: \.origin.isSupplement) ? .health : aisle(for: first.name, pantryKey: first.pantryKey),
                entryIDs: group.map(\.id),
                origins: group.map(\.origin),
                checkedAt: allChecked ? group.compactMap(\.checkedAt).max() : nil,
                isAtHome: atHome
            )
        }
    }

    struct AisleGroup: Hashable, Identifiable, Sendable {
        let aisle: Aisle
        let rows: [Row]
        var id: Int { aisle.id }
    }

    /// The list as it's walked: what's left to buy by aisle in store order
    /// (alphabetical within an aisle), what's already in the basket (latest
    /// first, so an accidental tick is at the top), and what's at home.
    struct Layout: Hashable, Sendable {
        let toBuy: [AisleGroup]
        let inBasket: [Row]
        let atHome: [Row]

        var toBuyCount: Int { toBuy.reduce(0) { $0 + $1.rows.count } }
        var isEmpty: Bool { toBuy.isEmpty && inBasket.isEmpty && atHome.isEmpty }
        /// Share of the trip done, for the progress ring.
        var progress: Double {
            let total = toBuyCount + inBasket.count
            return total == 0 ? 0 : Double(inBasket.count) / Double(total)
        }
    }

    static func layout(_ rows: [Row]) -> Layout {
        let open = rows.filter { !$0.isChecked && !$0.isAtHome }
        let toBuy = Aisle.allCases.compactMap { aisle -> AisleGroup? in
            let members = open
                .filter { $0.aisle == aisle }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return members.isEmpty ? nil : AisleGroup(aisle: aisle, rows: members)
        }
        let inBasket = rows.filter(\.isChecked).sorted { ($0.checkedAt ?? .distantPast) > ($1.checkedAt ?? .distantPast) }
        let atHome = rows
            .filter { !$0.isChecked && $0.isAtHome }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Layout(toBuy: toBuy, inBasket: inBasket, atHome: atHome)
    }

    /// What's left to buy, by aisle, as plain text for sharing.
    static func plainText(_ layout: Layout) -> String {
        var lines = [String(localized: "Shopping list")]
        for group in layout.toBuy {
            lines.append("")
            lines.append(group.aisle.title)
            lines += group.rows.map { row in
                row.quantity.isEmpty ? "• \(row.name)" : "• \(row.name) – \(row.quantityText)"
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Adding

    /// `new` added to `entries`. An unticked entry for the same food from
    /// the same source takes the extra amount instead of becoming a second
    /// entry, so asking twice for "2 dl grädde" reads as 4 dl, not two rows.
    static func adding(_ new: [ShoppingEntry], to entries: [ShoppingEntry]) -> [ShoppingEntry] {
        var result = entries
        for entry in new where !normalizedName(entry.name).isEmpty {
            if let index = result.firstIndex(where: {
                !$0.isChecked && $0.origin == entry.origin && mergeKey($0) == mergeKey(entry)
            }) {
                result[index].quantity += entry.quantity
                if let covered = entry.coveredByHome {
                    result[index].coveredByHome = (result[index].coveredByHome ?? ShoppingQuantity()) + covered
                }
            } else {
                result.append(entry)
            }
        }
        return result
    }

    /// `new` less what is at home (`held`, by recipe key) beyond what
    /// unticked entries on the list already took from it (`coveredByHome`;
    /// an entry's own quantity is what is still to buy, so it claims
    /// nothing). Only an entry whose name is exactly a recipe ingredient's
    /// is matched, since buying less on a near match risks coming home
    /// short; and only grams against grams, millilitres against
    /// millilitres. An entry the fridge covers in full is left out, one it
    /// covers in part keeps the rest and records what the fridge took.
    static func subtractingHeld(
        _ new: [ShoppingEntry],
        held: [String: ShoppingQuantity],
        listed: [ShoppingEntry],
        ingredients: [LibraryRecipe.Ingredient]
    ) -> [ShoppingEntry] {
        guard !held.isEmpty else { return new }
        var left = held
        for entry in listed where !entry.isChecked {
            guard let key = entry.pantryKey, let have = left[key], let covered = entry.coveredByHome else { continue }
            left[key] = measured(have, less: covered)
        }
        return new.compactMap { entry -> ShoppingEntry? in
            guard let key = entry.pantryKey, let have = left[key],
                  exactPantryKey(for: entry.name, ingredients: ingredients) == key
            else { return entry }
            let wanted = entry.quantity
            left[key] = measured(have, less: wanted)
            var rest = measured(wanted, less: have)
            rest.pieces = wanted.pieces
            guard !rest.isEmpty || wanted.isEmpty else { return nil }
            let covered = measured(wanted, less: rest)
            guard !covered.isEmpty else { return entry }
            var updated = entry
            updated.quantity = rest
            updated.coveredByHome = covered
            return updated
        }
    }

    /// Grams and millilitres of `quantity` less `other`'s, none below zero.
    private static func measured(_ quantity: ShoppingQuantity, less other: ShoppingQuantity) -> ShoppingQuantity {
        ShoppingQuantity(grams: quantity.grams - other.grams, millilitres: quantity.millilitres - other.millilitres)
    }

    // MARK: - Into the fridge

    /// Where a bought row is kept at home: the freezer for frozen food,
    /// the fridge for fresh and chilled, the cupboard for dry goods. Nil
    /// for what the fridge screen doesn't track (household, supplements).
    static func homePlace(for aisle: Aisle) -> FridgePlace? {
        switch aisle {
        case .frozen: .freezer
        case .produce, .meat, .fish, .dairy, .chilled: .fridge
        case .bakery, .dryGoods, .cansAndSpices, .breakfastAndBaking, .snacks, .drinks: .pantry
        case .health, .household, .other: nil
        }
    }

    /// One package's amount for the fridge, as `FridgeAmountEngine` reads
    /// it: the weight or volume per piece when the row also counts pieces,
    /// since the fridge multiplies the amount by the count. Nil when there
    /// is no weight or volume, or both, which no one package holds.
    static func fridgeAmount(_ quantity: ShoppingQuantity) -> String? {
        guard (quantity.grams > 0) != (quantity.millilitres > 0) else { return nil }
        let pieces = Double(max(1, Int(quantity.pieces.rounded(.up))))
        return quantityText(ShoppingQuantity(grams: quantity.grams / pieces, millilitres: quantity.millilitres / pieces))
    }

    /// The use-by day of a row going in today: how long the same product
    /// kept last time in that place, else the fridge's default for its
    /// kind. Nil for the cupboard and anything unknown.
    static func useBy(
        _ row: Row,
        place: FridgePlace,
        saved: FridgeProduct?,
        now: Date,
        calendar: Calendar
    ) -> Date? {
        let days = saved?.shelfLife(in: place) ?? FridgeEngine.defaultShelfDays(place: place, pantryKey: row.pantryKey)
        return FridgeEngine.expiry(from: now, shelfDays: days, calendar: calendar)
    }

    // MARK: - Weekly prep

    /// `entries` with this week's prep ingredients in step with its plan:
    /// one entry per ingredient still to buy, at the week's amount; ticked
    /// ones stay in the basket until the trip is finished. An ingredient in
    /// the week's `bought` set was bought on an earlier trip and isn't
    /// added again. Unticked prep entries from other weeks, or for dishes
    /// taken off the plan, are dropped. A prepped week buys nothing.
    static func syncingPrep(
        _ entries: [ShoppingEntry],
        items: [WeeklyPrepEngine.ShoppingItem],
        bought: Set<String>,
        weekStart: Date,
        locale: Locale,
        now: Date
    ) -> [ShoppingEntry] {
        let origin = ShoppingEntry.Origin.weeklyPrep(weekStart: weekStart)
        let wanted = Dictionary(
            items.filter { !bought.contains($0.pantryKey) && $0.grams > 0 }.map { ($0.pantryKey, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var result: [ShoppingEntry] = []
        var present: Set<String> = []
        for entry in entries {
            guard entry.isFromPrep else {
                result.append(entry)
                continue
            }
            if entry.isChecked {
                result.append(entry)
                if entry.origin == origin, let key = entry.pantryKey { present.insert(key) }
                continue
            }
            guard entry.origin == origin, let key = entry.pantryKey, let item = wanted[key],
                  !present.contains(key) else { continue }
            var updated = entry
            updated.quantity = ShoppingQuantity(grams: item.grams)
            result.append(updated)
            present.insert(key)
        }
        for item in items where wanted[item.pantryKey] != nil && !present.contains(item.pantryKey) {
            result.append(ShoppingEntry(
                name: item.displayName(locale: locale),
                pantryKey: item.pantryKey,
                quantity: ShoppingQuantity(grams: item.grams),
                origin: origin,
                addedAt: now
            ))
        }
        return result
    }
}
