import Foundation

/// The training period's milestone look-back: on day 28 the Now card
/// offers a one-minute "how did it go", open through day 31 when missed,
/// and gone for good once done. Weeks 3 to 6 are where the novelty wears
/// off, so this is a small reward and a review, not a freeze. Built so
/// days 56 and 84 can join `days` later; only 28 ships.
enum MilestoneReviewEngine {
    /// Program days that get a review.
    static let days = [28]
    /// A missed review stays open this many days after its own.
    static let graceDays = 3

    /// How the four weeks went, in one honest line.
    enum Verdict: Equatable, Sendable {
        /// Most days met the minimum.
        case steady
        /// Around half did.
        case partly
        /// Fewer than that.
        case thin
    }

    struct Lift: Equatable, Sendable {
        let exerciseID: String
        /// Latest e1RM in the window, kilograms.
        let latestKg: Double
        /// Signed change from the period's first workout of the lift.
        let changeKg: Double
    }

    struct Summary: Equatable, Sendable {
        /// The milestone day, 28.
        let day: Int
        let minimumDaysMet: Int
        /// Days a routine pause covered and the minimum wasn't met. They
        /// leave the verdict instead of counting as missed.
        var pausedDays = 0
        let workouts: Int
        /// Nil until day 1 and a later day both have a weigh-in.
        let weightChangeKg: Double?
        /// Up to three, the most-trained first.
        let lifts: [Lift]
        /// Nil without a protein target.
        let proteinDaysOnTarget: Int?
        let verdict: Verdict

        var weeks: Int { day / 7 }
    }

    static let maxLifts = 3
    /// Share of days met at or above which the period reads as steady.
    static let steadyShare = 0.7
    static let partlyShare = 0.4

    /// The record a finished or skipped review is kept under. Keyed by
    /// the start day too, so a new period gets its own reviews.
    static func key(_ plan: ProgramPlan, day: Int) -> String {
        "\(plan.startDay)#\(day)"
    }

    /// The milestone to offer on `now`: one whose day has come and whose
    /// grace hasn't passed, not done, and not put off today. Nil without
    /// a start day.
    static func due(
        plan: ProgramPlan?,
        now: Date,
        done: Set<String>,
        snoozedOn: String?,
        calendar: Calendar
    ) -> Int? {
        guard let plan else { return nil }
        guard snoozedOn != DayKey.dashed(now, calendar: calendar) else { return nil }
        let today = dayNumber(of: now, in: plan, calendar: calendar)
        return days.first { day in
            (day...day + graceDays).contains(today) && !done.contains(key(plan, day: day))
        }
    }

    /// Day 1 is 1. Counted in calendar days, so a daylight-saving change
    /// in between doesn't move it.
    static func dayNumber(of date: Date, in plan: ProgramPlan, calendar: Calendar) -> Int {
        let start = plan.start(in: calendar)
        let index = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day ?? 0
        return index + 1
    }

    /// Days 1 through `day`, read up to `now` when it's earlier.
    /// `proteinG` gives the protein eaten on a day. `pausedDayKeys` are
    /// the days a routine pause covered (`RoutinePause.dayKeys`).
    static func summary(
        day: Int,
        plan: ProgramPlan,
        now: Date,
        metDayKeys: Set<String>,
        pausedDayKeys: Set<String> = [],
        sessions: [WorkoutSession],
        weights: [WeightEntry],
        proteinTargetG: Int?,
        proteinG: (Date) -> Int,
        calendar: Calendar
    ) -> Summary {
        let start = plan.start(in: calendar)
        let windowEnd = calendar.date(byAdding: .day, value: day, to: start) ?? start
        let end = min(now, windowEnd)
        let lastDay = calendar.date(byAdding: .day, value: day - 1, to: start) ?? start
        let startKey = DayKey.compact(start, calendar: calendar)
        let lastKey = DayKey.compact(lastDay, calendar: calendar)
        let inPeriod = { (key: String) in key >= startKey && key <= lastKey }
        let met = metDayKeys.filter(inPeriod).count
        let paused = pausedDayKeys.subtracting(metDayKeys).filter(inPeriod).count

        let inWindow = sessions.filter { $0.finishedAt != nil && $0.startedAt >= start && $0.startedAt < end }
        let elapsed = max(0, min(day, dayNumber(of: end, in: plan, calendar: calendar)))

        return Summary(
            day: day,
            minimumDaysMet: met,
            pausedDays: paused,
            workouts: inWindow.count,
            weightChangeKg: ProgramDayEngine.weightChange(weights, plan: plan, on: end, calendar: calendar),
            lifts: lifts(sessions.filter { $0.startedAt < end }, inWindow: inWindow, start: start, calendar: calendar),
            proteinDaysOnTarget: proteinTargetG.flatMap { target in
                target > 0 ? proteinDays(target: target, elapsed: elapsed, start: start, proteinG: proteinG, calendar: calendar) : nil
            },
            verdict: verdict(met: met, of: day - paused)
        )
    }

    static func verdict(met: Int, of days: Int) -> Verdict {
        guard days > 0 else { return .thin }
        let share = Double(met) / Double(days)
        if share >= steadyShare { return .steady }
        return share >= partlyShare ? .partly : .thin
    }

    /// The lifts trained most in the window whose e1RM has moved since
    /// the period's first week, measured as the exercise page measures it.
    private static func lifts(_ sessions: [WorkoutSession], inWindow: [WorkoutSession], start: Date, calendar: Calendar) -> [Lift] {
        var counts: [String: Int] = [:]
        for session in inWindow {
            for id in Set(session.exercises.map(\.exerciseID)) { counts[id, default: 0] += 1 }
        }
        let ranked = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        var result: [Lift] = []
        for (id, _) in ranked where result.count < maxLifts {
            guard let curve = StrengthCurveEngine.curve(sessions, exerciseID: id, isBodyweight: false, programStart: start, calendar: calendar),
                  curve.fromDayOne, let change = curve.change
            else { continue }
            result.append(Lift(exerciseID: id, latestKg: curve.latest.value, changeKg: change))
        }
        return result
    }

    private static func proteinDays(target: Int, elapsed: Int, start: Date, proteinG: (Date) -> Int, calendar: Calendar) -> Int {
        (0..<elapsed).filter { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return false }
            return proteinG(day) >= target
        }.count
    }
}
