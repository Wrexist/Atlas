import Foundation

/// The Sleep sheet's content: last night, the two weeks of nights behind
/// it as one bar per wake day, and the fortnight's insights. Pure
/// value-in / value-out like `SleepInsightsEngine`, so it tests without
/// HealthKit.
enum SleepDetailEngine {

    /// One wake day's sleep in the chart.
    struct Bar: Equatable, Sendable, Identifiable {
        /// Start of the day the night ended on.
        let day: Date
        let hours: Double
        /// The bar for last night, drawn in the full sleep colour.
        let isLatest: Bool
        /// When the night ended; unique even if two nights share a day.
        let ended: Date

        var id: Date { ended }
    }

    struct Detail: Equatable, Sendable {
        /// Nil when the newest night is too old to be last night.
        let night: SleepScoreEngine.Night?
        /// Last night's 0…100 Sleep Score.
        let score: Int?
        /// Oldest first; a day without a recorded night has no bar.
        let bars: [Bar]
        let averageHours: Double
        /// Nil with fewer than `SleepInsightsEngine.minNights` nights.
        let insights: SleepInsightsEngine.Insights?
    }

    /// Days the chart spans, today included.
    static let chartDays = SleepInsightsEngine.windowNights

    /// Nil when no night ended inside the chart's window.
    static func detail(
        nights: [SleepScoreEngine.Night],
        targetHours: Double,
        now: Date,
        calendar: Calendar
    ) -> Detail? {
        let today = calendar.startOfDay(for: now)
        guard let since = calendar.date(byAdding: .day, value: -(chartDays - 1), to: today) else { return nil }
        let recent = nights.filter { $0.end >= since && $0.end <= now }
        guard !recent.isEmpty else { return nil }

        let lastNight = recent.last.flatMap {
            now.timeIntervalSince($0.end) <= SleepScoreEngine.lastNightMaxAge ? $0 : nil
        }
        // `nights(from:calendar:)` already keeps one night per wake day.
        let bars = recent.map { night in
            Bar(day: calendar.startOfDay(for: night.end), hours: night.asleep / 3600, isLatest: night == lastNight, ended: night.end)
        }
        return Detail(
            night: lastNight,
            score: lastNight.map { SleepScoreEngine.score($0, targetHours: targetHours) },
            bars: bars,
            averageHours: bars.reduce(0) { $0 + $1.hours } / Double(bars.count),
            insights: SleepInsightsEngine.insights(nights: recent, targetHours: targetHours, now: now, calendar: calendar)
        )
    }

    // MARK: - Demo

    /// Two weeks of uneven nights, the newest ending this morning at 06:45
    /// with `lastNightHours` asleep, for the screenshot simulator, which has
    /// no Apple Watch. A capture run before 07:45 ends the night an hour ago
    /// instead, so it still has a last night.
    static func demoNights(lastNightHours: Double, now: Date, calendar: Calendar) -> [SleepScoreEngine.Night] {
        let morning = calendar.date(bySettingHour: 6, minute: 45, second: 0, of: now) ?? now
        let lastEnd = min(morning, now.addingTimeInterval(-3600))
        let hours: [Double] = [7.4, 6.1, 7.9, 5.6, 6.8, 8.3, 7.1, 6.4, 7.6, 5.9, 6.9, 7.8, 6.2, lastNightHours]
        let wakeShift: [Double] = [0, 0.5, -0.25, 1.2, 0.3, -0.5, 0, 0.6, -0.2, 1.0, 0.4, -0.4, 0.7, 0]
        let awake: TimeInterval = 22 * 60
        return hours.indices.map { index in
            let daysAgo = Double(hours.count - 1 - index)
            let end = lastEnd.addingTimeInterval(-daysAgo * 86_400 + wakeShift[index] * 3600)
            let asleep = hours[index] * 3600
            return SleepScoreEngine.Night(
                start: end.addingTimeInterval(-(asleep + awake)),
                end: end,
                deep: asleep * 0.16,
                core: asleep * 0.58,
                rem: asleep * 0.26,
                unspecified: 0,
                awake: awake
            )
        }
    }
}
