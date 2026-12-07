import Foundation

/// The few facts about the user that change which supplements are safe or
/// useful: diet, pregnancy, and medicines or conditions with known
/// interactions. Everything is optional and stays on the user's devices
/// and their private iCloud; it is never sent to the AI proxy. Rides the
/// profile blob (`ProfileExtension`), so no new CloudKit field.
struct HealthFacts: Codable, Equatable, Sendable {
    enum Diet: String, Codable, CaseIterable, Identifiable, Sendable {
        case omnivore, vegetarian, vegan

        var id: String { rawValue }

        var title: String {
            switch self {
            case .omnivore:   String(localized: "Eat everything", comment: "Diet choice")
            case .vegetarian: String(localized: "Vegetarian", comment: "Diet choice")
            case .vegan:      String(localized: "Vegan", comment: "Diet choice")
            }
        }
    }

    enum Pregnancy: String, Codable, CaseIterable, Identifiable, Sendable {
        case no, planning, pregnant, breastfeeding

        var id: String { rawValue }

        var title: String {
            switch self {
            case .no:            String(localized: "No", comment: "Pregnancy choice")
            case .planning:      String(localized: "Trying", comment: "Pregnancy choice: trying to conceive")
            case .pregnant:      String(localized: "Pregnant", comment: "Pregnancy choice")
            case .breastfeeding: String(localized: "Breastfeeding", comment: "Pregnancy choice")
            }
        }
    }

    /// A medicine or condition some supplements interact with. Pregnancy
    /// becomes `.pregnancy` through `activeFlags`, so catalog rules name
    /// one list.
    enum Flag: String, Codable, CaseIterable, Identifiable, Sendable {
        case pregnancy
        case thyroidMedicine
        case bloodThinner
        case bloodPressureMedicine
        case diabetesMedicine
        case acidReducer
        case antidepressant
        case sedative
        case autoimmune
        case kidneyDisease
        case liverDisease
        case ironOverload

        var id: String { rawValue }

        /// The noun phrase that completes "Not advised with …".
        var title: String {
            switch self {
            case .pregnancy:             String(localized: "pregnancy or breastfeeding", comment: "Health fact, completes 'Not advised with …'")
            case .thyroidMedicine:       String(localized: "thyroid medicine", comment: "Health fact")
            case .bloodThinner:          String(localized: "blood thinners", comment: "Health fact")
            case .bloodPressureMedicine: String(localized: "blood pressure medicine", comment: "Health fact")
            case .diabetesMedicine:      String(localized: "diabetes medicine", comment: "Health fact")
            case .acidReducer:           String(localized: "stomach acid medicine", comment: "Health fact")
            case .antidepressant:        String(localized: "antidepressants", comment: "Health fact")
            case .sedative:              String(localized: "sleeping pills or sedatives", comment: "Health fact")
            case .autoimmune:            String(localized: "an autoimmune disease", comment: "Health fact")
            case .kidneyDisease:         String(localized: "kidney disease", comment: "Health fact")
            case .liverDisease:          String(localized: "liver disease", comment: "Health fact")
            case .ironOverload:          String(localized: "haemochromatosis or iron overload", comment: "Health fact")
            }
        }

        /// The toggle's own label.
        var toggleTitle: String {
            switch self {
            case .pregnancy:             String(localized: "Pregnant or breastfeeding", comment: "Health fact toggle")
            case .thyroidMedicine:       String(localized: "Thyroid medicine", comment: "Health fact toggle")
            case .bloodThinner:          String(localized: "Blood thinners", comment: "Health fact toggle")
            case .bloodPressureMedicine: String(localized: "Blood pressure medicine", comment: "Health fact toggle")
            case .diabetesMedicine:      String(localized: "Diabetes medicine, such as metformin", comment: "Health fact toggle")
            case .acidReducer:           String(localized: "Stomach acid medicine", comment: "Health fact toggle")
            case .antidepressant:        String(localized: "Antidepressants", comment: "Health fact toggle")
            case .sedative:              String(localized: "Sleeping pills or sedatives", comment: "Health fact toggle")
            case .autoimmune:            String(localized: "Autoimmune disease", comment: "Health fact toggle")
            case .kidneyDisease:         String(localized: "Kidney disease", comment: "Health fact toggle")
            case .liverDisease:          String(localized: "Liver disease", comment: "Health fact toggle")
            case .ironOverload:          String(localized: "Haemochromatosis or iron overload", comment: "Health fact toggle")
            }
        }

        /// The toggles shown in the sheet; pregnancy has its own picker.
        static var choices: [Flag] { allCases.filter { $0 != .pregnancy } }
    }

    var diet: Diet?
    var pregnancy: Pregnancy?
    var flags: Set<Flag>
    /// When the facts last changed, so a sync keeps the newer set.
    var updatedAt: Date

    init(diet: Diet? = nil, pregnancy: Pregnancy? = nil, flags: Set<Flag> = [], updatedAt: Date) {
        self.diet = diet
        self.pregnancy = pregnancy
        self.flags = flags
        self.updatedAt = updatedAt
    }

    /// The flags catalog rules are checked against, pregnancy included.
    var activeFlags: Set<Flag> {
        var active = flags.subtracting([.pregnancy])
        if pregnancy == .pregnant || pregnancy == .breastfeeding { active.insert(.pregnancy) }
        return active
    }

    var isEmpty: Bool {
        diet == nil && (pregnancy == nil || pregnancy == .no) && flags.isEmpty
    }

    private enum CodingKeys: String, CodingKey { case diet, pregnancy, flags, updatedAt }

    /// A flag a newer build added is dropped rather than failing the set.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        diet = try? c.decodeIfPresent(Diet.self, forKey: .diet)
        pregnancy = try? c.decodeIfPresent(Pregnancy.self, forKey: .pregnancy)
        let raw = try c.decodeIfPresent([String].self, forKey: .flags) ?? []
        flags = Set(raw.compactMap(Flag.init(rawValue:)))
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(diet, forKey: .diet)
        try c.encodeIfPresent(pregnancy, forKey: .pregnancy)
        try c.encode(flags.map(\.rawValue).sorted(), forKey: .flags)
        try c.encode(updatedAt, forKey: .updatedAt)
    }
}
