import Foundation

/// Stress over the last weeks for Biology: one average per day, and what
/// lines up with lower or higher stress for this user. Workdays against
/// days off, nights of seven hours or more against shorter ones, training
/// days against rest days. A link is only named with ten days on each
/// side and five points between them; it is an association, never a
/// cause. Pure value-in / value-out.
enum StressTrendEngine {

    static let windowDays = 30
    static let shownDays = 14
    static let minDaysPerGroup = 10
    static let minDifference = 5
    /// A day needs this much still, scored time to count.
    static let minScoredMinutes = 60
    static let wellSleptHours = 7.0

    struct DaySummary: Equatable, Sendable {
        /// Start of the day.
        let date: Date
        let average: Int
        let highMinutes: Int
    }

    enum Factor: String, CaseIterable, Sendable {
        case work, sleep, training
    }

    /// Average stress on days with the factor and without it.
    struct Comparison: Equatable, Sendable {
        let factor: Factor
        let with: Int
        let without: Int
    }

    struct Summary: Equatable, Sendable {
        /// The last `shownDays` days with data, oldest first.
        let days: [DaySummary]
        /// Average over the shown days.
        let average: Int
        /// Biggest difference first.
        let comparisons: [Comparison]
        /// Whether the estimate follows the user's logged moods.
        var calibration: StressCalibrationEngine.Result?
    }

    /// The days marked for each factor, as starts of days.
    struct Marks: Equatable, Sendable {
        var workdays: Set<Date> = []
        /// Days that followed a night of `wellSleptHours` or more.
        var wellSlept: Set<Date> = []
        var trainingDays: Set<Date> = []
    }

    /// Nil with too few days to show a trend.
    static func summary(_ days: [DaySummary], marks: Marks) -> Summary? {
        let sorted = days.sorted { $0.date < $1.date }
        let shown = Array(sorted.suffix(shownDays))
        guard shown.count >= 3 else { return nil }
        let comparisons = Factor.allCases
            .compactMap { compare($0, days: sorted, marked: marks.days(for: $0)) }
            .sorted { abs($0.with - $0.without) > abs($1.with - $1.without) }
        return Summary(days: shown, average: mean(shown.map(\.average)), comparisons: comparisons)
    }

    private static func compare(_ factor: Factor, days: [DaySummary], marked: Set<Date>) -> Comparison? {
        let with = days.filter { marked.contains($0.date) }.map(\.average)
        let without = days.filter { !marked.contains($0.date) }.map(\.average)
        guard with.count >= minDaysPerGroup, without.count >= minDaysPerGroup else { return nil }
        let comparison = Comparison(factor: factor, with: mean(with), without: mean(without))
        return abs(comparison.with - comparison.without) >= minDifference ? comparison : nil
    }

    private static func mean(_ values: [Int]) -> Int {
        Int((Double(values.reduce(0, +)) / Double(max(1, values.count))).rounded())
    }

    /// One day's summary from a full day run through `StressEngine`.
    static func daySummary(_ day: StressEngine.Day, date: Date) -> DaySummary? {
        guard day.hasData, day.scoredMinutes >= minScoredMinutes, let average = day.average else { return nil }
        return DaySummary(date: date, average: average, highMinutes: day.minutes[.high] ?? 0)
    }
}

extension StressTrendEngine.Marks {
    func days(for factor: StressTrendEngine.Factor) -> Set<Date> {
        switch factor {
        case .work: workdays
        case .sleep: wellSlept
        case .training: trainingDays
        }
    }
}
