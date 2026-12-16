import Foundation

/// Which muscles are fresh to train today and which are still recovering,
/// for the Train tab's "Fresh today" card. Bevel shows muscle freshness on
/// its strength page; Atlas already scores it for the session builder, so
/// this only sorts those states into two coarse groups. No percentages:
/// recovery per muscle is a rule of thumb, not a measurement.
enum FreshMusclesEngine {

    typealias Target = SessionBuilderEngine.Target

    struct Summary: Equatable, Sendable {
        /// Fully recovered, fewest sets this week first: the most worth
        /// training today leads.
        let fresh: [Target]
        /// Recovering or resting, in the card's body order.
        let recovering: [Target]
    }

    #if DEBUG
    /// Screenshot runs with `--fresh-muscles-fixture`: a simulator has no
    /// training history, so nothing is ever recovering and the card hides.
    @MainActor static var fixture: Summary? {
        guard ScreenshotMode.shared.isEnabled,
              ProcessInfo.processInfo.arguments.contains("--fresh-muscles-fixture") else { return nil }
        return Summary(fresh: [.back, .biceps, .hamstrings, .calves], recovering: [.chest, .shoulders, .triceps, .quads])
    }
    #else
    static var fixture: Summary? { nil }
    #endif

    /// The muscles a session is built around, in head-to-toe order.
    static let shown: [Target] = [
        .chest, .back, .shoulders, .biceps, .triceps, .abs, .glutes, .quads, .hamstrings, .calves,
    ]

    /// Nil when nothing is recovering: a card saying "all fresh" every
    /// rest week is noise.
    static func summary(states: [Target: SessionBuilderEngine.State]) -> Summary? {
        let recovering = shown.filter { (states[$0]?.recovery.status ?? .ready) != .ready }
        guard !recovering.isEmpty else { return nil }
        let fresh = shown
            .filter { !recovering.contains($0) }
            .enumerated()
            .sorted { lhs, rhs in
                let left = states[lhs.element]?.weeklySets ?? 0
                let right = states[rhs.element]?.weeklySets ?? 0
                return left == right ? lhs.offset < rhs.offset : left < right
            }
            .map(\.element)
        return Summary(fresh: fresh, recovering: recovering)
    }
}
