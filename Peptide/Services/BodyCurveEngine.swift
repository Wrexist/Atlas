import Foundation

/// Body measurements as a curve: one reading per day, the change since
/// the training period's day 1 (or since the first reading), and a
/// straight-line trend drawn only across the days that have readings, so
/// it never predicts ahead. Values come in canonical metric and leave in
/// the user's display unit.
enum BodyCurveEngine {
    /// Fewer days than this is a pair of dots, not a curve.
    static let minimumDays = 3
    /// The body measurements Health keeps that change with body shape.
    static let biomarkers: [Biomarker] = [.waist, .bodyFat]
    /// How far back the curve reads, so a smart scale's years of daily
    /// body-fat samples aren't fetched on every refresh.
    static let lookbackDays = 365

    struct Reading: Equatable, Sendable {
        let date: Date
        /// Canonical metric (cm, %).
        let value: Double
    }

    struct Point: Equatable, Sendable {
        let date: Date
        /// In the user's display unit.
        let value: Double
    }

    enum Baseline: Equatable, Sendable {
        case dayOne
        case firstReading
    }

    struct Curve: Equatable, Sendable, Identifiable {
        let biomarker: Biomarker
        /// One per day, oldest first.
        let points: [Point]
        /// The fitted line's two ends, at the first and last reading.
        let trend: [Point]
        let baseline: Baseline
        let baselineValue: Double
        /// The training period's day 1 when it falls within the readings.
        let dayOne: Date?

        var id: Biomarker { biomarker }
        var latest: Point { points[points.count - 1] }
        var change: Double { latest.value - baselineValue }
    }

    /// Nil below `minimumDays` days with a reading.
    static func curve(
        for biomarker: Biomarker,
        readings: [Reading],
        unit: MeasurementUnit,
        plan: ProgramPlan?,
        calendar: Calendar
    ) -> Curve? {
        let daily = latestPerDay(readings, calendar: calendar)
        guard daily.count >= minimumDays, let first = daily.first, let last = daily.last else { return nil }
        let points = daily.map { Point(date: $0.date, value: biomarker.displayValue($0.value, for: unit)) }
        let dayOneReading = plan.flatMap { dayOneBaseline(daily, plan: $0, calendar: calendar) }
            .flatMap { $0.date < last.date ? $0 : nil }
        let start = plan?.start(in: calendar)
        return Curve(
            biomarker: biomarker,
            points: points,
            trend: trendLine(points),
            baseline: dayOneReading == nil ? .firstReading : .dayOne,
            baselineValue: biomarker.displayValue((dayOneReading ?? first).value, for: unit),
            dayOne: start.flatMap { $0 >= calendar.startOfDay(for: first.date) && $0 <= last.date ? $0 : nil }
        )
    }

    /// The earliest reading the curve needs: a year back, or day 1's
    /// window when the training period started before that.
    static func readingsStart(plan: ProgramPlan?, now: Date, calendar: Calendar) -> Date {
        let yearBack = calendar.date(byAdding: .day, value: -lookbackDays, to: calendar.startOfDay(for: now)) ?? now
        guard let plan,
              let dayOneWindow = calendar.date(byAdding: .day, value: -ProgramDayEngine.dayOneLeadDays, to: plan.start(in: calendar))
        else { return yearBack }
        return min(yearBack, dayOneWindow)
    }

    /// Several readings on one day keep the day's last, so a retake
    /// replaces the first try instead of averaging with it.
    static func latestPerDay(_ readings: [Reading], calendar: Calendar) -> [Reading] {
        let byDay = Dictionary(grouping: readings) { calendar.startOfDay(for: $0.date) }
        return byDay.values
            .compactMap { day in day.max { $0.date < $1.date } }
            .sorted { $0.date < $1.date }
    }

    /// Day 1's reading, else the evening before's, else the day after's,
    /// the same window the start-day sheet asks in.
    static func dayOneBaseline(_ daily: [Reading], plan: ProgramPlan, calendar: Calendar) -> Reading? {
        let start = plan.start(in: calendar)
        func on(_ offset: Int) -> Reading? {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            return daily.first { calendar.isDate($0.date, inSameDayAs: day) }
        }
        let eveningBefore = on(-ProgramDayEngine.dayOneLeadDays).flatMap {
            calendar.component(.hour, from: $0.date) >= ProgramDayEngine.eveningStartHour ? $0 : nil
        }
        return on(0) ?? eveningBefore ?? on(ProgramDayEngine.dayOneGraceDays)
    }

    /// Least-squares line through the points, ending at the first and last
    /// reading. Empty below two days.
    static func trendLine(_ points: [Point]) -> [Point] {
        guard points.count >= 2, let first = points.first, let last = points.last else { return [] }
        let xs = points.map { $0.date.timeIntervalSince(first.date) }
        let ys = points.map(\.value)
        let count = Double(points.count)
        let meanX = xs.reduce(0, +) / count
        let meanY = ys.reduce(0, +) / count
        var covariance = 0.0
        var variance = 0.0
        for (x, y) in zip(xs, ys) {
            covariance += (x - meanX) * (y - meanY)
            variance += (x - meanX) * (x - meanX)
        }
        guard variance > 0 else { return [] }
        let slope = covariance / variance
        let intercept = meanY - slope * meanX
        return [
            Point(date: first.date, value: intercept),
            Point(date: last.date, value: intercept + slope * xs[xs.count - 1]),
        ]
    }
}
