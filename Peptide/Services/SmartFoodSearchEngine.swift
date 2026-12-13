import Foundation

/// Food search that understands how people type: an amount in the query
/// ("200 g kyckling", "2 ägg"), Swedish or English names for the same
/// food, a typo or a missing å/ä/ö, and the foods you actually eat, so
/// your own and your usual foods come first.
enum SmartFoodSearchEngine {

    /// A typed query split into the food words and an amount.
    struct Query: Equatable {
        /// The words to match, amount removed. Sent to the food database.
        let text: String
        /// Grams (or millilitres) asked for, as in "200 g" or "1,5 dl".
        let grams: Double?
        /// A count without a unit, as in "2 ägg"; a serving each.
        let pieces: Double?
    }

    /// Where a candidate comes from. Your own foods outrank the rest.
    enum Origin: Equatable {
        case mine, eaten, database
    }

    struct Candidate {
        let product: ScannedProduct
        let origin: Origin
        /// How often and how lately it was logged.
        var timesLogged = 0
        var lastLogged: Date?
    }

    struct Hit {
        let product: ScannedProduct
        let origin: Origin
        let score: Int
    }

    /// The synthetic id of a food rebuilt from what you have eaten.
    static let eatenPrefix = "eaten:"

    /// How a library product is logged: your own food by its id, a food
    /// from an earlier meal as a manual entry (it has no record to point
    /// at), anything else as an Open Food Facts product.
    static func logSource(for barcode: String) -> (source: MealSource, sourceID: String?) {
        if barcode.hasPrefix("custom:") { return (.custom, barcode) }
        if barcode.hasPrefix(eatenPrefix) { return (.manual, nil) }
        return (.openFoodFacts, barcode)
    }

    /// Only real barcodes go into the scan history and product cache.
    static func isDatabaseProduct(_ barcode: String) -> Bool {
        !barcode.hasPrefix("custom:") && !barcode.hasPrefix(eatenPrefix)
    }

    // MARK: - Query

    private static let unitGrams: [String: Double] = [
        "g": 1, "gr": 1, "gram": 1, "grams": 1, "kg": 1000,
        "ml": 1, "cl": 10, "dl": 100, "l": 1000, "liter": 1000, "litre": 1000,
    ]
    private static let pieceUnits: Set<String> = ["st", "x", "pcs", "pc", "styck", "stycken"]
    /// A number glued to a unit, "200g" or "2st", longest unit first so
    /// "200gram" isn't read as "200 g ram". Only units: "7up" and "5gum"
    /// stay one word, the brand they name.
    private static let gluedUnit: String = {
        let units = (Array(unitGrams.keys) + Array(pieceUnits)).sorted { $0.count > $1.count }
        return "(\\d)(" + units.joined(separator: "|") + ")\\b"
    }()

    static func parse(_ raw: String) -> Query {
        // "200g" and "1,5dl" become "200 g", "1.5 dl".
        let spaced = raw.lowercased()
            .replacingOccurrences(of: "(\\d),(\\d)", with: "$1.$2", options: .regularExpression)
            .replacingOccurrences(of: gluedUnit, with: "$1 $2", options: .regularExpression)
        var tokens = spaced.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var grams: Double?
        var pieces: Double?
        var index = 0
        while index < tokens.count {
            guard let value = Double(tokens[index]), value.isFinite, value > 0 else { index += 1; continue }
            let unit = index + 1 < tokens.count ? tokens[index + 1] : nil
            if let unit, let factor = unitGrams[unit] {
                grams = value * factor
                tokens.removeSubrange(index...index + 1)
            } else if let unit, pieceUnits.contains(unit) {
                pieces = value
                tokens.removeSubrange(index...index + 1)
            } else {
                pieces = value
                tokens.remove(at: index)
            }
        }
        let text = tokens.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        // A query that is only a number is a search for that number.
        guard !text.isEmpty else { return Query(text: raw.trimmingCharacters(in: .whitespaces), grams: nil, pieces: nil) }
        let range = FoodPortionInput.gramsRange
        return Query(text: text, grams: grams.flatMap { range.contains($0) ? $0 : nil }, pieces: pieces)
    }

    /// The portion a query asks for on this product: its grams, or the
    /// count in servings when the product has one, else nil.
    static func portion(for query: Query, product: ScannedProduct) -> ScannedProduct.Portion? {
        if let grams = query.grams { return .grams(grams) }
        if let pieces = query.pieces, product.servingGrams != nil, pieces <= 20 { return .servings(pieces) }
        return nil
    }

    // MARK: - Matching

    /// Common foods in both languages, so "chicken" finds "Kycklingfilé"
    /// and "ägg" finds "Eggs". Each group is one food.
    private static let synonymGroups: [[String]] = [
        ["kyckling", "chicken"], ["ägg", "egg", "eggs"], ["mjölk", "milk"], ["ris", "rice"],
        ["pasta", "spaghetti", "makaroner"], ["potatis", "potato", "potatoes"], ["lax", "salmon"],
        ["torsk", "cod"], ["tonfisk", "tuna"], ["räkor", "shrimp", "prawns"], ["nötkött", "beef", "biff", "steak"],
        ["fläsk", "pork"], ["köttfärs", "mince", "minced"], ["ost", "cheese"], ["smör", "butter"],
        ["bröd", "bread"], ["havre", "oats", "havregryn"], ["yoghurt", "yogurt", "yoghurt"], ["kvarg", "quark"],
        ["keso", "cottage"], ["grädde", "cream"], ["äpple", "apple"], ["banan", "banana"], ["apelsin", "orange"],
        ["päron", "pear"], ["jordgubbar", "strawberries", "strawberry"], ["blåbär", "blueberries", "blueberry"],
        ["hallon", "raspberries", "raspberry"], ["tomat", "tomato", "tomater", "tomatoes"],
        ["gurka", "cucumber"], ["lök", "onion"], ["vitlök", "garlic"], ["morot", "carrot", "morötter", "carrots"],
        ["broccoli"], ["spenat", "spinach"], ["sallad", "salad", "lettuce"], ["avokado", "avocado"],
        ["nötter", "nuts"], ["mandlar", "almonds"], ["jordnötssmör", "peanut"], ["honung", "honey"],
        ["socker", "sugar"], ["olja", "oil"], ["olivolja", "olive"], ["kaffe", "coffee"], ["te", "tea"],
        ["juice", "saft"], ["vatten", "water"], ["öl", "beer"], ["vin", "wine"], ["choklad", "chocolate"],
        ["glass", "icecream"], ["korv", "sausage"], ["skinka", "ham"], ["bacon"], ["kalkon", "turkey"],
        ["bönor", "beans"], ["linser", "lentils"], ["proteinpulver", "protein", "whey"], ["müsli", "muesli", "granola"],
        ["flingor", "cereal"], ["pannkakor", "pancakes"], ["soppa", "soup"], ["sås", "sauce"],
    ]

    private static let synonyms: [String: Set<String>] = {
        var map: [String: Set<String>] = [:]
        for group in synonymGroups {
            let folded = Set(group.map(fold))
            for word in folded { map[word, default: []].formUnion(folded) }
        }
        return map
    }()

    /// Case-, diacritic- and punctuation-folded words.
    static func words(_ value: String) -> [String] {
        FoodLibraryLogic.normalized(value).split(separator: " ").map(String.init)
    }

    private static func fold(_ value: String) -> String { words(value).joined(separator: " ") }

    /// How well one query word matches one name word: exact, start of the
    /// word (Swedish compounds: "kyckling" in "kycklingfilé"), synonym, or
    /// one typo (two in long words). Zero when it doesn't match.
    static func wordScore(_ needle: String, _ word: String) -> Int {
        if needle == word { return 100 }
        if word.hasPrefix(needle) { return needle.count >= 3 ? 80 : 50 }
        if let alternatives = synonyms[needle] {
            if alternatives.contains(word) { return 90 }
            if alternatives.contains(where: { $0.count >= 3 && word.hasPrefix($0) }) { return 75 }
            // Swedish compounds end in the food: "milk" in "mellanmjölk".
            if alternatives.contains(where: { $0.count >= 4 && word.hasSuffix($0) }) { return 60 }
        }
        if needle.count >= 4, word.count >= 4 {
            // A typo in the whole word, or in its first part ("kycklin"
            // for "kycklingfilé").
            let allowed = needle.count >= 8 ? 2 : 1
            let lengths = max(needle.count - allowed, 1)...(needle.count + allowed)
            if lengths.contains(where: { editDistance(needle, String(word.prefix($0)), limit: allowed) <= allowed }) {
                return 55
            }
        }
        if needle.count >= 4, word.contains(needle) { return word.hasSuffix(needle) ? 60 : 40 }
        return 0
    }

    /// How well the whole query matches a name: every query word must
    /// match some word of the name (or its brand), else zero.
    static func textScore(query: String, name: String, brand: String?) -> Int {
        let needles = words(query)
        guard !needles.isEmpty else { return 0 }
        let nameWords = words(name)
        let brandWords = words(brand ?? "")
        var total = 0
        for needle in needles {
            let best = max(
                nameWords.map { wordScore(needle, $0) }.max() ?? 0,
                (brandWords.map { wordScore(needle, $0) }.max() ?? 0) / 2
            )
            guard best > 0 else { return 0 }
            total += best
        }
        let folded = nameWords.joined(separator: " ")
        let foldedQuery = needles.joined(separator: " ")
        if folded == foldedQuery { total += 300 } else if folded.hasPrefix(foldedQuery) { total += 120 }
        // Shorter names are closer to what was typed: "Ägg" before "Äggnudlar".
        return total + max(0, 30 - nameWords.count * 5)
    }

    /// Levenshtein distance, stopping early once past `limit`.
    static func editDistance(_ a: String, _ b: String, limit: Int) -> Int {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= limit else { return limit + 1 }
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            if current.min() ?? 0 > limit { return limit + 1 }
            previous = current
        }
        return previous[b.count]
    }

    // MARK: - Ranking

    /// The candidates that match `query`, best first: text match, then
    /// your own and your usual foods, then what you ate lately.
    static func rank(_ candidates: [Candidate], query: Query, now: Date, limit: Int = 8) -> [Hit] {
        var seen = Set<String>()
        let hits: [Hit] = candidates.compactMap { candidate in
            let text = textScore(query: query.text, name: candidate.product.name, brand: candidate.product.brand)
            guard text > 0 else { return nil }
            var score = text + min(candidate.timesLogged, 20) * 12
            switch candidate.origin {
            case .mine: score += 80
            case .eaten: score += 40
            case .database: break
            }
            if let last = candidate.lastLogged {
                let days = now.timeIntervalSince(last) / 86_400
                score += days <= 7 ? 60 : days <= 30 ? 30 : 0
            }
            return Hit(product: candidate.product, origin: candidate.origin, score: score)
        }
        return hits
            .sorted { $0.score > $1.score }
            .filter { seen.insert(fold($0.product.name) + "|" + fold($0.product.brand ?? "")).inserted }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - Candidates

    /// Everything you could mean: your own foods, foods from earlier
    /// meals (photo scans included), and products you've logged before,
    /// each with how often you logged it.
    static func candidates(
        customFoods: [CustomFood], history: [MealEntry], cachedProducts: [ScannedProduct]
    ) -> [Candidate] {
        var usage: [String: (count: Int, last: Date)] = [:]
        func note(_ key: String, _ date: Date) {
            let old = usage[key]
            usage[key] = ((old?.count ?? 0) + 1, max(old?.last ?? .distantPast, date))
        }
        // The latest snapshot of each food, so a re-log uses your most
        // recent estimate rather than the first one ever scanned.
        var eaten: [String: (food: MealFoodComponent, date: Date)] = [:]
        for entry in history {
            if let id = entry.sourceID { note(id, entry.date) }
            for food in entry.components ?? [] where food.macros != nil {
                let key = eatenPrefix + fold(food.name)
                note(key, entry.date)
                if entry.source == .photo || entry.source == .manual, entry.date >= eaten[key]?.date ?? .distantPast {
                    eaten[key] = (food, entry.date)
                }
            }
        }
        func candidate(_ product: ScannedProduct, _ origin: Origin, key: String) -> Candidate {
            Candidate(product: product, origin: origin, timesLogged: usage[key]?.count ?? 0, lastLogged: usage[key]?.last)
        }
        let mine = customFoods.map { candidate($0.toScannedProduct(), .mine, key: $0.foodID) }
        let past = eaten.map { key, latest in candidate(product(from: latest.food, id: key), .eaten, key: key) }
        let cached = cachedProducts.map { candidate($0, .database, key: $0.barcode) }
        return mine + past + cached
    }

    /// A food from an earlier meal as a product you can log again.
    static func product(from food: MealFoodComponent, id: String) -> ScannedProduct {
        var product = ScannedProduct(
            barcode: id, name: food.name, brand: nil, imageURL: nil,
            servingSizeText: food.servingLabel, servingGrams: food.servingGrams, packageGrams: nil,
            per100g: food.per100g, nutriScore: nil, novaGroup: nil, fetchedAt: .distantPast
        )
        product.isDrink = food.isDrink
        return product
    }
}
