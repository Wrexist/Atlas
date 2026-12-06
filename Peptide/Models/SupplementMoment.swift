import Foundation

/// The moments of the day a supplement can belong to. Each one follows
/// the user's own meal and workout reminder times, so "with lunch" moves
/// when lunch does.
enum SupplementMoment: String, Codable, CaseIterable, Identifiable, Sendable {
    case fasted, breakfast, lunch, preWorkout, dinner, bedtime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fasted:     String(localized: "Fasted", comment: "Supplement moment: before breakfast on an empty stomach")
        case .breakfast:  String(localized: "Breakfast", comment: "Supplement moment")
        case .lunch:      String(localized: "Lunch", comment: "Supplement moment")
        case .preWorkout: String(localized: "Before training", comment: "Supplement timing")
        case .dinner:     String(localized: "Dinner", comment: "Supplement moment")
        case .bedtime:    String(localized: "Before bed", comment: "Supplement timing")
        }
    }

    /// "with lunch", for a supplement's detail line and reminders.
    var phrase: String {
        switch self {
        case .fasted:     String(localized: "on an empty stomach", comment: "Supplement moment phrase, as in '5 g · on an empty stomach'")
        case .breakfast:  String(localized: "with breakfast", comment: "Supplement moment phrase")
        case .lunch:      String(localized: "with lunch", comment: "Supplement moment phrase")
        case .preWorkout: String(localized: "before training", comment: "Supplement moment phrase")
        case .dinner:     String(localized: "with dinner", comment: "Supplement moment phrase")
        case .bedtime:    String(localized: "before bed", comment: "Supplement moment phrase")
        }
    }

    var symbol: String {
        switch self {
        case .fasted:     "sunrise"
        case .breakfast:  "cup.and.saucer"
        case .lunch:      "fork.knife"
        case .preWorkout: "figure.strengthtraining.traditional"
        case .dinner:     "frying.pan"
        case .bedtime:    "moon"
        }
    }
}
