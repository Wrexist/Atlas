import Foundation

/// A group class the user goes to every week ("BodyPump Heavy, Sundays
/// 18:30"). Lives on `TrainingPreferences` as an optional list, so profiles
/// saved before it decode unchanged and nothing in the store's schema moves.
/// `GroupClassEngine` turns it into muscle fatigue, the next-class line and
/// the calendar marks.
struct GroupClass: Codable, Hashable, Sendable, Identifiable {
    /// What the class asks of the body, which decides the muscles it tires.
    enum Kind: String, Codable, CaseIterable, Sendable, Identifiable {
        /// Light bar and plates, many reps for the whole body (BodyPump).
        case barbell
        /// Spinning or indoor cycling.
        case cycling
        /// Intervals and circuits (HIIT, bootcamp, cross-training).
        case circuit
        /// Anything else: kept on the calendar, tiring nothing in particular.
        case other

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .barbell: String(localized: "Barbell class")
            case .cycling: String(localized: "Cycling class")
            case .circuit: String(localized: "Circuit or HIIT")
            case .other: String(localized: "Other")
            }
        }

        var symbol: String {
            switch self {
            case .barbell: "figure.strengthtraining.traditional"
            case .cycling: "bicycle"
            case .circuit: "figure.highintensity.intervaltraining"
            case .other: "figure.mixed.cardio"
            }
        }
    }

    var id: UUID
    var name: String
    var kind: Kind
    var weekday: Weekday
    /// Start, minutes after midnight.
    var startMinute: Int
    var durationMinutes: Int
    /// First day it counts, so adding a class never rewrites last week.
    var startDay: Date
    /// Days (start of day) the user missed or skipped.
    var skippedDays: [Date]

    init(
        id: UUID = UUID(),
        name: String,
        kind: Kind,
        weekday: Weekday,
        startMinute: Int,
        durationMinutes: Int = 60,
        startDay: Date,
        skippedDays: [Date] = []
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.weekday = weekday
        self.startMinute = startMinute
        self.durationMinutes = durationMinutes
        self.startDay = startDay
        self.skippedDays = skippedDays
    }
}
