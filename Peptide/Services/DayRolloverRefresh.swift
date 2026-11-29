import BackgroundTasks
import Foundation

/// A background refresh just after midnight, so the widgets, the Watch and
/// the dose Live Activities carry the new day before Atlas is opened
/// instead of every glanceable surface asking for it each morning. Best
/// effort: iOS decides when, or whether, it runs. A processing task, not
/// an app refresh: iOS keeps one pending app refresh per app, and the
/// dose window-close refresh already holds it.
enum DayRolloverRefresh {
    /// Listed under `BGTaskSchedulerPermittedIdentifiers`.
    static let taskIdentifier = "com.peptidesai.app.dayRollover"

    /// Past midnight by this much, so the pass lands firmly in the new day.
    static let delayAfterMidnight: TimeInterval = 5 * 60

    /// The earliest the refresh may run after `now`: just past the coming
    /// midnight.
    static func earliestBegin(after now: Date, calendar: Calendar = .current) -> Date {
        WidgetData.nextMidnight(after: now, calendar: calendar).addingTimeInterval(delayAfterMidnight)
    }

    /// Asks for the refresh after the coming midnight, replacing any
    /// earlier request.
    static func schedule(after now: Date = Date()) {
        let request = BGProcessingTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = earliestBegin(after: now)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            AppLog.persistence.error("Day-rollover refresh not scheduled: \(error.localizedDescription, privacy: .public)")
        }
    }
}
