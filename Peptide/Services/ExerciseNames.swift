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

    /// The translated name, or nil when the language is English or the id
    /// has no translation (custom exercises).
    static func translated(id: String, in language: ExerciseNameLanguage) -> String? {
        language == .swedish ? swedish[id] : nil
    }

    static func load(_ language: String, bundle: Bundle = .main) -> [String: String] {
        guard let url = bundle.url(forResource: "exercise-names.\(language)", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let names = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return names
    }
}
