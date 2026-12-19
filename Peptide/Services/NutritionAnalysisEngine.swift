import Foundation

/// The nerdier read of a logged day: protein per kilo and per eating
/// occasion, the energy split between the macros, fibre density, and how
/// much of the day rests on label data versus estimates. Every figure is
/// worked out only from what was logged and says what it is based on.
enum NutritionAnalysisEngine {

    // MARK: - Protein

    /// Protein per eating occasion that maximises muscle protein
    /// synthesis, with a margin (Schoenfeld & Aragon 2018, JISSN).
    static let proteinPerKgPerOccasion = 0.4
    /// Rows logged this close together count as one eating occasion, so
    /// a breakfast logged as three foods is one meal.
    static let occasionGap: TimeInterval = 45 * 60
    /// Rows under this many kcal (a coffee, a glass of water) are not an
    /// eating occasion of their own.
    static let minOccasionKcal = 50

    struct Occasion: Equatable, Sendable {
        let start: Date
        let proteinG: Int
    }

    struct Protein: Equatable, Sendable {
        let totalG: Int
        let perKg: Double
        /// The per-occasion dose in whole grams for this body weight, the
        /// same figure the card shows.
        let doseG: Int
        let occasions: [Occasion]

        var occasionsHittingDose: Int {
            occasions.filter { $0.proteinG >= doseG }.count
        }

        /// Longest gap between two occasions that reached the dose; nil
        /// with fewer than two.
        var longestGapBetweenDoses: TimeInterval? {
            let starts = occasions.filter { $0.proteinG >= doseG }.map(\.start)
            guard starts.count > 1 else { return nil }
            return zip(starts, starts.dropFirst()).map { $1.timeIntervalSince($0) }.max()
        }
    }

    /// Nil without a body weight or without anything logged.
    static func protein(_ entries: [MealEntry], weightKg: Double?) -> Protein? {
        guard let weightKg, weightKg.isFinite, weightKg > 0, !entries.isEmpty else { return nil }
        let total = entries.reduce(0) { $0 + max(0, $1.proteinG) }
        return Protein(
            totalG: total,
            perKg: Double(total) / weightKg,
            doseG: Int((weightKg * proteinPerKgPerOccasion).rounded()),
            occasions: occasions(entries)
        )
    }

    /// Entries grouped into eating occasions by time: a row starts a new
    /// occasion when it comes more than `occasionGap` after the last one.
    /// Rows under `minOccasionKcal` are left out.
    static func occasions(_ entries: [MealEntry]) -> [Occasion] {
        var result: [(start: Date, last: Date, protein: Int)] = []
        for entry in entries.filter({ $0.calories >= minOccasionKcal }).sorted(by: { $0.date < $1.date }) {
            if let current = result.last, entry.date.timeIntervalSince(current.last) <= occasionGap {
                result[result.count - 1] = (current.start, entry.date, current.protein + max(0, entry.proteinG))
            } else {
                result.append((entry.date, entry.date, max(0, entry.proteinG)))
            }
        }
        return result.map { Occasion(start: $0.start, proteinG: $0.protein) }
    }

    // MARK: - Energy split

    struct EnergySplit: Equatable, Sendable {
        let protein: Double
        let carbs: Double
        let fat: Double
    }

    /// Each macro's share of the energy the three macros carry (4/4/9 kcal
    /// per gram). Works on every entry, legacy ones too. Nil when empty.
    static func energySplit(_ entries: [MealEntry]) -> EnergySplit? {
        let protein = Double(entries.reduce(0) { $0 + max(0, $1.proteinG) }) * 4
        let carbs = Double(entries.reduce(0) { $0 + max(0, $1.carbsG) }) * 4
        let fat = Double(entries.reduce(0) { $0 + max(0, $1.fatG) }) * 9
        let total = protein + carbs + fat
        guard total > 0, total.isFinite else { return nil }
        return EnergySplit(protein: protein / total, carbs: carbs / total, fat: fat / total)
    }

    // MARK: - Fibre density

    struct FibreDensity: Equatable, Sendable {
        let gramsPer1000Kcal: Double
        let countedFoods: Int
        let missingFoods: Int
    }

    /// Fibre per 1000 kcal over the foods that state their fibre, so an
    /// unlabelled food never dilutes it. Nil when none do.
    static func fibreDensity(_ entries: [MealEntry]) -> FibreDensity? {
        var fibre = 0.0, kcal = 0.0, counted = 0, missing = 0
        for entry in entries {
            guard let foods = entry.components, !foods.isEmpty else { missing += 1; continue }
            for food in foods {
                guard
                    let grams = food.fiberG,
                    let energy = NutritionFactsEngine.amount(.energy, per100g: food.per100g, grams: food.grams),
                    energy > 0
                else { missing += 1; continue }
                fibre += grams
                kcal += energy
                counted += 1
            }
        }
        guard counted > 0, kcal > 0, fibre.isFinite else { return nil }
        return FibreDensity(gramsPer1000Kcal: fibre / kcal * 1000, countedFoods: counted, missingFoods: missing)
    }

    // MARK: - Data confidence

    /// Where a logged entry's numbers came from, in display order.
    enum Basis: CaseIterable, Sendable {
        /// Barcode or Open Food Facts.
        case label
        /// The user's own saved foods.
        case ownFood
        /// AI estimate from a photo.
        case estimate
        /// Typed in by hand.
        case manual
    }

    /// Each basis' share of the day's logged kcal; a basis with nothing
    /// logged is absent. Nil when nothing with energy is logged.
    static func dataBasis(_ entries: [MealEntry]) -> [Basis: Double]? {
        var kcal: [Basis: Double] = [:]
        for entry in entries where entry.calories > 0 {
            kcal[basis(of: entry.source), default: 0] += Double(entry.calories)
        }
        let total = kcal.values.reduce(0, +)
        guard total > 0 else { return nil }
        return kcal.mapValues { $0 / total }
    }

    /// Shares as whole percents that add up to exactly 100: each is
    /// rounded down, and the points left over go to the largest remainders,
    /// so 22 + 44 + 33 never reads as a 99 % day.
    static func wholePercents<Key: Hashable>(_ shares: [Key: Double]) -> [Key: Int] {
        let total = shares.values.reduce(0, +)
        guard total > 0 else { return [:] }
        let exact = shares.mapValues { $0 / total * 100 }
        var result = exact.mapValues { Int($0.rounded(.down)) }
        let leftover = 100 - result.values.reduce(0, +)
        let byRemainder = exact.sorted { ($0.value - $0.value.rounded(.down)) > ($1.value - $1.value.rounded(.down)) }
        for (key, _) in byRemainder.prefix(leftover) { result[key, default: 0] += 1 }
        return result
    }

    static func basis(of source: MealSource) -> Basis {
        switch source {
        case .openFoodFacts: .label
        case .custom: .ownFood
        case .photo: .estimate
        case .manual: .manual
        }
    }
}
