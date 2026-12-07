import Foundation

/// Matches the catalog's rules against the user's health facts: which
/// supplements to steer clear of, and which to check with a doctor or
/// pharmacist first. Pure; the views and the advice read it.
enum SupplementSafetyEngine {

    struct Warning: Identifiable, Hashable, Sendable {
        let flag: HealthFacts.Flag
        let level: SupplementCatalogEntry.Rule.Level
        var id: String { flag.rawValue }

        /// One sentence in the user's terms.
        var text: String {
            switch level {
            case .avoid: String(localized: "Not advised with \(flag.title).", comment: "Personal supplement warning")
            case .ask:   String(localized: "Ask a doctor or pharmacist first: you've noted \(flag.title).", comment: "Personal supplement warning")
            }
        }
    }

    /// The rules that apply to these facts, avoid first.
    static func warnings(for entry: SupplementCatalogEntry, facts: HealthFacts?) -> [Warning] {
        guard let active = facts?.activeFlags, !active.isEmpty else { return [] }
        return entry.rules
            .filter { active.contains($0.flag) }
            .map { Warning(flag: $0.flag, level: $0.level) }
            .sorted { ($0.level == .avoid ? 0 : 1, $0.flag.rawValue) < ($1.level == .avoid ? 0 : 1, $1.flag.rawValue) }
    }

    static func isAdvisedAgainst(_ entry: SupplementCatalogEntry, facts: HealthFacts?) -> Bool {
        warnings(for: entry, facts: facts).contains { $0.level == .avoid }
    }
}
