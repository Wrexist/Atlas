import Foundation

/// Turns a scanned supplement label or barcode product into a supplement
/// for the list, and adds up what the whole list gives a day of each
/// nutrient so a multivitamin plus a separate vitamin D that together pass
/// the safe upper limit gets flagged.
enum SupplementLabelEngine {

    /// What `/api/supplement-scan` read off the label.
    struct Label: Decodable, Equatable, Sendable {
        let isSupplement: Bool
        let productName: String?
        let brand: String?
        let serving: String?
        let servingsPerDay: Double?
        let ingredients: [Ingredient]

        enum CodingKeys: String, CodingKey {
            case isSupplement = "is_supplement"
            case productName = "product_name"
            case brand, serving
            case servingsPerDay = "servings_per_day"
            case ingredients
        }
    }

    struct Ingredient: Decodable, Equatable, Sendable {
        let name: String
        let catalogID: String?
        let amount: Double?
        let unit: String?

        enum CodingKeys: String, CodingKey {
            case name
            case catalogID = "catalog_id"
            case amount, unit
        }
    }

    private struct Envelope: Decodable {
        let result: Label
    }

    static func decode(_ data: Data) throws -> Label {
        try JSONDecoder().decode(Envelope.self, from: data).result
    }

    // MARK: - From a label

    /// Vitamins and minerals that, four or more together, make a product a
    /// multivitamin rather than any one of them.
    private static let micronutrientIDs: Set<String> = [
        "vitaminD", "vitaminC", "vitaminB12", "folate", "vitaminK2", "zinc", "iron",
        "magnesium", "calcium", "iodine", "selenium", "choline",
    ]

    /// The catalog entry the product as a whole is: its one known
    /// ingredient, a multivitamin when it lists four or more vitamins and
    /// minerals, otherwise its first known ingredient.
    static func mainEntry(of ingredients: [Ingredient]) -> SupplementCatalogEntry? {
        let ids = ingredients.compactMap(\.catalogID).reduce(into: [String]()) { ids, id in
            if !ids.contains(id) { ids.append(id) }
        }
        if ids.filter(micronutrientIDs.contains).count >= 4 { return SupplementCatalog.entry(id: "multivitamin") }
        return ids.lazy.compactMap(SupplementCatalog.entry(id:)).first
    }

    /// A supplement for the list from a scanned label: the printed name
    /// (or the catalog's when none was legible), the serving as its dose,
    /// and every ingredient kept for the daily totals.
    static func supplement(
        from label: Label,
        barcode: String?,
        locale: Locale,
        createdAt: Date = Date()
    ) -> Supplement {
        let entry = mainEntry(of: label.ingredients)
        let printed = [label.brand, label.productName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return Supplement(
            name: label.productName.flatMap { $0.isEmpty ? nil : printed } ?? entry?.name.text(locale) ?? printed,
            dose: doseText(label),
            symbol: entry?.symbol ?? Supplement.defaultSymbol,
            createdAt: createdAt,
            catalogID: entry?.id,
            ingredients: label.ingredients.map {
                SupplementIngredient(name: $0.name, catalogID: $0.catalogID, amount: $0.amount, unit: $0.unit)
            },
            servingsPerDay: label.servingsPerDay,
            barcode: barcode
        )
    }

    /// "2 capsules" or, with a single measured ingredient, "1 capsule ·
    /// 50 µg"; "× 2 a day" when the directions say more than one serving.
    static func doseText(_ label: Label) -> String {
        var parts: [String] = []
        if let serving = label.serving, !serving.isEmpty { parts.append(serving) }
        if label.ingredients.count == 1, let only = label.ingredients.first, let amount = only.amount, let unit = only.unit {
            parts.append("\(amount.formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
        }
        var text = parts.joined(separator: " · ")
        if let perDay = label.servingsPerDay, perDay > 1 {
            text += String(localized: " × \(Int(perDay)) a day", comment: "Appended to a supplement dose: servings per day")
        }
        return text
    }

    // MARK: - From a barcode product

    /// Catalog entries whose name or alias appears as whole words in a
    /// product name ("Omega-3 Fiskolja 1000 mg" → omega-3), longest match
    /// first so "vitamin d3" wins over a shorter key inside it.
    static func entries(inProductName name: String) -> [SupplementCatalogEntry] {
        let haystack = " " + SupplementCatalog.normalized(name)
            .replacingOccurrences(of: "[^\\p{L}\\p{N}-]+", with: " ", options: .regularExpression) + " "
        // "D3-vitamin" also reads as "d3 vitamin", so the alias "d3" matches.
        let spaced = haystack.replacingOccurrences(of: "-", with: " ")
        var found: [(entry: SupplementCatalogEntry, length: Int)] = []
        for entry in SupplementCatalog.all {
            let keys = ([entry.name.en, entry.name.sv] + entry.aliases).map(SupplementCatalog.normalized)
            let hits = keys.filter { haystack.contains(" \($0) ") || spaced.contains(" \($0) ") }
            if let longest = hits.map(\.count).max() {
                found.append((entry: entry, length: longest))
            }
        }
        return found.sorted { $0.length > $1.length }.map(\.entry)
    }

    /// A supplement from a barcode product's name, when the name says what
    /// it is. The dose is left to the user or a label photo.
    static func supplement(
        productName: String,
        brand: String?,
        barcode: String,
        locale: Locale,
        createdAt: Date = Date()
    ) -> Supplement? {
        guard let entry = entries(inProductName: productName).first else { return nil }
        let name = [brand, productName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return Supplement(
            name: name.isEmpty ? entry.name.text(locale) : name,
            symbol: entry.symbol,
            createdAt: createdAt,
            catalogID: entry.id,
            barcode: barcode
        )
    }

    // MARK: - Daily totals

    /// A nutrient the list gives more of a day than the adult upper limit.
    struct Excess: Identifiable, Equatable, Sendable {
        let catalogID: String
        let total: Double
        let limit: Double
        let unit: String
        let sources: [Supplement]
        /// The part of `total` from logged food, 0 when none counts.
        var fromFood: Double = 0
        var id: String { catalogID }
    }

    /// Limits that cover food and supplements together, mapped to the
    /// food log's nutrient. Magnesium and folic acid limits count
    /// supplements only, and the log doesn't carry the rest.
    static let totalIntakeNutrients: [String: MicronutrientEngine.Nutrient] = [
        "vitaminD": .vitaminD,
        "iron": .iron,
        "calcium": .calcium,
    ]

    /// Days with a stated amount needed before food counts toward a limit.
    static let minimumFoodDays = 3

    /// A typical day's intake from logged food for each total-intake
    /// limit: the average over the days whose foods state it, once there
    /// are `minimumFoodDays` of them. Foods that don't state a nutrient
    /// add nothing, so this is a floor, never an overestimate.
    static func foodIntake(_ days: [[MealEntry]]) -> [String: Double] {
        totalIntakeNutrients.reduce(into: [:]) { result, pair in
            let totals = days.compactMap { MicronutrientEngine.intake(of: pair.value, in: $0).total }
            guard totals.count >= minimumFoodDays else { return }
            result[pair.key] = totals.reduce(0, +) / Double(totals.count)
        }
    }

    /// Adult tolerable upper intake levels, in the unit the total is
    /// counted in (NIH ODS; EFSA where it is the lower). Food adds to the
    /// total only for `totalIntakeNutrients`.
    static let upperLimits: [String: (limit: Double, unit: String)] = [
        "vitaminD": (100, "µg"),
        "zinc": (40, "mg"),
        "iron": (45, "mg"),
        "magnesium": (350, "mg"),
        "vitaminC": (2000, "mg"),
        "selenium": (255, "µg"),
        "iodine": (600, "µg"),
        "calcium": (2500, "mg"),
        "folate": (1000, "µg"),
        "caffeine": (400, "mg"),
    ]

    /// Every nutrient with an upper limit that the list as a whole goes
    /// over in a day. Scanned ingredients count first; a supplement without
    /// any counts by the amount in its dose text ("25 µg").
    static func excesses(_ supplements: [Supplement], food: [String: Double] = [:]) -> [Excess] {
        var totals: [String: (total: Double, sources: [Supplement])] = [:]
        for supplement in supplements {
            let perDay = max(supplement.servingsPerDay ?? 1, 1)
            for (id, amount) in amounts(in: supplement) {
                var entry = totals[id] ?? (total: 0, sources: [])
                entry.total += amount * perDay
                if !entry.sources.contains(where: { $0.id == supplement.id }) { entry.sources.append(supplement) }
                totals[id] = entry
            }
        }
        return totals.compactMap { id, value -> Excess? in
            let fromFood = totalIntakeNutrients[id] == nil ? 0 : food[id] ?? 0
            guard let limit = upperLimits[id], value.total + fromFood > limit.limit else { return nil }
            return Excess(
                catalogID: id, total: value.total + fromFood, limit: limit.limit,
                unit: limit.unit, sources: value.sources, fromFood: fromFood
            )
        }
        .sorted { $0.catalogID < $1.catalogID }
    }

    /// One serving's amount of each limited nutrient, in that nutrient's
    /// counting unit.
    static func amounts(in supplement: Supplement) -> [(id: String, amount: Double)] {
        if let ingredients = supplement.ingredients, !ingredients.isEmpty {
            return ingredients.compactMap { ingredient in
                guard let id = ingredient.catalogID, let amount = ingredient.amount,
                      let converted = convert(amount, unit: ingredient.unit, for: id)
                else { return nil }
                return (id: id, amount: converted)
            }
        }
        guard let id = SupplementCatalog.entry(for: supplement)?.id,
              let parsed = parsedAmount(supplement.dose),
              let converted = convert(parsed.amount, unit: parsed.unit, for: id)
        else { return [] }
        return [(id: id, amount: converted)]
    }

    /// The first "number unit" in a dose text, reading "2 000 IE" as 2000
    /// IU and a decimal comma as a point.
    static func parsedAmount(_ dose: String) -> (amount: Double, unit: String)? {
        let joined = dose.replacingOccurrences(of: "(\\d)[\\s\\u00A0\\u202F,](\\d{3})(?!\\d)", with: "$1$2", options: .regularExpression)
        guard let range = joined.range(of: "(\\d+(?:[.,]\\d+)?)\\s*(µg|μg|mcg|ug|mg|g|IU|IE)\\b", options: .regularExpression)
        else { return nil }
        let match = String(joined[range])
        guard let numberRange = match.range(of: "\\d+(?:[.,]\\d+)?", options: .regularExpression),
              let amount = Double(match[numberRange].replacingOccurrences(of: ",", with: "."))
        else { return nil }
        let unit = match[numberRange.upperBound...].trimmingCharacters(in: .whitespaces)
        return (amount: amount, unit: unit)
    }

    /// `amount` in the unit `id` is counted in, or nil when the units
    /// don't convert (CFU, ml, or IU for anything but vitamin D).
    static func convert(_ amount: Double, unit: String?, for id: String) -> Double? {
        guard let target = upperLimits[id]?.unit, let unit else { return nil }
        let grams: Double
        switch unit.lowercased() {
        case "g": grams = amount
        case "mg": grams = amount / 1000
        case "µg", "μg", "mcg", "ug": grams = amount / 1_000_000
        case "iu", "ie":
            // Only vitamin D's IU has one fixed mass: 40 IU = 1 µg.
            guard id == "vitaminD" else { return nil }
            grams = amount / 40 / 1_000_000
        default: return nil
        }
        return target == "mg" ? grams * 1000 : grams * 1_000_000
    }
}
