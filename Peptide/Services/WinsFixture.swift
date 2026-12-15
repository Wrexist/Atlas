#if DEBUG
import Foundation

/// Screenshot runs only. `--wins-fixture` seeds today with two wins the
/// user added, so Today's wins card shows a list with its count, pins the
/// card's clock to 21:00 so "Close the day" is on it, and asks for the
/// one good thing whatever the weekday. The eight days before today carry
/// a closed result each, so the day's result has a week to compare with.
/// Today's own result scores from the demo seed's meals, workout and
/// targets (`ScreenshotSeedData`), which a unit test holds to a number.
/// Held in memory: nothing is written.
enum WinsFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--wins-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    static let pinnedMinute = 21 * 60

    /// The closed scores before today, oldest first.
    static let earlierScores = [58, 64, 71, 52, 77, 66, 69, 61]

    static func days(now: Date = Date(), calendar: Calendar = .current) -> [WinsDay] {
        let start = calendar.startOfDay(for: now)
        var today = WinsDay(day: start, calendar: calendar)
        today.added = [
            WinsDay.AddedWin(text: String(localized: "Took a walk"), addedAt: now),
            WinsDay.AddedWin(text: String(localized: "Cooked at home"), addedAt: now),
        ]
        return [today] + earlierScores.enumerated().compactMap { offset, score in
            calendar.date(byAdding: .day, value: offset - earlierScores.count, to: start).map { closedDay($0, score: score, calendar: calendar) }
        }
    }

    private static func closedDay(_ day: Date, score: Int, calendar: Calendar) -> WinsDay {
        var closed = WinsDay(day: day, calendar: calendar)
        closed.dayResult = DayResult(
            score: score,
            band: .forScore(score),
            credits: [
                DayScoreEngine.PartCredit(part: .move, credit: 1),
                DayScoreEngine.PartCredit(part: .protein, credit: score >= 65 ? 1 : 0.6),
                DayScoreEngine.PartCredit(part: .logging, credit: 0.5),
            ],
            closedAt: calendar.date(byAdding: .hour, value: 21, to: day)
        )
        return closed
    }
}
#endif
