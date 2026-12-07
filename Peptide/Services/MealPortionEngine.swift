import Foundation

/// How much of a food a diary entry holds, said the way a person counts
/// it: "3 pcs · 180 g" for three sausages, "330 mL" for a can of soda.
///
/// Every log path (photo, barcode, My Foods, search) stores the amount as
/// grams plus the food's one serving, so the count is grams over serving
/// times the pieces that serving names. A photo scan from before the
/// scanner reported pieces stored three sausages as one serving labelled
/// "3 sausages"; the label's leading count recovers those.
enum MealPortionEngine {
    struct Portion: Equatable {
        enum Unit: Equatable {
            /// Food pieces: sausages, slices, cookies.
            case pieces
            /// Servings of a container or unnamed amount: bowls, cans,
            /// "1 serving", a label serving with no words.
            case servings
        }

        /// How many, to the nearest half; nil when it is one.
        let count: Double?
        var unit: Unit = .pieces
        let grams: Double
        let isDrink: Bool
    }

    /// The portion of a single-food entry. Nil for combined meals and for
    /// entries logged before foods kept their amounts.
    static func portion(of entry: MealEntry) -> Portion? {
        guard let components = entry.components, components.count == 1, let food = components.first,
              food.grams.isFinite, food.grams > 0 else { return nil }
        let unit: Portion.Unit = food.servingLabel.map(namesPieces) == true ? .pieces : .servings
        let count = pieces(grams: food.grams, servingGrams: food.servingGrams,
                           servingLabel: unit == .pieces ? food.servingLabel : nil)
        return Portion(count: count.flatMap { $0 > 1 ? $0 : nil }, unit: unit,
                       grams: food.grams, isDrink: food.isDrink == true)
    }

    /// Whether a serving label counts food pieces ("3 korvar", "1 slice")
    /// rather than a container or a plain serving ("1 bowl", "1 burk
    /// (33 cl)", "1 portion"), which two of are "2 servings", not "2 pcs".
    static func namesPieces(_ label: String) -> Bool {
        guard leadingCount(in: label) != nil else { return false }
        let words = label.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        return !words.contains(where: containerWords.contains)
    }

    /// Whole pieces `grams` holds, to the nearest half: servings eaten
    /// times the count one serving's label names ("3 sausages" is three,
    /// "1 can (330 ml)" is one). Nil without a serving, or when the amount
    /// is off any half-piece, as a hand-typed 137 g is.
    static func pieces(grams: Double, servingGrams: Double?, servingLabel: String?) -> Double? {
        guard let servingGrams, servingGrams > 0, grams.isFinite, grams > 0 else { return nil }
        let perServing = servingLabel.flatMap(leadingCount) ?? 1
        let exact = grams / servingGrams * Double(perServing)
        let halves = (exact * 2).rounded() / 2
        guard halves >= 0.5, abs(exact - halves) <= halves * 0.03 else { return nil }
        return halves
    }

    /// The count a portion label starts with: "3 korvar" and "2 slices"
    /// give 3 and 2. Nil when the number is an amount ("330 ml",
    /// "150 g", "2 msk") or the label has no count.
    static func leadingCount(in label: String) -> Int? {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digits = text.prefix { $0.isNumber }
        guard let count = Int(digits), (1...maxPieces).contains(count) else { return nil }
        // The word must follow the number directly, so "1,5 dl" and
        // "1/2 pizza" are not read as one piece.
        let rest = text.dropFirst(digits.count).drop { $0 == " " || $0 == "x" || $0 == "×" }
        let word = rest.prefix { $0.isLetter }
        guard !word.isEmpty, !amountUnits.contains(String(word)) else { return nil }
        return count
    }

    /// The diary's read-out: "3 pcs · 180 g", or just "180 g".
    static func text(for portion: Portion) -> String {
        let amount = Int(portion.grams.rounded())
        let amountText = portion.isDrink
            ? String(localized: "\(amount) mL", comment: "Diary row: a drink's amount in millilitres")
            : String(localized: "\(amount) g", comment: "Diary row: a food's amount in grams")
        guard let value = portion.count else { return amountText }
        let count = value.formatted(.number.precision(.fractionLength(0...1)))
        switch portion.unit {
        case .pieces:
            return String(localized: "\(count) pcs · \(amountText)",
                          comment: "Diary row: how many pieces were eaten and their weight, e.g. 3 pcs · 180 g")
        case .servings:
            return String(localized: "\(count) servings · \(amountText)",
                          comment: "Diary row: how many servings were eaten and their weight, e.g. 2 servings · 700 g")
        }
    }

    /// Past this a "number" in a label is a weight, not a count.
    private static let maxPieces = 50

    /// Serving words that hold food rather than being it, in English and
    /// Swedish, singular and plural.
    private static let containerWords: Set<String> = [
        "bowl", "bowls", "plate", "plates", "serving", "servings", "portion", "portions", "glass", "glasses",
        "cup", "cups", "mug", "mugs", "can", "cans", "bottle", "bottles", "pot", "pots", "jar", "jars",
        "pack", "packs", "package", "packages", "bag", "bags", "box", "boxes", "carton", "cartons", "tub", "tubs",
        "skål", "skålar", "tallrik", "tallrikar", "portioner", "glas", "kopp", "koppar", "mugg", "muggar",
        "burk", "burkar", "flaska", "flaskor", "påse", "påsar", "förpackning", "förpackningar", "paket",
        "låda", "lådor", "bägare", "dl", "liter",
    ]

    /// Words after a number that make it an amount rather than pieces.
    private static let amountUnits: Set<String> = [
        "g", "gr", "gram", "grams", "kg", "mg", "µg", "ml", "cl", "dl", "l", "oz", "lb", "lbs",
        "kcal", "cal", "kj", "msk", "tsk", "krm", "tbsp", "tsp", "cup", "cups", "liter", "litre", "liters",
        "litres", "milliliter", "millilitre", "milliliters", "millilitres", "procent", "percent",
    ]
}
