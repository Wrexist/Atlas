#if DEBUG
import UIKit

/// Screenshot runs only: `--food-pictures-fixture` logs a breakfast that
/// shows every kind of diary picture: a meal scanned from a photo (the
/// photo itself, cut out), fast food read from its name (McFlurry, a
/// cheeseburger meal), and a food nothing names (a neutral glyph).
/// A simulator has no camera, so a recipe photo stands in for the user's.
@MainActor
enum FoodPicturesFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--food-pictures-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    private static var isSeeded = false

    static func seedIfRequested(in dataStore: DataStore, swedish: Bool) async {
        guard isRequested, !isSeeded else { return }
        isSeeded = true
        let calendar = Calendar.current
        func at(_ hour: Int, _ minute: Int) -> Date {
            min(calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date(), Date())
        }
        let scanned = MealEntry(
            date: at(7, 42), category: .breakfast,
            name: swedish ? "Kycklingburgare med coleslaw" : "Chicken burger with coleslaw",
            calories: 610, proteinG: 41, carbsG: 52, fatG: 24, source: .photo
        )
        let entries = [
            scanned,
            MealEntry(date: at(7, 44), category: .breakfast,
                      name: swedish ? "Meal Deal Dubbel Cheeseburgare Mellan" : "Double Cheeseburger Meal Deal Medium",
                      calories: 1165, proteinG: 40, carbsG: 106, fatG: 64, source: .manual),
            MealEntry(date: at(7, 47), category: .breakfast,
                      name: swedish ? "McFlurry med Smarties" : "McFlurry with Smarties",
                      calories: 333, proteinG: 7, carbsG: 50, fatG: 11, source: .manual),
            MealEntry(date: at(7, 50), category: .breakfast,
                      name: swedish ? "Mormors specialare" : "Grandma's special",
                      calories: 420, proteinG: 18, carbsG: 38, fatG: 20, source: .manual),
        ]
        // The photo first, so the row finds it on its first render.
        if let photo = UIImage(named: "recipe-chicken-burger-coleslaw") {
            await MealPhotoStore.shared.keep(photo, for: scanned.id)
        }
        for entry in entries { dataStore.logMealEntry(entry) }
    }
}
#endif
