#if DEBUG
import SwiftUI

/// Screenshot runs only: `-editorGallery <id>` opens one edit sheet over the
/// app with sample values, so every editor can be captured the same way in
/// light, dark, Swedish and at accessibility sizes without walking the app
/// to reach it.
enum EditorGalleryFixture {
    /// Every sheet the gallery can open, in capture order.
    static let ids = [
        "custom-food", "edit-nutrition", "food-portion", "meal-description",
        "recipe-editor", "recipe-component", "replace-food", "fridge-item",
        "workout-saved", "custom-exercise", "journal-note", "journal-history",
        "lab-entry", "lab-scan", "protocol-note", "edit-today",
        "edit-biomarkers", "weigh-ins",
    ]

    static var requestedID: String? {
        guard UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled"),
              let id = UserDefaults.standard.string(forKey: "editorGallery"),
              ids.contains(id) else { return nil }
        return id
    }
}

/// Opens the requested sheet a moment after launch, once the first-launch
/// overlays have had their turn.
struct EditorGalleryPresenter: View {
    @State private var presentedID: EditorGalleryID?

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .task {
                guard let id = EditorGalleryFixture.requestedID else { return }
                try? await Task.sleep(for: .seconds(1.5))
                presentedID = EditorGalleryID(id: id)
            }
            .sheet(item: $presentedID) { item in
                EditorGallerySheet(id: item.id)
            }
    }
}

struct EditorGalleryID: Identifiable {
    let id: String
}

private struct EditorGallerySheet: View {
    let id: String

    @Environment(DataStore.self) private var dataStore
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @State private var layout = TodayLayout(order: [], hidden: ["weeklyRecap"])
    @State private var config = BiologyConfig(
        visibleBiomarkers: [.weight, .hrvBaseline, .rhrBaseline],
        hiddenBiomarkers: [.sleepBaseline]
    )
    @State private var mealText = ""

    private var swedish: Bool { locale.language.languageCode?.identifier == "sv" }

    var body: some View {
        sheet
            .accessibilityIdentifier("editor-gallery-\(id)")
    }

    @ViewBuilder
    private var sheet: some View {
        switch id {
        case "custom-food":
            CustomFoodEditorSheet(
                initial: CustomFood(
                    name: swedish ? "Kvarg vanilj" : "Vanilla quark",
                    brand: "Arla",
                    per100g: .init(calories: 64, proteinG: 10, carbsG: 4.5, fatG: 0.4, fiberG: 0, sugarsG: 4.1),
                    servingGrams: 200,
                    servingLabel: swedish ? "1 burk" : "1 tub"
                ),
                onSave: { _ in dismiss() },
                onCancel: { dismiss() },
                onDelete: { _ in dismiss() }
            )
        case "edit-nutrition":
            EditNutritionSheet(
                productName: swedish ? "Kycklinggryta" : "Chicken stew",
                initial: LoggableMeal(calories: 540, proteinG: 42, carbsG: 48, fatG: 18),
                onSave: { _ in dismiss() },
                onCancel: { dismiss() }
            )
        case "food-portion":
            FoodPortionEditor(component: sampleComponent) { _ in dismiss() }
        case "meal-description":
            MealDescriptionSheet(text: $mealText) { _ in dismiss() }
        case "recipe-editor":
            RecipeEditorSheet(
                initial: sampleRecipe,
                availableCustomFoods: dataStore.profile.customFoods,
                onSave: { _ in dismiss() },
                onDelete: { _ in dismiss() },
                onCancel: { dismiss() }
            )
        case "recipe-component":
            RecipeComponentEditorSheet(
                initial: sampleRecipe.components.first ?? Recipe.Component(
                    foodID: "custom:sample", cachedName: "Rice", portion: .grams(150)
                ),
                onSave: { _ in dismiss() },
                onDelete: { _ in dismiss() },
                onCancel: { dismiss() }
            )
        case "replace-food":
            ReplaceScannedFoodSheet(purpose: .add) { _, _ in dismiss() }
        case "fridge-item":
            FridgeItemEditor(
                product: FridgeProduct(name: swedish ? "Mellanmjölk" : "Semi-skimmed milk"),
                onClose: { dismiss() }
            )
        case "workout-saved":
            WorkoutSavedEditor(session: WorkoutRecapFixture.push(), unit: dataStore.profile.bodyMetrics.unit) { _ in dismiss() }
        case "custom-exercise":
            CustomExerciseEditorSheet { _ in dismiss() }
        case "journal-note":
            HealthJournalNoteSheet(
                entry: HealthJournalEntry(
                    day: Date(), mood: .good,
                    note: swedish ? "Sov bra, lätt i kroppen efter passet." : "Slept well, felt light after the session."
                )
            ) { _ in dismiss() }
        case "journal-history":
            HealthJournalHistorySheet()
        case "lab-entry":
            LabEntryEditor(
                initial: LabValue(date: Date().addingTimeInterval(-3 * 86_400), panel: .totalTestosterone, value: 21.4,
                                  source: "Werlabs"),
                sex: dataStore.profile.bodyMetrics.sex,
                onSave: { _ in dismiss() },
                onDelete: { _ in dismiss() },
                onCancel: { dismiss() }
            )
        case "lab-scan":
            NavigationStack {
                if let scan = sampleScan {
                    LabScanReviewView(scan: scan, sex: dataStore.profile.bodyMetrics.sex, history: []) { _ in dismiss() }
                }
            }
        case "protocol-note":
            ProtocolNoteEditorSheet(
                initial: ProtocolNote(protocolID: UUID(), body: swedish ? "Bättre sömn sedan i måndags." : "Sleeping better since Monday.", mood: 4),
                protocolName: "BPC-157",
                onSave: { _ in dismiss() },
                onDelete: { _ in dismiss() },
                onCancel: { dismiss() }
            )
        case "edit-today":
            EditTodaySheet(layout: $layout)
        case "edit-biomarkers":
            EditBiomarkersSheet(config: $config, isPro: false)
        case "weigh-ins":
            NavigationStack {
                WeighInListView(unit: dataStore.profile.bodyMetrics.unit)
            }
        default:
            EmptyView()
        }
    }

    private var sampleComponent: MealFoodComponent {
        MealFoodComponent(
            id: "rice", name: swedish ? "Jasminris, kokt" : "Jasmine rice, cooked", grams: 180,
            servingGrams: nil, servingLabel: nil,
            per100g: .init(calories: 130, proteinG: 2.7, carbsG: 28, fatG: 0.3, fiberG: 0.4, sugarsG: 0.1),
            sourceID: nil
        )
    }

    private var sampleRecipe: Recipe {
        let foods = dataStore.profile.customFoods.prefix(3)
        return Recipe(
            name: swedish ? "Kyckling och ris" : "Chicken and rice",
            note: swedish ? "Matlåda" : "Meal prep",
            components: foods.map { food in
                Recipe.Component(foodID: food.foodID, cachedName: food.name, portion: .grams(150))
            }
        )
    }

    private var sampleScan: LabReportEngine.Scan? {
        let json = """
        {"is_lab_report": true, "collected_on": "2026-12-01", "lab_name": "Werlabs", "markers": [
          {"name": "Testosteron", "value": 21.4, "unit": "nmol/L", "reference_low": 8.6, "reference_high": 29,
           "reference_text": null, "collected_on": null},
          {"name": "SHBG", "value": 38, "unit": "nmol/L", "reference_low": 18, "reference_high": 54,
           "reference_text": null, "collected_on": null},
          {"name": "Ferritin", "value": 112, "unit": "µg/L", "reference_low": 30, "reference_high": 400,
           "reference_text": null, "collected_on": null},
          {"name": "Vitamin D", "value": 68, "unit": "nmol/L", "reference_low": 50, "reference_high": 250,
           "reference_text": null, "collected_on": null}
        ]}
        """
        return try? JSONDecoder().decode(LabReportEngine.Scan.self, from: Data(json.utf8))
    }
}
#endif
