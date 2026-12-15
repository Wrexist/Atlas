import Foundation

/// Where the user stands on a calisthenics ladder, read from the sessions
/// that logged its exercises, and what the next session asks for. Pure:
/// the step is never stored, so history (already synced) is the truth and
/// an edited or deleted workout moves the step with it.
///
/// Rules (plan "Calisthenics i Atlas" v2):
/// - Up: every working set at the step's target, `sets` sets, two
///   sessions in a row. Straight-arm steps also need two weeks on the
///   step (tendons adapt slower than muscle; Magnusson & Kjaer 2019).
/// - A new step starts as cluster sets: short sets near the old volume
///   (6–8 × 3–5 s, or 5–8 × 3 reps), growing a rep or two seconds a
///   session until it reaches the target (Overcoming Gravity).
/// - Down: under 3 reps or seconds on every set, three sessions in a row.
///   Fewer would bounce a fresh lever step up and down.
/// - No history: the step the user picked, at its full target, so the
///   first session doubles as the test.
/// - Pain: a working set flagged "Hurt a joint" in the step's newest
///   session steps down one (the first step stays) and cuts the next
///   session's sets to 70 %, never under one. Pain beats an unlock: a
///   joint that hurt at the target isn't ready for the next step. Pain in
///   the ladder's two newest sessions pauses the skill, so the session
///   builder leaves it out for a week.
enum SkillLadderEngine {
    typealias Ladder = CalisthenicsLadder

    /// One logged exercise in one session.
    struct Log: Equatable, Sendable {
        let date: Date
        let exerciseID: String
        let sets: [SetEntry]
    }

    /// What one session asks for: `sets` sets of `perSet` reps or seconds.
    struct Prescription: Codable, Equatable, Sendable {
        let sets: Int
        let perSet: Int
        let metric: Ladder.Metric
    }

    enum Move: Equatable, Sendable {
        case hold
        /// Just unlocked this step: the reward moment.
        case advanced
        /// Stepped down quietly after three sessions under the floor.
        case regressed
    }

    struct Status: Equatable, Sendable {
        let ladder: Ladder.ID
        let stepIndex: Int
        let step: Ladder.Step
        let prescription: Prescription
        let move: Move
        /// Of the step's last two sessions, how many hit the target on
        /// every set; two unlocks the next step.
        let sessionsAtTarget: Int
        /// A joint hurt in the ladder's two newest sessions: skip the skill
        /// for a week rather than train through it.
        let paused: Bool
    }

    /// The smallest set worth prescribing, and the floor below which a
    /// step counts as out of reach.
    static let floor = 3
    static let maxClusterSets = 8
    static let sessionsToAdvance = 2
    static let sessionsToRegress = 3
    static let straightArmDaysPerStep = 14
    /// Share of the prescribed sets kept after a session that hurt.
    static let painSetsFactor = 0.7
    static let painSessionsToPause = 2
    /// A pause ends a week after the session that hurt, so a skill the
    /// builder left out comes back without new logs.
    static let painPauseDays = 7

    static func status(
        of ladder: Ladder,
        logs: [Log],
        startStep: Int? = nil,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> Status {
        // A finished workout can still list the exercise with nothing done:
        // a skipped exercise is no attempt, so it neither unlocks nor demotes.
        let placed = logs
            .filter(isAttempt)
            .compactMap { log in stepIndex(of: log, on: ladder).map { (step: $0, log: log) } }
            .sorted { $0.log.date > $1.log.date }
        guard let current = placed.first?.step else {
            let index = min(max(startStep ?? 0, 0), ladder.steps.count - 1)
            return status(ladder, index, logs: [], move: .hold)
        }
        let onStep = placed.filter { $0.step == current }.map(\.log)
        let step = ladder.steps[current]
        if let newest = onStep.first, hurt(newest) {
            let index = max(current - 1, 0)
            let paused = placed.count >= painSessionsToPause
                && placed.prefix(painSessionsToPause).allSatisfy { hurt($0.log) }
                && daysSince(newest.date, now: now, calendar: calendar) < painPauseDays
            let stepLogs = placed.filter { $0.step == index }.map(\.log)
            return status(ladder, index, logs: stepLogs, move: index < current ? .regressed : .hold,
                          hurt: true, paused: paused)
        }
        if canAdvance(ladder, from: current, logs: onStep, now: now, calendar: calendar) {
            let above = placed.filter { $0.step == current + 1 }.map(\.log)
            return status(ladder, current + 1, logs: above, move: .advanced)
        }
        if current > 0, onStep.count >= sessionsToRegress,
           onStep.prefix(sessionsToRegress).allSatisfy({ best(of: $0, step) < floor }) {
            let below = placed.filter { $0.step == current - 1 }.map(\.log)
            return status(ladder, current - 1, logs: below, move: .regressed)
        }
        return status(ladder, current, logs: onStep, move: .hold)
    }

    private static func status(
        _ ladder: Ladder, _ index: Int, logs: [Log], move: Move, hurt: Bool = false, paused: Bool = false
    ) -> Status {
        let step = ladder.steps[index]
        let atTarget = logs.prefix(sessionsToAdvance).filter { meetsTarget($0, step) }.count
        let planned = prescription(for: step, logs: logs, isFresh: move == .advanced)
        return Status(
            ladder: ladder.id,
            stepIndex: index,
            step: step,
            prescription: hurt ? eased(planned) : planned,
            move: move,
            sessionsAtTarget: atTarget,
            paused: paused
        )
    }

    /// The sets after a session that hurt: 70 %, rounded, at least one.
    static func eased(_ prescription: Prescription) -> Prescription {
        let sets = Int((Double(prescription.sets) * painSetsFactor).rounded())
        return Prescription(sets: max(1, sets), perSet: prescription.perSet, metric: prescription.metric)
    }

    private static func canAdvance(_ ladder: Ladder, from index: Int, logs: [Log], now: Date, calendar: Calendar) -> Bool {
        let step = ladder.steps[index]
        guard index < ladder.steps.count - 1, !step.addsLoad, logs.count >= sessionsToAdvance,
              logs.prefix(sessionsToAdvance).allSatisfy({ meetsTarget($0, step) })
        else { return false }
        guard ladder.straightArm, let first = logs.last?.date else { return true }
        return daysSince(first, now: now, calendar: calendar) >= straightArmDaysPerStep
    }

    private static func daysSince(_ date: Date, now: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    }

    /// The next session's sets. A loaded step keeps the step's sets and
    /// target and lets `ProgressionEngine` move the load.
    static func prescription(for step: Ladder.Step, logs: [Log], isFresh: Bool) -> Prescription {
        let full = Prescription(sets: step.sets, perSet: step.target, metric: step.metric)
        guard !step.addsLoad else { return full }
        guard let last = logs.first else {
            return isFresh ? cluster(step, perSet: min(floor, step.target)) : full
        }
        let values = workingValues(last, step)
        guard let lowest = values.min() else { return full }
        let increment = step.metric == .reps ? 1 : 2
        return cluster(step, perSet: min(step.target, max(floor, lowest + increment)))
    }

    /// About the step's full volume (`sets × target`) in shorter sets, so a
    /// fresh step trains as much as the old one: 3 s holds against a
    /// 3 × 15 s target make 8 sets, 10 s make 5.
    private static func cluster(_ step: Ladder.Step, perSet: Int) -> Prescription {
        let volume = Double(step.sets * step.target)
        let sets = Int((volume / Double(max(perSet, 1))).rounded())
        return Prescription(sets: min(max(sets, step.sets), maxClusterSets), perSet: perSet, metric: step.metric)
    }

    /// One session on a ladder's curve: the best working set, on the step
    /// it was trained at.
    struct Point: Equatable, Sendable {
        let date: Date
        let stepIndex: Int
        let best: Int
    }

    /// The ladder's sessions from `since` on, oldest first, as the best
    /// working set of each: reps on a rep step, seconds on a hold.
    static func history(of ladder: Ladder, logs: [Log], since: Date) -> [Point] {
        logs
            .filter { $0.date >= since && isAttempt($0) }
            .compactMap { log in
                stepIndex(of: log, on: ladder).map {
                    Point(date: log.date, stepIndex: $0, best: best(of: log, ladder.steps[$0]))
                }
            }
            .sorted { $0.date < $1.date }
    }

    // MARK: - Reading a log

    static func stepIndex(of log: Log, on ladder: Ladder) -> Int? {
        let loaded = workingSets(log).contains { $0.weightKg > 0 }
        return ladder.stepIndex(of: log.exerciseID, loaded: loaded)
    }

    static func meetsTarget(_ log: Log, _ step: Ladder.Step) -> Bool {
        workingValues(log, step).filter { $0 >= step.target }.count >= step.sets
    }

    /// The session did at least one working set of the exercise.
    static func isAttempt(_ log: Log) -> Bool {
        !workingSets(log).isEmpty
    }

    /// A working set in the session was flagged "Hurt a joint".
    static func hurt(_ log: Log) -> Bool {
        workingSets(log).contains { $0.pain == true }
    }

    static func best(of log: Log, _ step: Ladder.Step) -> Int {
        workingValues(log, step).max() ?? 0
    }

    /// Reps, or whole seconds held, of each working set.
    static func workingValues(_ log: Log, _ step: Ladder.Step) -> [Int] {
        workingSets(log).map { step.metric == .reps ? $0.reps : Int($0.measurement?.seconds ?? 0) }
    }

    private static func workingSets(_ log: Log) -> [SetEntry] {
        log.sets.filter { $0.completed && !$0.isWarmup }
    }
}
