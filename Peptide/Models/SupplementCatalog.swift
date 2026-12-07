import Foundation

/// Text the catalog carries in both shipped languages.
struct CatalogText: Codable, Hashable, Sendable {
    let en: String
    let sv: String

    func text(_ locale: Locale) -> String {
        LibraryRecipe.isSwedish(locale) && !sv.isEmpty ? sv : en
    }
}

/// One supplement in the bundled, source-checked catalog
/// (`supplement-catalog.json`): what it's for, how strong the evidence
/// is, when to take it, what it goes with and what to keep apart.
/// Facts only — whether to take it stays the user's call.
struct SupplementCatalogEntry: Codable, Identifiable, Hashable, Sendable {

    enum Evidence: String, Codable, Sendable, CaseIterable {
        case strong, moderate, limited
    }

    /// When in the day it works best. Decides the moment it lands in on
    /// the day plan.
    enum Timing: String, Codable, Sendable {
        case emptyStomach, withMeal, withFatMeal, morning, evening, bedtime, preWorkout, anyTime
    }

    enum Goal: String, Codable, Sendable, CaseIterable, Identifiable {
        case strength, muscle, endurance, recovery, sleep, stress, focus, energy
        case immunity, heart, bones, joints, gut, baseline
        var id: String { rawValue }
    }

    struct Pairing: Codable, Hashable, Sendable {
        let id: String
        let why: CatalogText
    }

    struct Separation: Codable, Hashable, Sendable {
        let id: String
        let hours: Int
        let why: CatalogText
    }

    /// A medicine, condition or pregnancy that makes this one a poor idea
    /// (`avoid`) or worth checking with a doctor or pharmacist (`ask`).
    struct Rule: Codable, Hashable, Sendable {
        enum Level: String, Codable, Sendable {
            case avoid, ask
        }
        let flag: HealthFacts.Flag
        let level: Level
    }

    let id: String
    let name: CatalogText
    let aliases: [String]
    let symbol: String
    let goals: [Goal]
    let evidence: Evidence
    /// The usual daily range, as prose ("3–5 g a day").
    let dose: CatalogText
    /// The single amount filled in when it's added ("5 g"). Empty where
    /// only a test result can say (iron).
    let amount: CatalogText
    let timing: Timing
    let benefit: CatalogText
    let timingNote: CatalogText
    let pairsWith: [Pairing]
    let separateFrom: [Separation]
    let cautions: [CatalogText]
    /// Matched against the user's health facts for personal warnings.
    let rules: [Rule]
    let source: URL

    func makeSupplement(locale: Locale, createdAt: Date = Date()) -> Supplement {
        Supplement(
            name: name.text(locale),
            dose: amount.text(locale),
            symbol: symbol,
            createdAt: createdAt,
            catalogID: id
        )
    }
}

/// Loads the catalog and matches the user's supplements to it.
enum SupplementCatalog {

    /// The bundled catalog, decoded once per process.
    static let all: [SupplementCatalogEntry] = load()

    /// Shown first as one-tap chips: the ones most people reach for.
    static let popularIDs = ["creatine", "vitaminD", "omega3", "magnesium", "whey", "zinc", "vitaminC", "multivitamin"]

    static func load(bundle: Bundle = .main) -> [SupplementCatalogEntry] {
        guard let url = bundle.url(forResource: "supplement-catalog", withExtension: "json") else {
            AppLog.database.error("SupplementCatalog: supplement-catalog.json missing from bundle")
            return []
        }
        do {
            return try decode(Data(contentsOf: url))
        } catch {
            AppLog.database.error("SupplementCatalog: decode failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    static func decode(_ data: Data) throws -> [SupplementCatalogEntry] {
        try JSONDecoder().decode([SupplementCatalogEntry].self, from: data)
    }

    static func entry(id: String) -> SupplementCatalogEntry? {
        byID[id]
    }

    static var popular: [SupplementCatalogEntry] {
        popularIDs.compactMap(entry(id:))
    }

    /// The catalog entry a supplement is, by its stored id or else by its
    /// name: a supplement added before the catalog, or typed by hand as
    /// "Fiskolja", still finds omega-3.
    static func entry(for supplement: Supplement) -> SupplementCatalogEntry? {
        if let id = supplement.catalogID, let entry = byID[id] { return entry }
        return entry(named: supplement.name)
    }

    /// The entry whose English or Swedish name, or one of whose aliases,
    /// is `name`, ignoring case and surrounding spaces.
    static func entry(named name: String) -> SupplementCatalogEntry? {
        byName[normalized(name)]
    }

    /// Entries matching `query` in a name or alias, and every goal in
    /// `goal` when one is picked. Strong evidence first, then by name.
    static func search(
        _ query: String,
        goal: SupplementCatalogEntry.Goal?,
        locale: Locale,
        in entries: [SupplementCatalogEntry] = all
    ) -> [SupplementCatalogEntry] {
        let needle = normalized(query)
        return entries
            .filter { entry in goal.map { entry.goals.contains($0) } ?? true }
            .filter { entry in
                needle.isEmpty || searchKeys(of: entry).contains { $0.contains(needle) }
            }
            .sorted { lhs, rhs in
                if lhs.evidence != rhs.evidence {
                    return evidenceRank(lhs.evidence) < evidenceRank(rhs.evidence)
                }
                return lhs.name.text(locale).localizedStandardCompare(rhs.name.text(locale)) == .orderedAscending
            }
    }

    static func evidenceRank(_ evidence: SupplementCatalogEntry.Evidence) -> Int {
        switch evidence {
        case .strong: 0
        case .moderate: 1
        case .limited: 2
        }
    }

    // MARK: - Index

    private static let byID: [String: SupplementCatalogEntry] = Dictionary(
        all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
    )

    private static let byName: [String: SupplementCatalogEntry] = all.reduce(into: [:]) { index, entry in
        for key in searchKeys(of: entry) where index[key] == nil {
            index[key] = entry
        }
    }

    private static func searchKeys(of entry: SupplementCatalogEntry) -> [String] {
        ([entry.name.en, entry.name.sv] + entry.aliases).map(normalized)
    }

    static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
