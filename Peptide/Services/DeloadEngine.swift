import Foundation

/// Decides when a block of training has earned a lighter week: the
/// training period's planned deload weeks (6 and 12), volume that has
/// climbed week after week, or lifts that stopped moving. Reads only
/// weeks that have ended, so the verdict holds for the whole current week
/// and a deload week's own lighter sessions don't cancel it midway.
enum DeloadEngine {

    enum Reason: Equatable, Sendable {
        /// Week `week` of the training period, planned from its start.
        case planned(week: Int)
        case risingVolume
        case stalledLifts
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
    static func programWeek(_ plan: ProgramPlan, on date: Date, calendar: Calendar) -> Int? {
        guard let days = calendar.dateComponents([.day], from: plan.start(in: calendar), to: calendar.startOfDay(for: date)).day,
              (0..<plan.lengthDays).contains(days)
        else { return nil }
        return days / 7 + 1
    }

    /// Whether week `week` of `plan` is a planned deload: weeks 6 and 12
    /// of 12, but not a short last week that holds only a few days.
    static func isPlannedDeload(week: Int, in plan: ProgramPlan) -> Bool {
        week % plannedEvery == 0 && week * 7 <= plan.lengthDays
    }

    /// The planned deload week starting within the next seven days, for the
    /// heads-up the week before. Nil while one is already on, and when a
    /// recent deload will hold it off (see `reason`).
    static func plannedDeloadAhead(_ plan: ProgramPlan, history: [WorkoutSession], on date: Date, calendar: Calendar) -> Int? {
        guard let week = programWeek(plan, on: date, calendar: calendar),
              !isPlannedDeload(week: week, in: plan),
              isPlannedDeload(week: week + 1, in: plan),
              let lookbackStart = calendar.date(byAdding: .weekOfYear, value: -(stallLookbackWeeks - 1), to: date),
              !history.contains(where: { $0.adjustment == .deload && $0.finishedAt != nil && $0.dayAnchor >= lookbackStart })
        else { return nil }
        return week + 1
    }

    /// `date`'s week of `plan` when it is a planned deload week.
    private static func plannedWeek(_ plan: ProgramPlan?, on date: Date, calendar: Calendar) -> Int? {
        guard let plan, let week = programWeek(plan, on: date, calendar: calendar),
              isPlannedDeload(week: week, in: plan)
        else { return nil }
        return week
    }

    /// This week's deload, planned or earned. A planned week comes first,
    /// but a deload taken in the last few weeks still holds it off: two
    /// light weeks so close together cost more than they give.
    static func reason(history: [WorkoutSession], now: Date, calendar: Calendar, plan: ProgramPlan? = nil) -> Reason? {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now) else { return nil }
        let finished = history
            .filter { $0.finishedAt != nil && $0.dayAnchor < thisWeek.start }
            .sorted { $0.dayAnchor < $1.dayAnchor }
        guard let lookbackStart = calendar.date(byAdding: .weekOfYear, value: -stallLookbackWeeks, to: thisWeek.start)
        else { return nil }
        let recent = finished.filter { $0.dayAnchor >= lookbackStart }
        let planned = plannedWeek(plan, on: now, calendar: calendar)
        // A deload just taken needs time to pay off before another is due.
        // A planned week that straddles two calendar weeks is one deload,
        // so its own first days don't cancel the rest of it.
        let earlierDeload = recent.contains { session in
            session.adjustment == .deload
                && (planned == nil || plannedWeek(plan, on: session.dayAnchor, calendar: calendar) != planned)
        }
        guard !earlierDeload else { return nil }
        if let planned { return .planned(week: planned) }
        if risingVolumeWeeks(finished, before: thisWeek.start, calendar: calendar) >= risingWeeks {
            return .risingVolume
        }
        let (stalled, tracked) = stalledLifts(recent)
        guard stalled >= stalledLiftCount, Double(stalled) >= Double(tracked) * stalledShare else { return nil }
        return .stalledLifts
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
