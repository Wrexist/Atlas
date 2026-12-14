import Foundation

/// How one meal moves energy over the hours after it: when its calories
/// leave the stomach and are taken up, the dip that can follow a big rise
/// in blood sugar, and the drowsy spell a large meal brings. Pure, so the
/// energy model and its tests share one description of a meal.
///
/// The shapes and timings follow the digestion research; the point sizes
/// are this app's calibration on a 0–100 energy scale, which no study
/// measures directly.
/// - Stomach emptying runs at roughly 2–3 kcal a minute after a short lag
///   for solids, so the meal's size sets most of its length; fat and
///   fibre stretch it a little more, drinks go faster
///   (Hunt & Stubbs 1975, J Physiol 245:209).
/// - Carbohydrate gives no energy lift: within the first hour it, if
///   anything, raises fatigue (Mantantzis et al. 2019, Neurosci Biobehav
///   Rev 101:45). Big glucose rises are often followed 2–4 hours later by
///   a dip below baseline that brings hunger and lower energy; protein,
///   fat and fibre flatten the rise (Wyatt et al. 2021, Nat Metab 3:523).
/// - Large meals make people sleepier for 1–3 hours, more so when rich
///   in fat, and more in the early afternoon when the body clock already
///   dips (Wells et al. 1997; Reyner et al. 2012; Monk 2005).
enum MealDigestionEngine {

    struct Meal: Hashable, Sendable {
        let date: Date
        let calories: Int
        var carbsG: Double = 0
        var proteinG: Double = 0
        var fatG: Double = 0
        /// Nil when the log doesn't know; a typical mixed meal is assumed.
        var fiberG: Double?
        /// Drinks skip the solid lag and leave the stomach faster.
        var isDrink = false
        /// Grams of fast carbohydrate from what the meal's foods are (see
        /// `GlycemicIndexEngine`); nil uses the mixed-meal share.
        var fastCarbsG: Double?
    }

    // MARK: - Tuning

    /// Entries below this (water, black coffee, diet soda) aren't food.
    static let minimumCalories = 20
    /// Solids sit in the stomach this long before emptying starts.
    static let solidLag: TimeInterval = 15 * 60
    /// Emptying minutes: `base + perKcal × kcal`, stretched by `slowdown`.
    /// A 600 kcal mixed meal is taken up over about three and a half hours.
    static let emptyingBaseMinutes = 60.0
    static let emptyingMinutesPerKcal = 0.2
    static let drinkBaseMinutes = 20.0
    static let drinkMinutesPerKcal = 0.25
    static let minimumAbsorptionMinutes = 20.0
    /// Fibre when the log has none: a mixed diet's ~1 g per 100 kcal.
    static let typicalFiberPer100Kcal = 1.0
    /// Share of carbohydrate that reaches the blood fast. Starch in bread,
    /// rice and potatoes is as quick as most sugars, so both count alike;
    /// drinks are quicker still.
    static let fastShare = 0.6
    static let drinkFastShare = 0.8
    /// The glucose dip, in points, from the meal's flattened fast load.
    static let dipFreeGrams = 15.0
    static let dipPerGram = 1.0 / 10
    static let maxDip = 3.0
    /// Drowsiness grows with the meal's size against a usual meal.
    static let usualMealShareOfDay = 0.25
    static let fallbackUsualMeal = 650.0
    static let minimumUsualMeal = 500.0
    static let slumpFreeRatio = 0.6
    static let slumpPerRatio = 5.0
    static let slumpFatWeight = 0.6
    static let maxSlump = 8.0
    /// The early-afternoon body-clock dip that adds to a meal's slump.
    static let afternoonHours = 12.5..<16.0
    static let afternoonBoost = 1.2
    /// Drinks this small bring no slump.
    static let slumpFreeDrinkCalories = 300

    static func isFood(_ meal: Meal) -> Bool {
        meal.calories >= minimumCalories
    }

    // MARK: - Absorption

    /// When the meal's calories are being taken up.
    static func absorption(_ meal: Meal) -> DateInterval {
        let lag = meal.isDrink ? 0 : solidLag
        let minutes = meal.isDrink
            ? drinkBaseMinutes + drinkMinutesPerKcal * Double(meal.calories)
            : (emptyingBaseMinutes + emptyingMinutesPerKcal * Double(meal.calories)) * slowdown(meal)
        return DateInterval(start: meal.date.addingTimeInterval(lag), duration: max(minimumAbsorptionMinutes, minutes) * 60)
    }

    /// Calories taken up within the window, spread evenly over absorption.
    static func absorbedCalories(_ meal: Meal, in window: Range<Date>) -> Double {
        let span = absorption(meal)
        let start = max(span.start, window.lowerBound)
        let end = min(span.end, window.upperBound)
        guard end > start else { return 0 }
        return Double(meal.calories) * end.timeIntervalSince(start) / span.duration
    }

    /// Calories still to be taken up after `date`.
    static func remainingCalories(_ meal: Meal, after date: Date) -> Double {
        let span = absorption(meal)
        guard span.end > date else { return 0 }
        return absorbedCalories(meal, in: max(date, span.start)..<span.end)
    }

    // MARK: - Blood sugar

    /// Grams of carbohydrate that hit the blood fast, after protein, fat
    /// and fibre have flattened them. Fibre isn't subtracted from carbs:
    /// EU labels already leave it out.
    static func fastLoad(_ meal: Meal) -> Double {
        let fast = meal.fastCarbsG ?? (meal.isDrink ? drinkFastShare : fastShare) * meal.carbsG
        let blunt = 1 / (1 + 0.015 * meal.proteinG + 0.02 * meal.fatG + 0.04 * fiberGrams(meal))
        return fast * blunt
    }

    /// Points the glucose dip takes at `date`: nothing for the first hour
    /// and a half, deepest around two and a half hours, gone by three and
    /// a half (a little later for slow meals).
    static func sugarDip(_ meal: Meal, at date: Date) -> Double {
        let dip = min(maxDip, max(0, fastLoad(meal) - dipFreeGrams) * dipPerGram)
        guard dip > 0 else { return 0 }
        let pace = meal.isDrink ? 1.0 : slowdown(meal)
        let minutes = date.timeIntervalSince(meal.date) / 60
        return dip * bell(minutes, start: 90 * pace, centre: 150 * pace, end: 210 * pace)
    }

    // MARK: - Drowsiness

    /// Points a large meal's drowsy spell takes at `date`.
    static func slump(_ meal: Meal, at date: Date, calorieTarget: Int?, calendar: Calendar) -> Double {
        if meal.isDrink, meal.calories < slumpFreeDrinkCalories { return 0 }
        // A cutting target doesn't make a normal lunch a feast.
        let usual = max(minimumUsualMeal, calorieTarget.map { Double($0) * usualMealShareOfDay } ?? fallbackUsualMeal)
        let ratio = Double(meal.calories) / usual
        var size = max(0, ratio - slumpFreeRatio) * slumpPerRatio * (1 + slumpFatWeight * fatShareOfCalories(meal))
        guard size > 0 else { return 0 }
        let pace = slowdown(meal)
        let peak = 75 * pace, end = 200 * pace
        if afternoonHours.contains(localHour(meal.date.addingTimeInterval(peak * 60), calendar: calendar)) {
            size *= afternoonBoost
        }
        let minutes = date.timeIntervalSince(meal.date) / 60
        return min(maxSlump, size) * triangle(minutes, rise: peak, end: end)
    }

    // MARK: - Helpers

    /// How much fat and fibre stretch the meal's timings, 1…1.4. Size is
    /// already the main brake, so these add only a little.
    static func slowdown(_ meal: Meal) -> Double {
        min(1.4, 1 + 0.25 * fatShareOfCalories(meal) + 0.01 * fiberGrams(meal))
    }

    static func fiberGrams(_ meal: Meal) -> Double {
        meal.fiberG ?? (meal.isDrink ? 0 : typicalFiberPer100Kcal * Double(meal.calories) / 100)
    }

    static func fatShareOfCalories(_ meal: Meal) -> Double {
        guard meal.calories > 0 else { return 0 }
        return min(1, 9 * meal.fatG / Double(meal.calories))
    }

    private static func localHour(_ date: Date, calendar: Calendar) -> Double {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
    }

    /// 0 → 1 at `rise`, back to 0 at `end`.
    private static func triangle(_ x: Double, rise: Double, end: Double) -> Double {
        guard x > 0, x < end, rise > 0, end > rise else { return 0 }
        return x <= rise ? x / rise : (end - x) / (end - rise)
    }

    /// A smooth hump, 0 at both ends and 1 at the centre.
    private static func bell(_ x: Double, start: Double, centre: Double, end: Double) -> Double {
        guard x > start, x < end else { return 0 }
        let t = x <= centre ? (x - start) / (centre - start) : (end - x) / (end - centre)
        return (1 - cos(t * .pi)) / 2
    }
}
