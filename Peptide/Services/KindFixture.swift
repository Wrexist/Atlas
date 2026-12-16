#if DEBUG
import Foundation

/// Screenshot runs only. `--kind-fixture` names two feelings in today's
/// check-in, puts yesterday's self-compassion line on Today with no
/// recovery or sleep signal ahead of it, and shows the low-mood support
/// card. Held in memory: nothing is written.
enum KindFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--kind-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    static func journal(now: Date = Date(), calendar: Calendar = .current) -> [HealthJournalEntry] {
        [HealthJournalEntry(
            day: calendar.startOfDay(for: now),
            mood: .low,
            feelings: [Feeling.drained.rawValue, Feeling.stressed.rawValue],
            calendar: calendar
        )]
    }
}
#endif
