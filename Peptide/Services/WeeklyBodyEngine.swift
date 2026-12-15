import Foundation

/// "Your body this week" in the weekly recap: up to four short facts from
/// Apple Health, each set against the user's own usual: time asleep
/// against the week before, overnight HRV and resting heart rate against
/// the 28-day normal, training load against the usual week, stress
/// while still against the week before, one recovery pattern, and what
/// drained energy most. Information only: a change smaller than the ordinary
/// week-to-week wobble reads steady, and nothing here judges a value good
/// or bad. Pure value-in / value-out so it tests without HealthKit.
enum WeeklyBodyEngine {

    struct Fact: Codable, Hashable, Sendable {
        enum Kind: String, Codable, Hashable, Sendable {
            case sleep, hrv, restingHeartRate, trainingLoad, stress, recoveryPattern, energy
        }

        enum Direction: String, Codable, Hashable, Sendable {
            case up, down, steady
        }

        let kind: Kind
        let direction: Direction
        /// Mean seconds asleep a night, median ms, median bpm, the week's
        /// load, the mean of daily stress, or for a recovery pattern the HRV difference in percent.
        let value: Double
        /// What `value` is set against: last week's mean time asleep, the
        /// 28-day normal or the usual week. Nil for a recovery pattern.
        let reference: Double?
        /// The habit a recovery pattern is about.
        var factor: RecoveryDriversEngine.Factor?
        /// For energy, the one or two drains that cost most, biggest
        /// first, as `BodyEnergyEngine.Factor` names.
        var drains: [String]?
    }

    /// Already loaded from Apple Health; nights and vitals are keyed by
    /// the start of the day the night ended.
    struct Inputs: Sendable {
        var nights: [SleepScoreEngine.Night] = []
        /// Overnight HRV (ms) per wake-up day.
        var hrv: [Date: Double] = [:]
        /// Resting heart rate (bpm) per wake-up day.
        var restingHeartRate: [Date: Double] = [:]
        /// Built as of the recap week, so its last week is that week and
        /// its usual week comes from the weeks before.
        var trainingLoad: TrainingLoadEngine.Summary?
        var recoveryPatterns: RecoveryDriversEngine.Result?
        /// Daily stress while still, from `StressTrendEngine`.
        var stressDays: [StressTrendEngine.DaySummary] = []
        /// The recap week has ended. A week still running can't yet be
        /// called light, only heavy.
        var weekIsOver = false
    }

    static let maxFacts = 4
    /// Smaller changes than these read as steady.
    static let steadySleep: TimeInterval = 15 * 60
    static let steadyHRVPercent = 5.0
    static let steadyRestingHeartRate = 2.0
    /// Nights a week needs before its average says anything.
    static let minimumNightsPerWeek = 3
    /// Days before the week the normal is the median of, and the nights it needs.
    static let baselineDays = NightlyVitalsEngine.baselineWindowNights
    static let minimumBaselineNights = NightlyVitalsEngine.minBaselineNights

    /// Facts for the week starting at `weekStart`, in reading order. With
    /// more than four, resting heart rate gives way first (it shares the
    /// overnight slot with HRV), then stress.
    static func facts(_ inputs: Inputs, weekStart: Date, calendar: Calendar) -> [Fact] {
        guard let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart),
              let previousStart = calendar.date(byAdding: .day, value: -7, to: weekStart),
              let baselineStart = calendar.date(byAdding: .day, value: -baselineDays, to: weekStart) else { return [] }
        let thisWeek = weekStart..<weekEnd
        let baseline = baselineStart..<weekStart

        var facts = [
            sleepFact(inputs.nights, thisWeek: thisWeek, lastWeek: previousStart..<weekStart, calendar: calendar),
            vitalFact(.hrv, inputs.hrv, thisWeek: thisWeek, baseline: baseline),
            vitalFact(.restingHeartRate, inputs.restingHeartRate, thisWeek: thisWeek, baseline: baseline),
            inputs.trainingLoad.flatMap { trainingLoadFact($0, weekStart: weekStart, weekIsOver: inputs.weekIsOver) },
            stressFact(inputs.stressDays, thisWeek: thisWeek, lastWeek: previousStart..<weekStart),
            inputs.recoveryPatterns.flatMap(recoveryPatternFact),
        ].compactMap { $0 }
        for kind in [Fact.Kind.restingHeartRate, .stress] where facts.count > maxFacts {
            facts.removeAll { $0.kind == kind }
        }
        return Array(facts.prefix(maxFacts))
    }

    // MARK: - Facts

    private static func sleepFact(
        _ nights: [SleepScoreEngine.Night],
        thisWeek: Range<Date>,
        lastWeek: Range<Date>,
        calendar: Calendar
    ) -> Fact? {
        func asleep(in week: Range<Date>) -> [Double] {
            nights.filter { week.contains(calendar.startOfDay(for: $0.end)) }.map(\.asleep)
        }
        let week = asleep(in: thisWeek)
        let before = asleep(in: lastWeek)
        guard week.count >= minimumNightsPerWeek, before.count >= minimumNightsPerWeek else { return nil }
        let average = mean(week)
        let previous = mean(before)
        return Fact(
            kind: .sleep,
            direction: direction(average - previous, steadyWithin: steadySleep),
            value: average,
            reference: previous
        )
    }

    private static func vitalFact(
        _ kind: Fact.Kind,
        _ series: [Date: Double],
        thisWeek: Range<Date>,
        baseline: Range<Date>
    ) -> Fact? {
        let week = series.filter { thisWeek.contains($0.key) }.map(\.value)
        let earlier = series.filter { baseline.contains($0.key) }.map(\.value)
        guard week.count >= minimumNightsPerWeek, earlier.count >= minimumBaselineNights,
              let value = median(week), let normal = median(earlier), normal > 0 else { return nil }
        let change = kind == .hrv
            ? direction((value - normal) / normal * 100, steadyWithin: steadyHRVPercent)
            : direction(value - normal, steadyWithin: steadyRestingHeartRate)
        return Fact(kind: kind, direction: change, value: value, reference: normal)
    }

    /// The recap week's own load against the usual week, with the
    /// training load card's thresholds.
    private static func trainingLoadFact(_ summary: TrainingLoadEngine.Summary, weekStart: Date, weekIsOver: Bool) -> Fact? {
        guard summary.trend != .learning, let usual = summary.usual,
              let week = summary.weeks.first(where: { $0.start == weekStart }) else { return nil }
        let direction: Fact.Direction
        if week.load > usual * TrainingLoadEngine.higherRatio {
            direction = .up
        } else if weekIsOver, week.load < usual * TrainingLoadEngine.lowerRatio {
            direction = .down
        } else {
            direction = .steady
        }
        return Fact(kind: .trainingLoad, direction: direction, value: week.load, reference: usual)
    }

    /// The week's mean daily stress against the week before, with the
    /// Biology card's smallest difference worth naming.
    private static func stressFact(
        _ days: [StressTrendEngine.DaySummary],
        thisWeek: Range<Date>,
        lastWeek: Range<Date>
    ) -> Fact? {
        let week = days.filter { thisWeek.contains($0.date) }.map { Double($0.average) }
        let before = days.filter { lastWeek.contains($0.date) }.map { Double($0.average) }
        guard week.count >= minimumNightsPerWeek, before.count >= minimumNightsPerWeek else { return nil }
        let average = mean(week)
        let previous = mean(before)
        return Fact(
            kind: .stress,
            direction: direction(average - previous, steadyWithin: Double(StressTrendEngine.minDifference)),
            value: average,
            reference: previous
        )
    }

    /// The largest pattern only; the engine already left out anything
    /// under its meaningful difference.
    private static func recoveryPatternFact(_ result: RecoveryDriversEngine.Result) -> Fact? {
        guard case .patterns(let effects, _) = result, let top = effects.first, top.percent != 0 else { return nil }
        return Fact(
            kind: .recoveryPattern,
            direction: top.percent > 0 ? .up : .down,
            value: top.percent,
            reference: nil,
            factor: top.factor
        )
    }

    /// Drains worth naming: a day costs at least this on average.
    static let energyDrainPoints = 3.0
    /// Always there or not a habit, so never "what drained you".
    static let unnamedDrains: Set<BodyEnergyEngine.Factor> = [.awake, .personal, .rhythm]

    /// The week's biggest energy drains besides the steady cost of being
    /// awake: the average a day each cost over the days with a record, the
    /// top one or two that cost enough to name. `value` is the biggest
    /// one's average, as a positive number of points. Worked out from this
    /// device's `EnergyHistory` where the recap is shown, never stored
    /// with it, so it stays on the device.
    static func energyFact(_ days: [Date: [String: Int]], thisWeek: Range<Date>) -> Fact? {
        let week = days.filter { thisWeek.contains($0.key) }.map(\.value)
        guard week.count >= minimumNightsPerWeek else { return nil }
        var totals: [String: Int] = [:]
        for day in week {
            for (factor, points) in day where points < 0 {
                guard let known = BodyEnergyEngine.Factor(rawValue: factor), !unnamedDrains.contains(known) else { continue }
                totals[factor, default: 0] += points
            }
        }
        let days = Double(week.count)
        var averages: [(factor: String, points: Double)] = []
        for (factor, total) in totals {
            let points = -Double(total) / days
            if points >= energyDrainPoints { averages.append((factor, points)) }
        }
        averages.sort { lhs, rhs in
            lhs.points == rhs.points ? lhs.factor < rhs.factor : lhs.points > rhs.points
        }
        guard let top = averages.first else { return nil }
        return Fact(
            kind: .energy,
            direction: .down,
            value: top.points,
            reference: nil,
            drains: averages.prefix(2).map { $0.factor }
        )
    }

    // MARK: - Helpers

    static func direction(_ change: Double, steadyWithin threshold: Double) -> Fact.Direction {
        if abs(change) < threshold { return .steady }
        return change > 0 ? .up : .down
    }

    private static func mean(_ values: [Double]) -> Double {
        values.reduce(0, +) / Double(values.count)
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
