import Foundation

/// Sleep Regularity Index: how often the user is in the same state,
/// asleep or awake, at the same clock time 24 hours apart. Regularity
/// predicts health beyond how long someone sleeps (Windred et al., 2024),
/// and unlike bedtime spread it counts a split night or a lie-in the way
/// the body feels them.
///
/// The raw index runs from −100 (exact opposite every day) to 100 (the
/// same every day); it is shown clamped to 0…100, where most adults land
/// between 60 and 90. Only pairs of days that both have a recorded night
/// count, so a night the watch spent on its charger isn't read as awake.
/// Pure value-in / value-out so it tests without HealthKit.
enum SleepRegularityEngine {

    /// Five-minute steps: fine enough for clock-time comparisons, light
    /// enough to run on two weeks of nights on the main actor.
    static let stepSeconds: TimeInterval = 300
    /// Fewer day pairs than this say nothing about regularity.
    static let minDayPairs = 5

    static func index(nights: [SleepScoreEngine.Night], calendar: Calendar) -> Int? {
        let covered = Set(nights.map { noonDay(of: $0.end, calendar: calendar) })
        guard let first = covered.min(), let last = covered.max(),
              let end = calendar.date(byAdding: .hour, value: 36, to: last)
        else { return nil }
        // From the first window's noon to the last window's closing noon.
        let start = first.addingTimeInterval(12 * 3600)

        var compared = 0
        var agreeing = 0
        var time = start
        // A calendar day, not 86 400 s: across a clock change the same
        // clock time is 23 or 25 hours later.
        while let next = calendar.date(byAdding: .day, value: 1, to: time), next < end {
            if covered.contains(noonDay(of: time, calendar: calendar)),
               covered.contains(noonDay(of: next, calendar: calendar)) {
                compared += 1
                if isAsleep(at: time, nights: nights) == isAsleep(at: next, nights: nights) { agreeing += 1 }
            }
            time = time.addingTimeInterval(stepSeconds)
        }
        let stepsPerDay = Int(86_400 / stepSeconds)
        guard compared >= minDayPairs * stepsPerDay else { return nil }
        let raw = 200 * Double(agreeing) / Double(compared) - 100
        return Int(max(0, raw).rounded())
    }

    /// The noon-to-noon day a moment belongs to, keyed by the calendar
    /// day it starts on: a night from 23:00 to 07:00 sits wholly in one.
    static func noonDay(of date: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: date.addingTimeInterval(-12 * 3600))
    }

    private static func isAsleep(at time: Date, nights: [SleepScoreEngine.Night]) -> Bool {
        nights.contains { night in
            night.start <= time && time < night.end
                && !night.awakeSpans.contains { $0.start <= time && time < $0.end }
        }
    }
}
