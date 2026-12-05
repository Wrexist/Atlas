import Foundation

/// The accessibility issue kinds each tab already had when the nightly
/// audit first listed them all (2026-12-05, PR #518), across the default,
/// Swedish and AX-XXXL passes.
///
/// A kind not listed for a tab fails the run, so a new class of problem
/// turns the nightly red instead of hiding behind old ones. Counts aren't
/// pinned: the audit only sees what is on screen, and which cards are on
/// screen moves with the time of day and scroll timing, so the same build
/// gave 79 and 84 issues on two runs. Remove a kind once its tab is clean;
/// never add one to get green. Causes are in
/// `docs/accessibility-audit-baseline.md`.
enum AccessibilityAuditBaseline {
    struct Key: Hashable {
        let tab: String
        let kind: String
    }

    private static let contrast = "Contrast failed"
    private static let partialDynamicType = "Dynamic Type font sizes are partially unsupported"
    private static let noDynamicType = "Dynamic Type font sizes are unsupported"
    private static let clipped = "Text clipped"

    static let knownKinds: [String: Set<String>] = [
        "Today": [contrast, partialDynamicType, noDynamicType],
        "Train": [contrast, partialDynamicType, clipped],
        "Meals": [contrast, partialDynamicType, noDynamicType, clipped],
        "Biology": [contrast, partialDynamicType, noDynamicType, clipped],
        "Habits": [contrast, partialDynamicType],
    ]

    /// Every tab-and-kind group outside the baseline, with its issues.
    static func newIssues(_ issues: [Key: [String]]) -> [String] {
        issues.keys
            .filter { !(knownKinds[$0.tab] ?? []).contains($0.kind) }
            .sorted { ($0.tab, $0.kind) < ($1.tab, $1.kind) }
            .map { key in
                "[\(key.tab)] \(key.kind): \(issues[key, default: []].count)\n  "
                    + issues[key, default: []].joined(separator: "\n  ")
            }
    }
}
