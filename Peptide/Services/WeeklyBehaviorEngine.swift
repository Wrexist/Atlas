import Foundation

/// "Is it working?" for one ISO week, in numbers: the closed days' average
/// score against the week before, how often habits were done, the week's
/// plan and how far it got, the weight change the weekly check-in reads,
/// and the most-trained lift's e1RM over the last four weeks. Feeds the
/// weekly recap and Ask Winday's brief; each fact is left out without data.
enum WeeklyBehaviorEngine {

    /// The lift's change is measured over this many weeks.
    static let liftWeeks = 4

    struct Facts: Codable, Hashable, Sendable {
        var dayScore: DayScore?
        /// Share of due habit-days done this week, 0...1.
        var habitsDone: Double?
        var plan: Plan?
        /// The weekly check-in's change: this week's average weigh-in
        /// against last week's, in kg.
        var weightChangeKg: Double?
        var topLift: Lift?

        var isEmpty: Bool {
            dayScore == nil && habitsDone == nil && plan == nil && weightChangeKg == nil && topLift == nil
        }
    }

    struct DayScore: Codable, Hashable, Sendable {
        /// Mean score of the week's closed days, 0-100.
        let average: Int
        let closedDays: Int
        /// The week before's mean; nil when no day was closed then.
        let previousAverage: Int?
    }

    /// The week's WOOP goal and its count.
    struct Plan: Codable, Hashable, Sendable {
        let kind: WeeklyIntention.Wish.Kind
        let target: Int
        /// Nil when the count can't be read: steps and nights need Health,
        /// protein days a protein target.
        let done: Int?
    }

    struct Lift: Codable, Hashable, Sendable {
        /// Stays on device: the weekly payload carries numbers only, and
        /// Ask Winday names the lift from it.
        var exerciseID: String? = nil
        /// Latest e1RM, kg.
        let latestKg: Double
        /// Against the lift's first workout in the last `liftWeeks` weeks.
        let changeKg: Double

        private enum CodingKeys: String, CodingKey {
            case latestKg, changeKg
        }
    }

    struct Inputs {
        var days: [WinsDay] = []
        var habits: [Habit] = []
        var habitEntries: [HabitEntry] = []
        var frozenDayKeys: Set<String> = []
        var pausedDayKeys: Set<String> = []
        var intention: WeeklyIntention?
        var planFacts = WeeklyIntentionEngine.Facts()
        /// Whether `planFacts` carries Health's steps, and its nights, for
        /// the whole week.
        var stepsCounted = false
        var nightsCounted = false
        var weights: [WeightEntry] = []
        /// `DayKey.compact` days left out of the weight change, as the
        /// weekly check-in leaves them out.
        var uncountedWeighInDays: Set<String> = []
        var sessions: [WorkoutSession] = []
    }

    /// The facts for the ISO week holding `date`, read up to `now`; nil
    /// when none has data.
    static func facts(_ inputs: Inputs, weekOf date: Date, now: Date, calendar: Calendar) -> Facts? {
        guard let week = WeeklyIntentionEngine.week(containing: date, calendar: calendar) else { return nil }
        // The week's last moment, or now while it runs.
        let end = min(now, week.upperBound.addingTimeInterval(-1))
        let weights = inputs.weights.filter {
            !UncountedDaysEngine.contains(inputs.uncountedWeighInDays, $0.date, calendar: calendar)
        }
        let facts = Facts(
            dayScore: dayScore(inputs.days, week: week, calendar: calendar),
            habitsDone: habitsDone(inputs, week: week, end: end, calendar: calendar),
            plan: plan(inputs, week: week, calendar: calendar),
            weightChangeKg: weightChange(weights, end: end, calendar: calendar),
            topLift: topLift(inputs.sessions, end: end, calendar: calendar)
        )
        return facts.isEmpty ? nil : facts
    }

    // MARK: - Day score

    static func dayScore(_ days: [WinsDay], week: Range<Date>, calendar: Calendar) -> DayScore? {
        let scores = closedScores(days, in: week)
        guard !scores.isEmpty else { return nil }
        let previous = calendar.date(byAdding: .day, value: -7, to: week.lowerBound)
            .map { closedScores(days, in: $0..<week.lowerBound) } ?? []
        return DayScore(
            average: mean(scores),
            closedDays: scores.count,
            previousAverage: previous.isEmpty ? nil : mean(previous)
        )
    }

    private static func closedScores(_ days: [WinsDay], in range: Range<Date>) -> [Int] {
        days.filter { range.contains($0.day) }.compactMap { day in
            day.dayResult.flatMap { $0.closedAt == nil ? nil : $0.score }
        }
    }

    private static func mean(_ values: [Int]) -> Int {
        Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }

    // MARK: - Habits

    /// Monday through the week's last day, or today while it runs. Today's
    /// unfinished habits aren't missed yet.
    static func habitsDone(_ inputs: Inputs, week: Range<Date>, end: Date, calendar: Calendar) -> Double? {
        let lastDay = calendar.startOfDay(for: end)
        guard lastDay >= week.lowerBound else { return nil }
        let days = (calendar.dateComponents([.day], from: week.lowerBound, to: lastDay).day ?? 0) + 1
        let isRunning = end < week.upperBound.addingTimeInterval(-1)
        return HabitsService.completionRate(
            habits: inputs.habits,
            entries: inputs.habitEntries,
            days: days,
            endingOn: lastDay,
            pendingDay: isRunning ? end : nil,
            frozenDayKeys: inputs.frozenDayKeys,
            pausedDayKeys: inputs.pausedDayKeys,
            calendar: calendar
        )
    }

    // MARK: - Plan

    static func plan(_ inputs: Inputs, week: Range<Date>, calendar: Calendar) -> Plan? {
        guard let intention = inputs.intention,
              intention.weekKey == WeeklyIntentionEngine.weekKey(for: week.lowerBound, calendar: calendar)
        else { return nil }
        let wish = intention.wish
        let done = isCountable(wish.kind, inputs: inputs)
            ? WeeklyIntentionEngine.done(wish, facts: inputs.planFacts, in: week, calendar: calendar)
            : nil
        return Plan(kind: wish.kind, target: wish.count, done: done)
    }

    private static func isCountable(_ kind: WeeklyIntention.Wish.Kind, inputs: Inputs) -> Bool {
        switch kind {
        case .sessions: true
        case .protein: (inputs.planFacts.proteinTargetG ?? 0) > 0
        case .steps: inputs.stepsCounted
        case .bedtime: inputs.nightsCounted
        }
    }

    // MARK: - Weight

    /// The weekly check-in's change for the seven days ending with `end`.
    static func weightChange(_ weights: [WeightEntry], end: Date, calendar: Calendar) -> Double? {
        let weeks = (0..<4).compactMap { WeeklyCheckInEngine.week($0, before: end, calendar: calendar) }
        guard weeks.count == 4 else { return nil }
        let trend = WeightTrendEngine.points(weights, since: weeks[3].lowerBound, calendar: calendar)
        return WeeklyCheckInEngine.weightSection(weights, trend: trend, weeks: weeks, calendar: calendar)?.changeKgPerWeek
    }

    // MARK: - Lift

    /// The lift trained in the most workouts of the last `liftWeeks` weeks
    /// whose e1RM moved since its first of them, measured as the exercise
    /// page measures it.
    static func topLift(_ sessions: [WorkoutSession], end: Date, calendar: Calendar) -> Lift? {
        guard let start = calendar.date(byAdding: .day, value: -7 * liftWeeks, to: calendar.startOfDay(for: end))
        else { return nil }
        let history = sessions.filter { $0.finishedAt != nil && $0.startedAt <= end }
        var counts: [String: Int] = [:]
        for session in history where session.startedAt >= start {
            for id in Set(session.exercises.map(\.exerciseID)) { counts[id, default: 0] += 1 }
        }
        let ranked = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        for (id, _) in ranked {
            guard let curve = StrengthCurveEngine.curve(history, exerciseID: id, isBodyweight: false, programStart: start, calendar: calendar),
                  curve.baseline.date >= start, let change = curve.change
            else { continue }
            return Lift(exerciseID: id, latestKg: curve.latest.value, changeKg: change)
        }
        return nil
    }
}
