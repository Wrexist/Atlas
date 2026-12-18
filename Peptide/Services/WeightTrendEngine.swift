import Foundation

/// The one smoothed weight trend behind every weekly change Winday shows:
/// the check-in's chip, pace and stall call, and the diet coach's
/// fallback. Pure — the caller passes the weigh-ins and the calendar.
///
/// `AdaptiveTDEEEngine` keeps its own outlier clamp and regression: it
/// needs a slope over four weeks, not a week-on-week change.
enum WeightTrendEngine {
    /// Per-day weight of the exponential trend. A gap of several days
    /// between weigh-ins counts as that many days of smoothing, so sparse
    /// logging still converges on the real weight.
    static let smoothing = 0.25
    /// How far back the trend is seeded before the two compared weeks, so
    /// it has settled by the time they start.
    static let seedWeeks = 4

    /// Exponential moving average at each weigh-in from `start` on,
    /// weighted by the days between readings. The first weigh-in seeds
    /// the trend as is, so for about two weeks after it the trend lags a
    /// steady change and reads it as smaller than it is.
    static func points(_ weights: [WeightEntry], since start: Date, calendar: Calendar) -> [WeeklyCheckIn.Point] {
        var points: [WeeklyCheckIn.Point] = []
        for entry in weights.filter({ $0.date >= start }).sorted(by: { $0.date < $1.date }) {
            guard let previous = points.last else {
                points.append(.init(date: entry.date, kg: entry.kg))
                continue
            }
            let gap = calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: previous.date),
                to: calendar.startOfDay(for: entry.date)
            ).day ?? 1
            let alpha = 1 - pow(1 - smoothing, Double(max(gap, 1)))
            points.append(.init(date: entry.date, kg: previous.kg + alpha * (entry.kg - previous.kg)))
        }
        return points
    }

    /// Trend weight averaged over the days of `range`, each day carrying
    /// the latest trend value forward, so a burst of weigh-ins on a few
    /// days doesn't outweigh the rest of the week. Days before the first
    /// weigh-in are left out. Nil without a weigh-in inside `range`.
    static func average(_ points: [WeeklyCheckIn.Point], in range: Range<Date>, calendar: Calendar) -> Double? {
        guard points.contains(where: { range.contains($0.date) }) else { return nil }
        var values: [Double] = []
        var day = range.lowerBound
        while day < range.upperBound, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            if let value = points.last(where: { $0.date < next })?.kg {
                values.append(value)
            }
            day = next
        }
        return values.reduce(0, +) / Double(values.count)
    }

    /// This week's average trend weight minus last week's. Nil until both
    /// weeks have a weigh-in.
    static func weeklyChange(
        _ points: [WeeklyCheckIn.Point],
        thisWeek: Range<Date>,
        lastWeek: Range<Date>,
        calendar: Calendar
    ) -> Double? {
        guard
            let now = average(points, in: thisWeek, calendar: calendar),
            let before = average(points, in: lastWeek, calendar: calendar)
        else { return nil }
        return now - before
    }

    /// The weekly change for the seven days ending today, as the check-in
    /// shows it, straight from the weigh-ins.
    static func weeklyChange(_ weights: [WeightEntry], now: Date, calendar: Calendar) -> Double? {
        guard
            let thisWeek = WeeklyCheckInEngine.week(0, before: now, calendar: calendar),
            let lastWeek = WeeklyCheckInEngine.week(1, before: now, calendar: calendar),
            let seed = WeeklyCheckInEngine.week(seedWeeks - 1, before: now, calendar: calendar)
        else { return nil }
        return weeklyChange(
            points(weights, since: seed.lowerBound, calendar: calendar),
            thisWeek: thisWeek,
            lastWeek: lastWeek,
            calendar: calendar
        )
    }
}
