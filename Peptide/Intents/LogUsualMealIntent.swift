import AppIntents

/// "Log my usual in Atlas": copies the meal the user usually has at this
/// time of day, the same one the meal reminder's "Log my usual" copies,
/// without opening the app.
struct LogUsualMealIntent: AppIntent {
    static let title: LocalizedStringResource = "Log my usual meal"

    static let description = IntentDescription(
        "Logs the meal you usually have at this time of day: breakfast, lunch or dinner, from the last four weeks.",
        categoryName: "Nutrition"
    )

    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let resolution = await MainActor.run {
            Self.log(in: IntentDataStore.resolve(), at: Date())
        }
        if case .logged = resolution { await LogMealIntent.reconcileReminders() }

        switch resolution {
        case .logged(let category, let names, let calories):
            return .result(dialog: IntentDialog(LocalizedStringResource(
                "Logged your usual \(category.displayName.localizedLowercase): \(names), \(calories) calories.",
                comment: "Siri confirmation after logging the usual meal. Meal slot, the foods, total kcal."
            )))
        case .alreadyLogged(let category):
            return .result(dialog: IntentDialog(LocalizedStringResource(
                "\(category.displayName) is already logged today.",
                comment: "Siri response when the usual meal's slot already has a meal today."
            )))
        case .noUsual(let category):
            return .result(dialog: IntentDialog(LocalizedStringResource(
                "There's no usual \(category.displayName.localizedLowercase) yet. Log it in Winday a few times first.",
                comment: "Siri response when no meal repeats often enough in this slot."
            )))
        case .saveFailed:
            return .result(dialog: "The meal couldn't be saved. Open Winday and retry.")
        case .notMealTime:
            return .result(dialog: IntentDialog(LocalizedStringResource(
                "It isn't breakfast, lunch or dinner time right now.",
                comment: "Siri response when 'Log my usual' is used late at night."
            )))
        }
    }

    /// Copies the slot's usual meal onto now through the durable meal
    /// save, so Siri never confirms a meal that didn't persist.
    @MainActor
    static func log(in store: DataStore, at now: Date) -> Resolution {
        let category = MealCategory.auto(for: now)
        guard category != .snack else { return .notMealTime }
        guard !store.mealEntries(for: now).contains(where: { $0.category == category }) else {
            return .alreadyLogged(category)
        }
        guard let source = store.mealSourceDay(category, for: now) else { return .noUsual(category) }
        let copies = LifestyleDataLogic.copiedMeals(from: source.day, to: now, category: category, in: store.profile.mealHistory)
        guard !copies.isEmpty else { return .noUsual(category) }
        do {
            try store.commitScannedMeals(copies)
        } catch {
            return .saveFailed
        }
        store.flushPendingSave()
        return .logged(
            category,
            names: copies.map(\.name).joined(separator: ", "),
            calories: copies.reduce(0) { $0 + $1.calories }
        )
    }

    enum Resolution: Equatable {
        case logged(MealCategory, names: String, calories: Int)
        case alreadyLogged(MealCategory)
        case noUsual(MealCategory)
        case notMealTime
        case saveFailed
    }
}
