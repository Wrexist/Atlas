#if DEBUG
import Foundation

/// Screenshot runs only. `--wins-fixture` seeds today with two wins the
/// user added, so Today's wins card shows a list with its count, pins the
/// card's clock to 21:00 so "Close the day" is on it, and asks for the
/// one good thing whatever the weekday. Held in memory: nothing is written.
enum WinsFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--wins-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    static let pinnedMinute = 21 * 60

    static func days(now: Date = Date(), calendar: Calendar = .current) -> [WinsDay] {
        var today = WinsDay(day: calendar.startOfDay(for: now), calendar: calendar)
        today.added = [
            WinsDay.AddedWin(text: String(localized: "Took a walk"), addedAt: now),
            WinsDay.AddedWin(text: String(localized: "Cooked at home"), addedAt: now),
        ]
        return [today]
    }
}
#endif
