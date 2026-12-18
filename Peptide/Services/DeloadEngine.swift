import Foundation

/// Decides when a block of training has earned a lighter week: the
/// training period's planned deload weeks (6 and 12), volume that has
/// climbed week after week, lifts that stopped moving, or a week of
/// training on short nights. Reads only weeks that have ended, so the
/// verdict holds for the whole current week and a deload week's own
/// lighter sessions don't cancel it midway. HRV is never read: a low HRV
/// alone is too weak a sign to take a whole week down.
enum DeloadEngine {

    enum Reason: Equatable, Sendable {
        /// Week `week` of the training period, planned from its start.
        case planned(week: Int)
        /// `underFueled`: last week also ran a steep deficit short on
        /// protein (`isUnderFueled`), so the advice adds eating.
        case risingVolume(underFueled: Bool)
        case stalledLifts(underFueled: Bool)
        /// Last week had `count` short nights and still `minimumTrainedDays`
        /// or more workouts.
        case shortNights(count: Int)
    }

    /// Last week's sleep and food, read beside its workouts. Nights and
    /// intake may reach past last week; only its days are read.
    struct Week: Sendable {
        var nights: [SleepScoreEngine.Night] = []
        /// Days whose intake counts: the caller leaves out days marked
        /// incomplete or paused, and may leave out days outside last week.
        var intake: [DailyConsumption] = []
        var maintenanceKcal: Int?
        var proteinTargetG: Int?
        var weightKg: Double?

        static let none = Week()
    }

    /// Every sixth week of a training period is a deload week.
    static let plannedEvery = 6

    /// Consecutive training weeks, each with more volume than the last.
    static let risingWeeks = 4
    /// How much a week must beat the one before to count as a rise. Double
    /// progression nudges volume up every session, so "any increase" made
    /// a kilogram of extra volume look like an overreaching block.
    static let minimumRise = 1.03
    static let stalledLiftCount = 3
    /// Stalls only count when they're most of what the user trains, so a
    /// couple of stubborn isolation lifts don't call a deload on their own.
    static let stalledShare = 0.5
    static let stallLookbackWeeks = 4
    /// A lift has stalled when its last this-many sessions brought no progress.
    static let stallSessions = 3

    /// Nights under `ReadinessEngine.shortSleepHours` in a week that,
    /// with `minimumTrainedDays` workouts, earn a deload.
    static let shortNightCount = 4
    /// Training days a week needs before short nights count against it:
    /// a week mostly off needs no deload after it.
    static let minimumTrainedDays = 3
    /// Logged days a week needs before its eating is read.
    static let minimumLoggedDays = 4
    /// Protein under this share of the target, averaged over logged days,
    /// is short of it.
    static let lowProteinShare = 0.8

    /// A day counts as logged from `AdaptiveTDEEEngine.minLoggedDayKcal`,
    /// as everywhere else, so a half-logged day doesn't read as a deficit.
    static func isLogged(_ day: DailyConsumption) -> Bool {
        day.caloriesKcal >= AdaptiveTDEEEngine.minLoggedDayKcal
    }

    /// A deload the user turned down: the week it covered and the workout
    /// they turned it down in.
    struct Decline: Codable, Equatable, Sendable {
        let weekStart: Date
        let sessionID: UUID
    }

    /// Whether a turned-down deload still holds for a workout at `now`:
    /// for the rest of that week, except in the workout it was turned down
    /// in, where the user can still switch back to it.
    static func isDeclined(_ decline: Decline?, for sessionID: UUID?, now: Date, calendar: Calendar) -> Bool {
        guard let decline, decline.sessionID != sessionID,
              let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now) else { return false }
        return thisWeek.start == decline.weekStart
    }

    /// The training period's week holding `date`, 1-based; nil outside it.
    /// Weeks follow the calendar, like every other weekly verdict here, so
    /// week 1 is the calendar week holding day 1 and a turned-down or
    /// already-taken deload always covers the same days as the planned one.
    static func programWeek(_ plan: ProgramPlan, on date: Date, calendar: Calendar) -> Int? {
        let start = plan.start(in: calendar)
        guard let end = calendar.date(byAdding: .day, value: plan.lengthDays, to: start),
              date >= start, date < end,
              let firstWeek = calendar.dateInterval(of: .weekOfYear, for: start)?.start,
              let thisWeek = calendar.dateInterval(of: .weekOfYear, for: date)?.start,
              let weeks = calendar.dateComponents([.weekOfYear], from: firstWeek, to: thisWeek).weekOfYear
        else { return nil }
        return weeks + 1
    }

    /// Whether week `week` of `plan` is a planned deload: weeks 6 and 12,
    /// but never a calendar week that runs past the end of the period.
    static func isPlannedDeload(week: Int, in plan: ProgramPlan, calendar: Calendar) -> Bool {
        let start = plan.start(in: calendar)
        guard week % plannedEvery == 0,
              let firstWeek = calendar.dateInterval(of: .weekOfYear, for: start)?.start,
              let weekEnd = calendar.date(byAdding: .weekOfYear, value: week, to: firstWeek),
              let end = calendar.date(byAdding: .day, value: plan.lengthDays, to: start)
        else { return false }
        return weekEnd <= end
    }

    /// Next week's planned deload, for the heads-up the week before. Asks
    /// `reason` about next week, so a recent deload that will hold it off
    /// shows no heads-up either.
    static func plannedDeloadAhead(_ plan: ProgramPlan, history: [WorkoutSession], on date: Date, calendar: Calendar) -> Int? {
        guard let week = programWeek(plan, on: date, calendar: calendar),
              !isPlannedDeload(week: week, in: plan, calendar: calendar),
              let thisWeek = calendar.dateInterval(of: .weekOfYear, for: date),
              case .planned(let next)? = reason(history: history, now: thisWeek.end, calendar: calendar, plan: plan)
        else { return nil }
        return next
    }

    /// This week's deload, planned or earned. A planned week comes first,
    /// but a deload taken in the last few weeks still holds it off: two
    /// light weeks so close together cost more than they give. `week` is
    /// last week's sleep and food, built only when a reason needs it.
    static func reason(
        history: [WorkoutSession],
        now: Date,
        calendar: Calendar,
        plan: ProgramPlan? = nil,
        week: @autoclosure () -> Week = .none
    ) -> Reason? {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now),
              let lastWeekStart = calendar.date(byAdding: .weekOfYear, value: -1, to: thisWeek.start)
        else { return nil }
        let lastWeek = lastWeekStart..<thisWeek.start
        let finished = history
            .filter { $0.finishedAt != nil && $0.dayAnchor < thisWeek.start }
            .sorted { $0.dayAnchor < $1.dayAnchor }
        guard let lookbackStart = calendar.date(byAdding: .weekOfYear, value: -stallLookbackWeeks, to: thisWeek.start)
        else { return nil }
        let recent = finished.filter { $0.dayAnchor >= lookbackStart }
        // A deload just taken needs time to pay off before another is due.
        guard !recent.contains(where: { $0.adjustment == .deload }) else { return nil }
        if let plan, let planWeek = programWeek(plan, on: now, calendar: calendar),
           isPlannedDeload(week: planWeek, in: plan, calendar: calendar) {
            return .planned(week: planWeek)
        }
        if risingVolumeWeeks(finished, before: thisWeek.start, calendar: calendar) >= risingWeeks {
            return .risingVolume(underFueled: isUnderFueled(week(), in: lastWeek))
        }
        let (stalled, tracked) = stalledLifts(recent)
        if stalled >= stalledLiftCount, Double(stalled) >= Double(tracked) * stalledShare {
            return .stalledLifts(underFueled: isUnderFueled(week(), in: lastWeek))
        }
        guard TrainingWeekEngine.trainedDays(finished, in: lastWeek, calendar: calendar) >= minimumTrainedDays
        else { return nil }
        let nights = shortNights(week().nights, in: lastWeek)
        guard nights >= shortNightCount else { return nil }
        return .shortNights(count: nights)
    }

    /// The week before `now`'s, whose sleep and food `reason` reads. Nil
    /// when `now` falls in a later week than `today`: a look-ahead's last
    /// week is still running, so its nights and meals aren't all in.
    static func lastWeekInterval(before now: Date, today: Date, calendar: Calendar) -> Range<Date>? {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now),
              let currentWeek = calendar.dateInterval(of: .weekOfYear, for: today),
              thisWeek.start <= currentWeek.start,
              let lastWeekStart = calendar.date(byAdding: .weekOfYear, value: -1, to: thisWeek.start)
        else { return nil }
        return lastWeekStart..<thisWeek.start
    }

    /// Nights ending in `interval` with some sleep recorded, but under
    /// `ReadinessEngine.shortSleepHours`. A night Health has no sleep for
    /// counts as nothing, not as short.
    static func shortNights(_ nights: [SleepScoreEngine.Night], in interval: Range<Date>) -> Int {
        nights.filter {
            interval.contains($0.end) && $0.asleep > 0 && $0.asleep < ReadinessEngine.shortSleepHours * 3600
        }.count
    }

    /// Whether the logged days in `interval` averaged a deficit steeper
    /// than `DietPhase.steepDeficitKcal` below maintenance and protein
    /// under `lowProteinShare` of the target. Needs `minimumLoggedDays`
    /// (`isLogged`): a couple of logged days say little about a week's
    /// eating.
    static func isUnderFueled(_ week: Week, in interval: Range<Date>) -> Bool {
        let logged = week.intake.filter { isLogged($0) && interval.contains($0.date) }
        guard logged.count >= minimumLoggedDays,
              let maintenance = week.maintenanceKcal, maintenance > 0,
              let target = week.proteinTargetG, target > 0
        else { return false }
        let days = Double(logged.count)
        let kcal = Double(logged.reduce(0) { $0 + $1.caloriesKcal }) / days
        let protein = Double(logged.reduce(0) { $0 + $1.proteinG }) / days
        return Double(maintenance) - kcal > DietPhase.steepDeficitKcal(atKg: week.weightKg)
            && protein < Double(target) * lowProteinShare
    }

    /// Length of the run of back-to-back weeks before `weekStart` whose
    /// volume rose week on week by at least `minimumRise`. A week without
    /// volume ends the run, and so does the week holding the first workout
    /// in `sessions`: it is usually partial, so the first full week always
    /// looked like a rise.
    static func risingVolumeWeeks(_ sessions: [WorkoutSession], before weekStart: Date, calendar: Calendar) -> Int {
        guard let firstDay = sessions.map(\.dayAnchor).min() else { return 0 }
        var volumes: [Double] = []   // newest first
        var end = weekStart
        while volumes.count < risingWeeks,
              let start = calendar.date(byAdding: .weekOfYear, value: -1, to: end),
              start > firstDay {
            let volume = sessions
                .filter { $0.dayAnchor >= start && $0.dayAnchor < end }
                .reduce(0) { $0 + $1.totalVolumeKg }
            guard volume > 0 else { break }
            volumes.append(volume)
            end = start
        }
        guard !volumes.isEmpty else { return 0 }
        return 1 + zip(volumes, volumes.dropFirst()).prefix { newer, older in newer > older * minimumRise }.count
    }

    /// How many loaded lifts with enough recent sessions have stalled, out of
    /// how many had enough sessions to judge. `sessions` run oldest first.
    /// Sessions run under a deload or low-recovery adjustment are light on
    /// purpose, so they say nothing about a stall.
    static func stalledLifts(_ sessions: [WorkoutSession]) -> (stalled: Int, tracked: Int) {
        var topSets: [String: [SetEntry]] = [:]
        for session in sessions where session.adjustment == nil {
            for exerciseID in Set(session.exercises.map(\.exerciseID)) {
                let working = session.exercises
                    .filter { $0.exerciseID == exerciseID }
                    .flatMap(\.completedWorkingSets)
                if let top = topSet(working) { topSets[exerciseID, default: []].append(top) }
            }
        }
        let judged = topSets.values.filter { $0.count >= stallSessions }
        let stalled = judged.filter { tops in
            let recent = tops.suffix(stallSessions)
            return !zip(recent, recent.dropFirst()).contains { progressed(from: $0, to: $1) }
        }
        return (stalled.count, judged.count)
    }

    /// The heaviest loaded set, most reps breaking a tie.
    private static func topSet(_ sets: [SetEntry]) -> SetEntry? {
        sets.filter { $0.weightKg > 0 && $0.reps > 0 }
            .max { ($0.weightKg, $0.reps) < ($1.weightKg, $1.reps) }
    }

    /// More weight, or more reps at the same weight.
    private static func progressed(from old: SetEntry, to new: SetEntry) -> Bool {
        if new.weightKg > old.weightKg + 0.01 { return true }
        return abs(new.weightKg - old.weightKg) <= 0.01 && new.reps > old.reps
    }
}
