import Foundation

/// A packaged-food product resolved from a barcode lookup, normalized to
/// per-100g nutrition so portion math is one multiplication away.
///
/// Open Food Facts and other databases are inconsistent about which
/// fields they expose — some products have only per-serving values,
/// others only per-100g. `OpenFoodFactsService` rounds-trips into this
/// canonical shape so the UI layer never branches on data-source quirks.
struct ScannedProduct: Codable, Hashable, Sendable {

    /// The raw barcode the user scanned (digits only).
    let barcode: String

    /// Display name. Falls back to the brand or "Unknown product" when
    /// the upstream record is missing a product name.
    let name: String

    let brand: String?

    let imageURL: URL?

    /// Free-form serving label as printed on the package ("330 ml",
    /// "1 cookie (28 g)"). Shown in the portion picker as a hint.
    let servingSizeText: String?

    /// Grams in one serving, when known. Drives the "× servings" stepper.
    let servingGrams: Double?

    /// Grams in the whole package, when known. Drives the "log whole
    /// package" shortcut.
    let packageGrams: Double?

    /// Macronutrients per 100 grams of the product. Always populated —
    /// missing upstream fields collapse to 0 so portion math is total.
    let per100g: Nutriments

    /// Open Food Facts Nutri-Score letter (a–e). Optional metadata for
    /// the review card; not used in any computation.
    let nutriScore: String?

    /// NOVA processing classification (1–4). Optional metadata.
    let novaGroup: Int?

    /// ISO 8601 timestamp the upstream record was fetched. Stamped by
    /// the service so callers can show a "data updated" hint.
    let fetchedAt: Date

    /// True when the Open Food Facts record carried no energy and no
    /// macros at all, so `per100g` is zeros by default rather than a
    /// real zero-calorie label (water, plain tea), or when a label read
    /// missed energy or a macro row. Set at mapping time because the
    /// values alone cannot tell the two apart.
    var nutritionMissing = false

    /// True when Atlas AI read this product off its package because the
    /// database had no record, so a re-scan served from the cache keeps
    /// its "Read from the package" badge. Optional so cache entries
    /// written before it existed still decode.
    var readFromPackage: Bool?

    /// True for a drink — from Open Food Facts' beverage categories, a
    /// liquid net quantity, or Atlas AI calling it one — so the portion
    /// picker speaks millilitres. Optional so older cache entries decode.
    var isDrink: Bool?

    /// True when Open Food Facts had no product name and `name` is the
    /// brand or "Unknown product", so Atlas AI's identification may
    /// replace it. Optional so older cache entries decode.
    var nameMissing: Bool?

    /// Open Food Facts taxonomy tags ("en:energy-drinks"), general to
    /// specific, so a product nothing else names still gets a fitting
    /// picture. Optional so older cache entries decode.
    var categories: [String]? = nil

    /// True only for a record built from the Open Food Facts database, so
    /// label-only features (EU nutrition claims) skip own foods, OCR and AI
    /// reads that may share a real barcode. Optional so older cache entries
    /// decode, and read as not from the database.
    var fromFoodDatabase: Bool? = nil
}

extension ScannedProduct {

    struct Nutriments: Codable, Hashable, Sendable {
        let calories: Double
        let proteinG: Double
        let carbsG: Double
        let fatG: Double
        let fiberG: Double?
        let sugarsG: Double?
        /// Vitamins and minerals per 100 g. Optional with a nil default so
        /// foods, caches and meals stored before it existed still decode.
        var micros: Micronutrients? = nil

        static let zero = Nutriments(
            calories: 0, proteinG: 0, carbsG: 0, fatG: 0, fiberG: nil, sugarsG: nil
        )
    }

    /// How the user wants to log a portion of this product. The three
    /// modes are mutually exclusive — the UI shows whichever one is
    /// active and recalculates macros live as the user adjusts it.
    ///
    /// Codable so `Recipe.Component` (which carries a `Portion`) can
    /// auto-synthesise its Codable conformance — recipes round-trip
    /// through the profile sidecar JSON without a hand-rolled
    /// `init(from:)` per component.
    enum Portion: Hashable, Sendable, Codable {
        /// A raw weight in grams. Anchored to the per-100g nutrients.
        case grams(Double)
        /// A count of label servings. Requires `servingGrams` upstream.
        case servings(Double)
        /// The entire package. Requires `packageGrams` upstream.
        case wholePackage
        /// A count of packages other than one (half a bar, two cans).
        /// One package stays `.wholePackage`; see `ofPackages(_:)`.
        case packages(Double)
    }

    /// Macros rounded to the integer shape `MealEntry`
    /// expects. Returns nil when the requested portion mode needs a
    /// field the product doesn't have (e.g. `.servings` on a product
    /// with no per-serving weight).
    func loggable(for portion: Portion) -> LoggableMeal? {
        guard let grams = grams(for: portion), grams.isFinite, grams > 0 else { return nil }
        let multiplier = grams / 100.0
        guard [per100g.calories, per100g.proteinG, per100g.carbsG, per100g.fatG]
            .allSatisfy({ $0.isFinite && ($0 * multiplier).isFinite && abs($0 * multiplier) < Double(Int.max) }) else { return nil }
        return LoggableMeal(
            calories: roundedNonNegative(per100g.calories * multiplier),
            proteinG: roundedNonNegative(per100g.proteinG * multiplier),
            carbsG:   roundedNonNegative(per100g.carbsG * multiplier),
            fatG:     roundedNonNegative(per100g.fatG * multiplier),
            components: [MealFoodComponent(id: barcode, name: name, grams: grams, servingGrams: servingGrams,
                                           servingLabel: servingSizeText, per100g: per100g, sourceID: barcode,
                                           isDrink: isDrink)]
        )
    }

    /// Resolves a portion mode to a concrete weight in grams, or nil
    /// when the product is missing the field that mode depends on.
    func grams(for portion: Portion) -> Double? {
        switch portion {
        case .grams(let g):       return g
        case .servings(let s):    return servingGrams.map { $0 * s }
        case .wholePackage:       return packageGrams
        case .packages(let n):    return packageGrams.map { $0 * n }
        }
    }

    /// The portion mode the UI should preselect, applied in priority
    /// order: a known serving size, else the whole package when it's a
    /// reasonable single-meal size, else 100 g as the safe default.
    var defaultPortion: Portion {
        if servingGrams != nil { return .servings(1) }
        if wholePackageIsOneMeal { return .wholePackage }
        return .grams(100)
    }

    /// `remembered` when this product can weigh it, else the default. A
    /// portion remembered as "Package" can't log a My Foods copy, which
    /// has no package weight, and would open at 0 kcal with Add disabled.
    func startingPortion(remembered: Portion?) -> Portion {
        guard let remembered, grams(for: remembered) != nil else { return defaultPortion }
        return remembered
    }

    /// Grams in one serving, or in the whole package when that is a
    /// reasonable single meal. Nil for a 1 kg bag with no serving size,
    /// so nothing defaults to logging the entire package.
    var oneServingGrams: Double? {
        servingGrams ?? (wholePackageIsOneMeal ? packageGrams : nil)
    }

    /// A drink this light hydrates rather than feeds: water, sparkling
    /// or flavoured water, coffee, tea, zero sodas. Logging one also adds
    /// its volume to the day's water.
    var countsAsWater: Bool {
        isDrink == true && hasNutrition && per100g.calories <= Self.hydratingCaloriesPer100ml
    }

    static let hydratingCaloriesPer100ml: Double = 20

    /// Millilitres of water a log of `portion` adds, or nil when this
    /// isn't a hydrating drink.
    func waterMillilitres(for portion: Portion) -> Double? {
        guard countsAsWater, let ml = grams(for: portion), ml.isFinite, ml > 0 else { return nil }
        return ml
    }

    private var wholePackageIsOneMeal: Bool {
        guard let pkg = packageGrams else { return false }
        return pkg <= 500
    }

    /// False when the record has no energy and no macros at all. Crowd
    /// Open Food Facts entries often lack them, and the missing fields
    /// collapse to 0 — logging one would add a silent 0 kcal row. A
    /// record that states 0 (water) still counts as having nutrition.
    var hasNutrition: Bool { !nutritionMissing }

    private func roundedNonNegative(_ value: Double) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        return Int(value.rounded())
    }
}

extension ScannedProduct.Portion {
    /// Canonical case-discriminator helpers. Previously BarcodeScanFlow
    /// and FoodLibraryFlow each carried a private file-scoped
    /// extension with the same logic under slightly different names
    /// (`isServings` vs `isServingsCase`). Consolidated here so the
    /// two scanners read from the same source.
    var isServings: Bool {
        if case .servings = self { return true }
        return false
    }

    var isGrams: Bool {
        if case .grams = self { return true }
        return false
    }

    /// Packages counted, or nil for a gram or serving portion.
    var packageCount: Double? {
        switch self {
        case .wholePackage: 1
        case .packages(let n): n
        case .grams, .servings: nil
        }
    }

    /// A package count as a portion: exactly one is `.wholePackage`, so
    /// history and recipes saved before counts existed still match.
    static func ofPackages(_ count: Double) -> Self {
        count == 1 ? .wholePackage : .packages(count)
    }
}

/// Integer-rounded macros in the exact shape `MealEntry`
/// accepts. Decoupled from `MealScannerService.MealEstimate` because the
/// barcode flow doesn't have a confidence score or model-generated name.
struct LoggableMeal: Hashable, Sendable {
    let calories: Int
    let proteinG: Int
    let carbsG: Int
    let fatG: Int
    var components: [MealFoodComponent]? = nil
}

extension ScannedProduct {
    /// Open Food Facts is crowd-sourced and has carried weights such as
    /// 1e30; `Int(grams)` traps on those, so no weight above this is kept.
    static let maxPlausibleGrams = 100_000.0

    /// The product with any absurd serving or package weight dropped.
    /// Applied when reading the cache, so entries stored before the bound
    /// existed never reach the UI with a poisoned value.
    func sanitizingWeights() -> ScannedProduct {
        func bounded(_ grams: Double?) -> Double? {
            grams.flatMap { $0.isFinite && $0 > 0 && $0 <= Self.maxPlausibleGrams ? $0 : nil }
        }
        guard bounded(servingGrams) != servingGrams || bounded(packageGrams) != packageGrams else { return self }
        return ScannedProduct(
            barcode: barcode, name: name, brand: brand, imageURL: imageURL,
            servingSizeText: servingSizeText,
            servingGrams: bounded(servingGrams), packageGrams: bounded(packageGrams),
            per100g: per100g, nutriScore: nutriScore, novaGroup: novaGroup,
            fetchedAt: fetchedAt, nutritionMissing: nutritionMissing,
            readFromPackage: readFromPackage, isDrink: isDrink,
            nameMissing: nameMissing, categories: categories
        )
    }
}
