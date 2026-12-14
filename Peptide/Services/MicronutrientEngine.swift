import Foundation

/// Sums a day's vitamins and minerals from its logged foods and sets
/// each against an adult daily reference value.
enum MicronutrientEngine {

    enum Unit: String, Sendable {
        case milligrams = "mg"
        case micrograms = "µg"

        var symbol: String { rawValue }
    }

    enum Nutrient: String, CaseIterable, Identifiable, Sendable {
        case sodium, potassium, iron, calcium, vitaminD, vitaminB12

        var id: Self { self }

        var keyPath: KeyPath<Micronutrients, Double?> {
            switch self {
            case .sodium:     return \Micronutrients.sodiumMg
            case .potassium:  return \Micronutrients.potassiumMg
            case .iron:       return \Micronutrients.ironMg
            case .calcium:    return \Micronutrients.calciumMg
            case .vitaminD:   return \Micronutrients.vitaminDUg
            case .vitaminB12: return \Micronutrients.vitaminB12Ug
            }
        }

        var unit: Unit {
            switch self {
            case .sodium, .potassium, .iron, .calcium: .milligrams
            case .vitaminD, .vitaminB12:               .micrograms
            }
        }

        /// Adult reference intake per day, from the Nordic Nutrition
        /// Recommendations 2023 except iron, which uses the EU label
        /// reference (14 mg) as a middle ground between the men's and
        /// women's values. Sodium is the 5 g-of-salt ceiling (WHO, NNR).
        var dailyReference: Double {
            switch self {
            case .sodium:     2_000
            case .potassium:  3_500
            case .iron:       14
            case .calcium:    950
            case .vitaminD:   10
            case .vitaminB12: 4
            }
        }

        /// Sodium is a ceiling to stay under, not a target to reach.
        var isLimit: Bool { self == .sodium }
    }

    struct Intake: Hashable, Sendable {
        let nutrient: Nutrient
        /// Sum over the foods that state this nutrient; nil when none do.
        let total: Double?
        /// Foods (or legacy meals without food detail) that don't state it.
        let missing: Int

        /// Share of the daily reference, unclamped: 1.4 is 140 %.
        var fraction: Double? {
            total.map { $0 / nutrient.dailyReference }
        }

        var isOverLimit: Bool {
            nutrient.isLimit && (fraction ?? 0) > 1
        }
    }

    /// One nutrient summed over a day's meals. A meal logged without food
    /// detail counts as one missing food, like the fiber card does.
    static func intake(of nutrient: Nutrient, in entries: [MealEntry]) -> Intake {
        var values: [Double] = []
        var missing = 0
        for entry in entries {
            guard let foods = entry.components, !foods.isEmpty else { missing += 1; continue }
            for food in foods {
                if let value = food.micronutrient(nutrient.keyPath) { values.append(value) } else { missing += 1 }
            }
        }
        let total = values.reduce(0, +)
        return Intake(nutrient: nutrient, total: values.isEmpty || !total.isFinite ? nil : total, missing: missing)
    }

    /// Every tracked nutrient, in display order.
    static func dailyIntakes(_ entries: [MealEntry]) -> [Intake] {
        Nutrient.allCases.map { intake(of: $0, in: entries) }
    }

    /// Fewest complete days before a weekly average says anything.
    static let minCompleteDays = 3
    /// Average below this share of the reference reads as a gap.
    static let lowShare = 0.7

    /// Nutrients the user is short of across `days` (one array of meals
    /// per day). Only fully logged days where every food states the
    /// nutrient count, so a half-logged day or foods without micronutrient
    /// data never read as a deficit. Sodium is a ceiling, never a gap.
    static func weeklyGaps(_ days: [[MealEntry]]) -> Set<Nutrient> {
        let logged = days.filter { $0.reduce(0) { $0 + $1.calories } >= AdaptiveTDEEEngine.minLoggedDayKcal }
        return Set(Nutrient.allCases.filter { nutrient in
            guard !nutrient.isLimit else { return false }
            let totals = logged.compactMap { meals -> Double? in
                let day = intake(of: nutrient, in: meals)
                return day.missing == 0 ? day.total : nil
            }
            guard totals.count >= minCompleteDays else { return false }
            let average = totals.reduce(0, +) / Double(totals.count)
            return average < nutrient.dailyReference * lowShare
        })
    }

    // MARK: - Weekly fiber

    /// Fewest of the last seven days that must be fully logged before the
    /// weekly fiber average says anything.
    static let minFiberDays = 5
    /// A weekly average under this many grams a day reads as low. Higher
    /// intakes, about 25 to 29 g, went with the lowest risk across the
    /// cohorts in Reynolds et al. 2019 (Lancet).
    static let lowFiberG = 25.0
    /// The weekly line shows on one day, then rests this many days.
    static let fiberLineRestDays = 7

    /// The average fiber a day across `days` (one array of meals per day),
    /// when it is under `threshold`: the user's fiber target, else
    /// `lowFiberG`. Only days with a full day's calories
    /// where every meal states its fiber count, and at least
    /// `minFiberDays` of them, so a gap in the labels never reads as a
    /// gap in the diet.
    static func lowWeeklyFiber(_ days: [[MealEntry]], threshold: Double = lowFiberG) -> Double? {
        let totals = days.compactMap { meals -> Double? in
            guard meals.reduce(0, { $0 + $1.calories }) >= AdaptiveTDEEEngine.minLoggedDayKcal else { return nil }
            let fiber = meals.map(\.fiberG)
            guard fiber.allSatisfy({ $0 != nil }) else { return nil }
            return fiber.compactMap { $0 }.reduce(0, +)
        }
        guard totals.count >= minFiberDays else { return nil }
        let average = totals.reduce(0, +) / Double(totals.count)
        return average < threshold ? average : nil
    }

    /// Whether the weekly fiber line may show today: never shown, shown
    /// earlier today, or last shown `fiberLineRestDays` or more days ago.
    static func fiberLineDue(shownOn: Date?, now: Date, calendar: Calendar) -> Bool {
        guard let shownOn else { return true }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: shownOn), to: calendar.startOfDay(for: now)).day ?? 0
        return days == 0 || days >= fiberLineRestDays
    }
}
