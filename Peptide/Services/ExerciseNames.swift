import Foundation

/// Which language bundled exercise names show in. The dataset is English;
/// Swedish names come from `exercise-names.sv.json`. Either way both names
/// stay searchable.
enum ExerciseNameLanguage: String, CaseIterable, Sendable {
    case swedish = "sv"
    case english = "en"
}

/// Bundled exercise names in the user's chosen language. The choice is a
/// plain `UserDefaults` value so a view can bind it with `@AppStorage` and
/// redraw the moment it flips.
enum ExerciseNames {
    static let storageKey = "exerciseNames.language"

    /// Bundled exercise id to its Swedish name.
    static let swedish: [String: String] = load("sv")

    /// The stored choice, or the app's own language until the user picks.
    static var language: ExerciseNameLanguage {
        language(stored: UserDefaults.standard.string(forKey: storageKey))
    }

    static func language(stored: String?, appLanguage: String? = Bundle.main.preferredLocalizations.first) -> ExerciseNameLanguage {
        if let stored, let choice = ExerciseNameLanguage(rawValue: stored) { return choice }
        return appLanguage == "sv" ? .swedish : .english
    }

    /// English names where the dataset's own name misleads: its "Air Bike"
    /// is a floor bicycle crunch, not the fan bike.
    static let englishOverrides: [String: String] = [
        "Air_Bike": "Bicycle Crunch",
    ]

    /// The translated or corrected name, or nil when the dataset's English
    /// name stands (and for custom exercises).
    static func translated(id: String, in language: ExerciseNameLanguage) -> String? {
        switch language {
        case .swedish: swedish[id]
        case .english: englishOverrides[id]
        }
    }

    static func load(_ language: String, bundle: Bundle = .main) -> [String: String] {
        guard let url = bundle.url(forResource: "exercise-names.\(language)", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let names = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return names
    }
}
