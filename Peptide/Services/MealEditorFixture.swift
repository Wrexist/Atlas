#if DEBUG
import Foundation

/// Screenshot runs only: opens "Edit meal" on a three-food photo dinner,
/// so the food rows (stepper, cross, Add food) can be captured.
@MainActor
enum MealEditorFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--meal-editor-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    private static var isShown = false

    /// The dinner, once per launch, so closing the sheet doesn't reopen it.
    static func entryIfRequested(swedish: Bool) -> MealEntry? {
        guard isRequested, !isShown else { return nil }
        isShown = true
        func food(_ id: String, _ sv: String, _ en: String, grams: Double,
                  _ kcal: Double, _ protein: Double, _ carbs: Double, _ fat: Double) -> MealFoodComponent {
            MealFoodComponent(
                id: id, name: swedish ? sv : en, grams: grams, servingGrams: nil, servingLabel: nil,
                per100g: .init(calories: kcal, proteinG: protein, carbsG: carbs, fatG: fat, fiberG: 0.5, sugarsG: 2),
                sourceID: nil
            )
        }
        let foods = [
            food("steak", "Stekt nötkött (biff)", "Pan-fried beef steak", grams: 180, 190, 26, 0, 9.5),
            food("tomatoes", "Körsbärstomater med lök och basilika", "Cherry tomatoes with onion and basil",
                 grams: 110, 45, 1.2, 6, 2),
            food("sauce", "Mörk sås (balsamico-/rödvinssås)", "Dark sauce (balsamic and red wine)", grams: 40, 120, 1, 12, 7),
        ]
        let totals = MealFoodComponent.totals(foods) ?? LoggableMeal(calories: 0, proteinG: 0, carbsG: 0, fatG: 0)
        let date = Calendar.current.date(bySettingHour: 18, minute: 53, second: 0, of: Date()) ?? Date()
        return MealEntry(
            date: min(date, Date()), category: .dinner,
            name: swedish ? "Biff med tomatsallad och sås" : "Steak with tomato salad and sauce",
            calories: totals.calories, proteinG: totals.proteinG, carbsG: totals.carbsG, fatG: totals.fatG,
            source: .photo, components: foods
        )
    }
}
#endif
