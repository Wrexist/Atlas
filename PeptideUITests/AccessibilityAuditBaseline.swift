import Foundation

/// The accessibility audit issues the app shipped with when the nightly
/// audit first listed them all (2026-12-05, PR #518): a ceiling per tab
/// and issue kind, shared by the default, Swedish and AX-XXXL passes.
///
/// A count above its ceiling fails the run, so a new issue turns the
/// nightly red instead of hiding behind old ones. Fixing issues only ever
/// lowers a number here; never raise one to get green. The issues behind
/// each number, and their known causes, are listed in the run log and in
/// `docs/accessibility-audit-baseline.md`.
enum AccessibilityAuditBaseline {
    struct Key: Hashable {
        let tab: String
        let kind: String
    }

    static let ceilings: [Key: Int] = [
        Key(tab: "Today", kind: "Contrast failed"): 7,
        Key(tab: "Today", kind: "Dynamic Type font sizes are partially unsupported"): 4,
        Key(tab: "Today", kind: "Dynamic Type font sizes are unsupported"): 1,

        Key(tab: "Train", kind: "Contrast failed"): 6,
        Key(tab: "Train", kind: "Dynamic Type font sizes are partially unsupported"): 10,
        Key(tab: "Train", kind: "Text clipped"): 4,

        Key(tab: "Meals", kind: "Contrast failed"): 7,
        Key(tab: "Meals", kind: "Dynamic Type font sizes are partially unsupported"): 17,
        Key(tab: "Meals", kind: "Dynamic Type font sizes are unsupported"): 1,
        Key(tab: "Meals", kind: "Text clipped"): 1,

        Key(tab: "Biology", kind: "Contrast failed"): 8,
        Key(tab: "Biology", kind: "Dynamic Type font sizes are partially unsupported"): 6,
        Key(tab: "Biology", kind: "Text clipped"): 1,

        Key(tab: "Habits", kind: "Contrast failed"): 7,
        Key(tab: "Habits", kind: "Dynamic Type font sizes are partially unsupported"): 3,
    ]

    /// Every key whose count exceeds its ceiling, with the issues behind it.
    static func overruns(_ issues: [Key: [String]]) -> [String] {
        issues.keys
            .sorted { ($0.tab, $0.kind) < ($1.tab, $1.kind) }
            .compactMap { key in
                let found = issues[key, default: []]
                let ceiling = ceilings[key, default: 0]
                guard found.count > ceiling else { return nil }
                return "[\(key.tab)] \(key.kind): \(found.count) (baseline \(ceiling))\n  " + found.joined(separator: "\n  ")
            }
    }
}
