#if DEBUG
import Foundation

/// Screenshot runs only. `--weekly-plan-fixture` seeds last week's plan,
/// so the weekly check-in offers "Keep this plan", puts the check-in on
/// Today whatever the weekday, and shows the plan's if-then on the wins
/// card whatever the hour. Held in memory: nothing is written.
enum WeeklyPlanFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--weekly-plan-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    /// The week before the one a check-in plans now.
    static func intentions(now: Date = Date(), calendar: Calendar = .current) -> [WeeklyIntention] {
        guard let planned = WeeklyIntentionEngine.plannedWeekStart(now: now, calendar: calendar),
              let previous = calendar.date(byAdding: .day, value: -7, to: planned)
        else { return [] }
        return [WeeklyIntention(
            weekKey: WeeklyIntentionEngine.weekKey(for: previous, calendar: calendar),
            weekStart: previous,
            wish: WeeklyIntention.Wish(kind: .sessions, count: 4),
            obstacle: .tooTired,
            planIndex: 0,
            setAt: previous
        )]
    }
}
#endif
