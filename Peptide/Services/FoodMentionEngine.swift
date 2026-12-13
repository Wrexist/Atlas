import Foundation

/// Finds the foods an Ask Atlas answer mentions, so they can go on the
/// shopping list in a tap: "Ät 200 g kycklingfilé och en burk keso" gives
/// chicken breast (200 g) and cottage cheese.
///
/// A fixed vocabulary of everyday buys rather than every word that could
/// be food, so an answer about sleep or training offers nothing. Swedish
/// endings ("laxen", "räkorna") and compounds ending in a known food
/// ("matlagningsgrädde") still match. Pure and deterministic.
enum FoodMentionEngine {

    struct Mention: Hashable, Identifiable, Sendable {
        /// The vocabulary entry's id: one mention per food per answer.
        let id: String
        let name: String
        let quantity: ShoppingQuantity
    }

    private struct Food {
        let id: String
        let sv: String
        let en: String
        /// Lowercase words that name it, in either language.
        let terms: [String]
    }

    /// Mentions in the order they first appear, at most `limit`.
    static func mentions(in text: String, locale: Locale, limit: Int = 12) -> [Mention] {
        let tokens = tokens(in: text)
        let words = tokens.map { $0.lowercased() }
        var taken = Array(repeating: false, count: words.count)
        var found: [(position: Int, mention: Mention)] = []
        var seen: Set<String> = []
        let swedish = LibraryRecipe.isSwedish(locale)
        for (food, term) in rankedTerms where !seen.contains(food.id) {
            let termWords = term.split(separator: " ").map(String.init)
            let inflects = swedish && !englishTerms.contains(term)
            guard let start = firstMatch(of: termWords, in: words, taken: taken, swedishForms: inflects) else { continue }
            for index in start..<(start + termWords.count) { taken[index] = true }
            seen.insert(food.id)
            found.append((start, Mention(
                id: food.id,
                name: swedish ? food.sv : food.en,
                quantity: quantity(before: start, in: words)
            )))
        }
        return found.sorted { $0.position < $1.position }.prefix(limit).map(\.mention)
    }

    // MARK: - Matching

    /// Words and numbers, with "1,5" and "200g" kept whole and Markdown
    /// marks dropped.
    private static func tokens(in text: String) -> [String] {
        text.matches(of: #/[\p{L}\p{N}]+(?:[.,]\p{N}+)?[\p{L}]*/#).map { String($0.output) }
    }

    /// Longest terms first, so "grekisk yoghurt" wins over "yoghurt".
    private static let rankedTerms: [(Food, String)] = vocabulary
        .flatMap { food in food.terms.map { (food, $0) } }
        .sorted { $0.1.count > $1.1.count }

    private static func firstMatch(of term: [String], in words: [String], taken: [Bool], swedishForms: Bool) -> Int? {
        guard !term.isEmpty, words.count >= term.count else { return nil }
        for start in 0...(words.count - term.count) {
            let matched = term.indices.allSatisfy { offset in
                let index = start + offset
                guard !taken[index] else { return false }
                let isLast = offset == term.count - 1
                return isLast ? wordMatches(words[index], term[offset], swedishForms: swedishForms) : words[index] == term[offset]
            }
            if matched { return start }
        }
        return nil
    }

    /// The word itself or its plural. For a Swedish term in a Swedish
    /// answer also a Swedish ending ("laxen", "räkorna") or a compound
    /// ending in it ("matlagningsgrädde"); in English those rules read
    /// "risen" as rice and "pineapple" as apples.
    private static func wordMatches(_ word: String, _ term: String, swedishForms: Bool) -> Bool {
        if word == term || word == term + "s" { return true }
        guard swedishForms else { return false }
        if word.hasPrefix(term), word.count - term.count <= 4, endings.contains(String(word.dropFirst(term.count))) {
            return true
        }
        return term.count >= 5 && word.hasSuffix(term)
    }

    /// Terms that are English words only, which take no Swedish forms.
    private static let englishTerms: Set<String> = [
        "chicken breast", "chicken", "chicken thigh", "turkey", "minced beef", "ground beef", "mince", "beef",
        "steak", "pork", "salmon", "cod", "pollock", "tuna", "shrimp", "prawns", "mackerel", "sardines", "eggs",
        "egg", "quark", "cottage cheese", "greek yogurt", "yogurt", "milk", "cheese", "cream", "crème fraîche",
        "butter", "protein powder", "rice", "potatoes", "potato", "sweet potato", "bread", "crispbread", "oats",
        "oatmeal", "lentils", "chickpeas", "spinach", "kale", "bell pepper", "tomatoes", "cucumber", "carrots",
        "onion", "garlic", "avocado", "salad", "lettuce", "mushrooms", "courgette", "frozen vegetables",
        "frozen berries", "blueberries", "raspberries", "apples", "apple", "oranges", "lemon", "nuts", "walnuts",
        "almonds", "seeds", "olive oil", "dark chocolate", "creatine", "omega 3", "fish oil", "vitamin d",
    ]

    private static let linkingWords: Set<String> = ["of", "av"]

    private static let endings: Set<String> = [
        "s", "n", "en", "et", "na", "er", "ar", "or", "erna", "arna", "orna",
    ]

    /// "200 g", "2 dl", "200g", "3 st" or a bare "2" just before the food,
    /// also across a linking word: "200 g of salmon", "2 dl av grädden".
    private static func quantity(before start: Int, in words: [String]) -> ShoppingQuantity {
        if start >= 1, linkingWords.contains(words[start - 1]) {
            return quantity(before: start - 1, in: words)
        }
        if start >= 2, let parsed = GroceryListEngine.parseQuantity("\(words[start - 2]) \(words[start - 1])") {
            return ShoppingQuantity(amount: parsed.amount, unit: parsed.unit)
        }
        guard start >= 1 else { return ShoppingQuantity() }
        if let parsed = GroceryListEngine.parseQuantity(words[start - 1]) {
            return ShoppingQuantity(amount: parsed.amount, unit: parsed.unit)
        }
        if start >= 2, words[start - 1] == "st", let count = Double(words[start - 2]), count > 0, count < 50 {
            return ShoppingQuantity(pieces: count)
        }
        if let count = Double(words[start - 1]), count > 0, count < 50, count == count.rounded() {
            return ShoppingQuantity(pieces: count)
        }
        return ShoppingQuantity()
    }

    // MARK: - Vocabulary

    private static let vocabulary: [Food] = [
        Food(id: "chicken", sv: "Kycklingfilé", en: "Chicken breast",
             terms: ["kycklingfilé", "kycklingbröst", "kyckling", "chicken breast", "chicken"]),
        Food(id: "chicken-thigh", sv: "Kycklinglårfilé", en: "Chicken thighs",
             terms: ["kycklinglårfilé", "kycklinglår", "chicken thigh"]),
        Food(id: "turkey", sv: "Kalkonfilé", en: "Turkey breast", terms: ["kalkonfilé", "kalkon", "turkey"]),
        Food(id: "mince", sv: "Nötfärs", en: "Minced beef",
             terms: ["nötfärs", "köttfärs", "blandfärs", "minced beef", "ground beef", "mince"]),
        Food(id: "beef", sv: "Nötkött", en: "Beef", terms: ["nötkött", "högrev", "beef", "steak", "entrecote"]),
        Food(id: "pork", sv: "Fläskfilé", en: "Pork tenderloin", terms: ["fläskfilé", "fläskkarré", "pork"]),
        Food(id: "salmon", sv: "Laxfilé", en: "Salmon fillet", terms: ["laxfilé", "lax", "salmon"]),
        Food(id: "cod", sv: "Torskfilé", en: "Cod fillet", terms: ["torskfilé", "torsk", "cod"]),
        Food(id: "pollock", sv: "Sejfilé", en: "Pollock", terms: ["sejfilé", "sej", "pollock"]),
        Food(id: "tuna", sv: "Tonfisk", en: "Tuna", terms: ["tonfisk", "tuna"]),
        Food(id: "shrimp", sv: "Räkor", en: "Prawns", terms: ["räkor", "räka", "shrimp", "prawns"]),
        Food(id: "mackerel", sv: "Makrill", en: "Mackerel", terms: ["makrill", "mackerel"]),
        Food(id: "sardines", sv: "Sardiner", en: "Sardines", terms: ["sardiner", "sardines"]),
        Food(id: "eggs", sv: "Ägg", en: "Eggs", terms: ["ägg", "eggs", "egg"]),
        Food(id: "quark", sv: "Kvarg", en: "Quark", terms: ["kvarg", "quark"]),
        Food(id: "cottage", sv: "Keso", en: "Cottage cheese", terms: ["keso", "kesella", "cottage cheese"]),
        Food(id: "skyr", sv: "Skyr", en: "Skyr", terms: ["skyr"]),
        Food(id: "greek-yogurt", sv: "Grekisk yoghurt", en: "Greek yogurt",
             terms: ["grekisk yoghurt", "turkisk yoghurt", "greek yogurt"]),
        Food(id: "yogurt", sv: "Yoghurt", en: "Yogurt", terms: ["yoghurt", "yogurt", "filmjölk"]),
        Food(id: "milk", sv: "Mjölk", en: "Milk", terms: ["mjölk", "milk"]),
        Food(id: "cheese", sv: "Ost", en: "Cheese", terms: ["ost", "cheese"]),
        Food(id: "feta", sv: "Fetaost", en: "Feta", terms: ["fetaost", "feta"]),
        Food(id: "halloumi", sv: "Halloumi", en: "Halloumi", terms: ["halloumi"]),
        Food(id: "cream", sv: "Grädde", en: "Cream", terms: ["grädde", "cream"]),
        Food(id: "creme-fraiche", sv: "Crème fraiche", en: "Crème fraîche",
             terms: ["crème fraiche", "creme fraiche", "crème fraîche"]),
        Food(id: "butter", sv: "Smör", en: "Butter", terms: ["smör", "butter"]),
        Food(id: "tofu", sv: "Tofu", en: "Tofu", terms: ["tofu"]),
        Food(id: "protein-powder", sv: "Proteinpulver", en: "Protein powder",
             terms: ["proteinpulver", "proteinshake", "protein powder", "whey", "vassleprotein"]),
        Food(id: "rice", sv: "Ris", en: "Rice", terms: ["jasminris", "basmatiris", "ris", "rice"]),
        Food(id: "pasta", sv: "Pasta", en: "Pasta", terms: ["fullkornspasta", "pasta", "spaghetti"]),
        Food(id: "potatoes", sv: "Potatis", en: "Potatoes", terms: ["potatis", "potatoes", "potato"]),
        Food(id: "sweet-potato", sv: "Sötpotatis", en: "Sweet potato", terms: ["sötpotatis", "sweet potato"]),
        Food(id: "quinoa", sv: "Quinoa", en: "Quinoa", terms: ["quinoa"]),
        Food(id: "bread", sv: "Fullkornsbröd", en: "Wholegrain bread",
             terms: ["fullkornsbröd", "surdegsbröd", "bröd", "bread"]),
        Food(id: "crispbread", sv: "Knäckebröd", en: "Crispbread", terms: ["knäckebröd", "knäcke", "crispbread"]),
        Food(id: "oats", sv: "Havregryn", en: "Oats", terms: ["havregryn", "oats", "oatmeal"]),
        Food(id: "lentils", sv: "Linser", en: "Lentils", terms: ["linser", "lentils"]),
        Food(id: "chickpeas", sv: "Kikärtor", en: "Chickpeas", terms: ["kikärtor", "chickpeas"]),
        Food(id: "broccoli", sv: "Broccoli", en: "Broccoli", terms: ["broccoli"]),
        Food(id: "spinach", sv: "Spenat", en: "Spinach", terms: ["babyspenat", "spenat", "spinach"]),
        Food(id: "kale", sv: "Grönkål", en: "Kale", terms: ["grönkål", "kale"]),
        Food(id: "bell-pepper", sv: "Paprika", en: "Bell pepper", terms: ["paprika", "bell pepper"]),
        Food(id: "tomatoes", sv: "Tomater", en: "Tomatoes", terms: ["körsbärstomater", "tomater", "tomat", "tomatoes"]),
        Food(id: "cucumber", sv: "Gurka", en: "Cucumber", terms: ["gurka", "cucumber"]),
        Food(id: "carrots", sv: "Morötter", en: "Carrots", terms: ["morötter", "morot", "carrots"]),
        Food(id: "onion", sv: "Gul lök", en: "Onion", terms: ["gul lök", "rödlök", "onion"]),
        Food(id: "garlic", sv: "Vitlök", en: "Garlic", terms: ["vitlök", "garlic"]),
        Food(id: "avocado", sv: "Avokado", en: "Avocado", terms: ["avokado", "avocado"]),
        Food(id: "salad", sv: "Sallad", en: "Salad leaves", terms: ["sallad", "salad", "lettuce"]),
        Food(id: "mushrooms", sv: "Champinjoner", en: "Mushrooms", terms: ["champinjoner", "svamp", "mushrooms"]),
        Food(id: "zucchini", sv: "Zucchini", en: "Courgette", terms: ["zucchini", "courgette"]),
        Food(id: "frozen-veg", sv: "Frysta grönsaker", en: "Frozen vegetables",
             terms: ["frysta grönsaker", "wokgrönsaker", "frozen vegetables"]),
        Food(id: "berries", sv: "Frysta bär", en: "Frozen berries", terms: ["frysta bär", "frozen berries"]),
        Food(id: "blueberries", sv: "Blåbär", en: "Blueberries", terms: ["blåbär", "blueberries"]),
        Food(id: "raspberries", sv: "Hallon", en: "Raspberries", terms: ["hallon", "raspberries"]),
        Food(id: "apples", sv: "Äpplen", en: "Apples", terms: ["äpplen", "äpple", "apples", "apple"]),
        Food(id: "oranges", sv: "Apelsiner", en: "Oranges", terms: ["apelsiner", "apelsin", "oranges"]),
        Food(id: "kiwi", sv: "Kiwi", en: "Kiwi", terms: ["kiwi"]),
        Food(id: "lemon", sv: "Citron", en: "Lemon", terms: ["citron", "lemon"]),
        Food(id: "nuts", sv: "Nötter", en: "Nuts", terms: ["valnötter", "nötter", "nuts", "walnuts"]),
        Food(id: "almonds", sv: "Mandlar", en: "Almonds", terms: ["mandlar", "almonds"]),
        Food(id: "seeds", sv: "Pumpafrön", en: "Pumpkin seeds", terms: ["pumpafrön", "solrosfrön", "chiafrön", "seeds"]),
        Food(id: "olive-oil", sv: "Olivolja", en: "Olive oil", terms: ["olivolja", "olive oil"]),
        Food(id: "dark-chocolate", sv: "Mörk choklad", en: "Dark chocolate", terms: ["mörk choklad", "dark chocolate"]),
        Food(id: "hummus", sv: "Hummus", en: "Hummus", terms: ["hummus"]),
        Food(id: "creatine", sv: "Kreatin", en: "Creatine", terms: ["kreatin", "creatine"]),
        Food(id: "omega-3", sv: "Omega-3", en: "Omega-3", terms: ["fiskolja", "omega 3", "fish oil"]),
        Food(id: "vitamin-d", sv: "D-vitamin", en: "Vitamin D", terms: ["d vitamin", "vitamin d"]),
        Food(id: "magnesium", sv: "Magnesium", en: "Magnesium", terms: ["magnesium"]),
    ]
}
