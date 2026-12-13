#if DEBUG
import UIKit

/// Screenshot runs only: today's breakfast as Isac logged it, a photo
/// scanned fast-food meal (shows its photo), a McFlurry logged without a
/// kept photo (ice-cream artwork) and a described meal named for the
/// occasion (artwork from its biggest food).
@MainActor
enum MealPhotoFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--meal-photo-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    private static var isSeeded = false

    static func seedIfRequested(in dataStore: DataStore, swedish: Bool) {
        guard isRequested, !isSeeded else { return }
        isSeeded = true
        let morning = Calendar.current.date(bySettingHour: 8, minute: 4, second: 0, of: Date()) ?? Date()
        let date = min(morning, Date())

        let deal = entry(swedish ? "Meal Deal Dubbel Cheeseburgare Mellanmeny" : "Double Cheeseburger Medium Meal",
                         date: date, foods: [
                            food(swedish ? "Dubbel cheeseburgare" : "Double cheeseburger", grams: 165, 270),
                            food(swedish ? "Mellan pommes frites" : "Medium fries", grams: 110, 300),
                            food("Fanta Exotic", grams: 400, 38),
                         ])
        if let photo = UIImage(named: "recipe-prep-burgers-fries-burger-sauce") {
            MealPhotoStore.shared.save(photo, for: [deal.id])
        }
        let flurry = entry(swedish ? "McFlurry med Smarties" : "McFlurry with Smarties", date: date.addingTimeInterval(180),
                           foods: [food("McFlurry", grams: 185, 180)])
        let described = entry(swedish ? "Kvällsmeny" : "Evening order", date: date.addingTimeInterval(360),
                              foods: [food(swedish ? "Dipsås" : "Dip", grams: 25, 300),
                                      food("Chicken McNuggets", grams: 120, 250)])
        for meal in [deal, flurry, described] { dataStore.logMealEntry(meal) }
    }

    private static func food(_ name: String, grams: Double, _ kcal: Double) -> MealFoodComponent {
        MealFoodComponent(
            id: name, name: name, grams: grams, servingGrams: nil, servingLabel: nil,
            per100g: .init(calories: kcal, proteinG: 8, carbsG: 25, fatG: 10, fiberG: 1, sugarsG: 5),
            sourceID: nil
        )
    }

    private static func entry(_ name: String, date: Date, foods: [MealFoodComponent]) -> MealEntry {
        let totals = MealFoodComponent.totals(foods) ?? LoggableMeal(calories: 0, proteinG: 0, carbsG: 0, fatG: 0)
        return MealEntry(date: date, category: .breakfast, name: name, calories: totals.calories,
                         proteinG: totals.proteinG, carbsG: totals.carbsG, fatG: totals.fatG,
                         source: .photo, components: foods)
    }
}
#endif
