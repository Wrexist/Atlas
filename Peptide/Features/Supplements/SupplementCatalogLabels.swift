import Foundation

/// The words the catalog's enums show in the UI.
extension SupplementCatalogEntry.Goal {
    var title: String {
        switch self {
        case .strength: String(localized: "Strength", comment: "Supplement goal")
        case .muscle:   String(localized: "Muscle", comment: "Supplement goal")
        case .endurance: String(localized: "Endurance", comment: "Supplement goal")
        case .recovery: String(localized: "Recovery", comment: "Supplement goal")
        case .sleep:    String(localized: "Sleep", comment: "Supplement goal")
        case .stress:   String(localized: "Stress", comment: "Supplement goal")
        case .focus:    String(localized: "Focus", comment: "Supplement goal")
        case .energy:   String(localized: "Energy", comment: "Supplement goal")
        case .immunity: String(localized: "Immunity", comment: "Supplement goal")
        case .heart:    String(localized: "Heart", comment: "Supplement goal")
        case .bones:    String(localized: "Bones", comment: "Supplement goal")
        case .joints:   String(localized: "Joints", comment: "Supplement goal")
        case .gut:      String(localized: "Gut", comment: "Supplement goal")
        case .baseline: String(localized: "Fill gaps", comment: "Supplement goal: covers what the diet lacks")
        }
    }
}

extension SupplementCatalogEntry.Evidence {
    var title: String {
        switch self {
        case .strong:   String(localized: "Strong evidence", comment: "Supplement evidence level")
        case .moderate: String(localized: "Moderate evidence", comment: "Supplement evidence level")
        case .limited:  String(localized: "Limited evidence", comment: "Supplement evidence level")
        }
    }

    /// Filled dots out of three.
    var dots: Int {
        switch self {
        case .strong: 3
        case .moderate: 2
        case .limited: 1
        }
    }
}

extension SupplementCatalogEntry.Timing {
    var title: String {
        switch self {
        case .emptyStomach: String(localized: "On an empty stomach", comment: "Supplement timing")
        case .withMeal:     String(localized: "With a meal", comment: "Supplement timing")
        case .withFatMeal:  String(localized: "With a meal that has fat", comment: "Supplement timing")
        case .morning:      String(localized: "In the morning", comment: "Supplement timing")
        case .evening:      String(localized: "In the evening", comment: "Supplement timing")
        case .bedtime:      String(localized: "Before bed", comment: "Supplement timing")
        case .preWorkout:   String(localized: "Before training", comment: "Supplement timing")
        case .anyTime:      String(localized: "Any time", comment: "Supplement timing")
        }
    }

    var symbol: String {
        switch self {
        case .emptyStomach: "hourglass"
        case .withMeal:     "fork.knife"
        case .withFatMeal:  "fork.knife"
        case .morning:      "sun.horizon"
        case .evening:      "sunset"
        case .bedtime:      "moon"
        case .preWorkout:   "figure.strengthtraining.traditional"
        case .anyTime:      "clock"
        }
    }
}
