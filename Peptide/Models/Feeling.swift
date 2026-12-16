import Foundation

/// The eight feeling words the daily check-in offers. Each is one of Apple
/// Health's State of Mind labels and shares its catalog key with
/// `HealthKitService.labelName`, so a word reads the same in Atlas as in
/// Health. Pleasant, neutral and unpleasant words sit side by side, and
/// none is coloured: naming a feeling is not a grade.
enum Feeling: String, CaseIterable, Codable, Identifiable, Sendable {
    case calm, content, grateful, excited, drained, stressed, irritated, sad

    var id: String { rawValue }

    /// At most two words a day: enough to name a mixed day, few enough to
    /// stay a quick tap.
    static let maxSelected = 2

    /// A mood rated this low or lower shows the words right away; above
    /// it they wait behind a button.
    static let promptMoodCeiling = 3

    static func showsWordsUpfront(mood: Int) -> Bool {
        mood <= promptMoodCeiling
    }

    var title: String {
        switch self {
        case .calm: String(localized: "Calm")
        case .content: String(localized: "Content")
        case .grateful: String(localized: "Grateful")
        case .excited: String(localized: "Excited")
        case .drained: String(localized: "Drained")
        case .stressed: String(localized: "Stressed")
        case .irritated: String(localized: "Irritated")
        case .sad: String(localized: "Sad")
        }
    }

    /// `selection` with `feeling` added or taken away. A third word
    /// replaces the older of the two, so a tap never does nothing.
    static func toggled(_ feeling: Feeling, in selection: [Feeling]) -> [Feeling] {
        if selection.contains(feeling) { return selection.filter { $0 != feeling } }
        return Array((selection + [feeling]).suffix(maxSelected))
    }

    /// Stored words back as feelings, in the order kept. A word a newer
    /// build wrote and this one doesn't know is left out.
    static func decoded(_ stored: [String]?) -> [Feeling] {
        (stored ?? []).compactMap(Feeling.init(rawValue:))
    }
}
