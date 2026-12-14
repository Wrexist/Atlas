import Foundation

/// Builds today's calisthenics session from the skill ladders: skills
/// first while fresh, then push/pull strength pairs as supersets, legs,
/// and core last (r/bodyweightfitness Recommended Routine; plan
/// "Calisthenics i Atlas" v2). Each slot carries its ladder's
/// prescription. Pure: the Train tab hands in history and today's state.
enum CalisthenicsSessionEngine {
    typealias Status = SkillLadderEngine.Status

    /// Every finished workout's exercises as ladder logs, one per exercise
    /// per workout: an exercise in two slots is one attempt, so a single
    /// workout can't count as the two sessions an unlock needs. The ladder
    /// engine ignores exercises that aren't on a ladder.
    static func logs(from sessions: [WorkoutSession]) -> [SkillLadderEngine.Log] {
        sessions
            .filter { $0.finishedAt != nil }
            .flatMap { session in
                var order: [String] = []
                var sets: [String: [SetEntry]] = [:]
                for entry in session.exercises.sorted(by: { $0.index < $1.index }) {
                    if sets[entry.exerciseID] == nil { order.append(entry.exerciseID) }
                    sets[entry.exerciseID, default: []] += entry.sets
                }
                return order.map { SkillLadderEngine.Log(date: session.startedAt, exerciseID: $0, sets: sets[$0] ?? []) }
            }
    }

    /// Where the user stands on each ladder the setup trains, in session order.
    static func statuses(
        _ preferences: CalisthenicsPreferences,
        logs: [SkillLadderEngine.Log],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [Status] {
        preferences.ladders.map { id in
            SkillLadderEngine.status(
                of: .ladder(id), logs: logs, startStep: preferences.startStep(id), now: now, calendar: calendar
            )
        }
    }

    /// The ladder the Train card leads with: the first goal, else pull-ups.
    static func headline(_ statuses: [Status], preferences: CalisthenicsPreferences) -> Status? {
        let lead = preferences.goals.first ?? .pull
        return statuses.first { $0.ladder == lead } ?? statuses.first
    }

    /// The ladders a workout moved up: unlocked after it, on a step higher
    /// than before it and than any step trained before. A step regained
    /// after a pain or floor step-down was already celebrated once.
    static func unlocks(before: [Status], after: [Status], earlierLogs: [SkillLadderEngine.Log]) -> [Status] {
        after.filter { status in
            guard status.move == .advanced else { return false }
            if let earlier = before.first(where: { $0.ladder == status.ladder }),
               status.stepIndex <= earlier.stepIndex { return false }
            return status.stepIndex > highestTrainedStep(on: .ladder(status.ladder), logs: earlierLogs)
        }
    }

    private static func highestTrainedStep(on ladder: SkillLadderEngine.Ladder, logs: [SkillLadderEngine.Log]) -> Int {
        logs.filter(SkillLadderEngine.isAttempt)
            .compactMap { SkillLadderEngine.stepIndex(of: $0, on: ladder) }
            .max() ?? -1
    }

    // MARK: - Session

    /// Straight-arm holds per session, in seconds: two sessions a week
    /// stay inside the plan's first-month budget of about 120 s a week,
    /// as tendons adapt slower than the muscles holding the lever.
    static let straightArmSecondsPerSession = 60
    /// A deload week keeps every step and about two thirds of the sets.
    static let deloadSetsFactor = 2.0 / 3.0
    static let skillRestSeconds = 150
    static let holdRestSeconds = 90
    static let pairRestSeconds = 120
    static let coreRestSeconds = 75

    /// `lighterDay` (short sleep, low recovery, a late shift, illness
    /// signals) drops the straight-arm skill: strength work stays, the
    /// joints under the most strain get the day off. A ladder paused for
    /// pain is left out; a straight-arm skill trained yesterday or today
    /// waits a day.
    static func routine(
        statuses: [Status],
        logs: [SkillLadderEngine.Log],
        lighterDay: Bool,
        deload: Bool,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> Routine {
        let byLadder = Dictionary(statuses.map { ($0.ladder, $0) }, uniquingKeysWith: { first, _ in first })
        var slots: [RoutineExercise] = []

        func add(_ id: CalisthenicsLadder.ID, rest: Int, group: UUID? = nil, note: String? = nil) {
            guard let status = byLadder[id], !status.paused else { return }
            let ladder = CalisthenicsLadder.ladder(id)
            if ladder.straightArm, lighterDay || trainedRecently(ladder, logs: logs, now: now, calendar: calendar) { return }
            slots.append(slot(status, ladder: ladder, index: slots.count, rest: rest, group: group, note: note, deload: deload))
        }

        add(.handstand, rest: holdRestSeconds, note: String(localized: "Warm up your wrists for three minutes first."))
        add(.frontLever, rest: skillRestSeconds)
        add(.lSit, rest: holdRestSeconds)
        pair(.pull, .dip, add: add)
        pair(.row, .push, add: add)
        pair(.pistol, .nordic, add: add)
        add(.hollow, rest: coreRestSeconds)

        return Routine(
            name: String(localized: "Calisthenics"),
            exercises: dropLonelySupersets(slots),
            defaultRestSeconds: pairRestSeconds,
            calisthenics: true
        )
    }

    private static func pair(
        _ first: CalisthenicsLadder.ID,
        _ second: CalisthenicsLadder.ID,
        add: (CalisthenicsLadder.ID, Int, UUID?, String?) -> Void
    ) {
        let group = UUID()
        add(first, pairRestSeconds, group, nil)
        add(second, pairRestSeconds, group, nil)
    }

    /// A pair whose partner was left out trains as a plain exercise.
    private static func dropLonelySupersets(_ slots: [RoutineExercise]) -> [RoutineExercise] {
        let counts = Dictionary(grouping: slots.compactMap(\.supersetGroup), by: { $0 }).mapValues(\.count)
        return slots.map { slot in
            guard let group = slot.supersetGroup, counts[group, default: 0] < 2 else { return slot }
            var single = slot
            single.supersetGroup = nil
            return single
        }
    }

    private static func slot(
        _ status: Status,
        ladder: CalisthenicsLadder,
        index: Int,
        rest: Int,
        group: UUID?,
        note: String?,
        deload: Bool
    ) -> RoutineExercise {
        let prescription = status.prescription
        var sets = prescription.sets
        if ladder.straightArm, prescription.metric == .seconds {
            sets = min(sets, max(2, straightArmSecondsPerSession / max(prescription.perSet, 1)))
        }
        if deload { sets = max(1, Int((Double(sets) * deloadSetsFactor).rounded())) }
        let timed = prescription.metric == .seconds
        return RoutineExercise(
            exerciseID: status.step.exerciseID,
            index: index,
            targetSets: sets,
            targetReps: timed ? 1 : prescription.perSet,
            targetSeconds: timed ? prescription.perSet : nil,
            restSeconds: rest,
            note: note,
            supersetGroup: group
        )
    }

    /// The ladder's exercises were logged today or yesterday.
    static func trainedRecently(
        _ ladder: CalisthenicsLadder,
        logs: [SkillLadderEngine.Log],
        now: Date,
        calendar: Calendar
    ) -> Bool {
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return false }
        return logs.contains { log in
            log.date >= yesterday && log.date < now.addingTimeInterval(1)
                && ladder.stepIndex(of: log.exerciseID) != nil
                && log.sets.contains { $0.completed && !$0.isWarmup }
        }
    }
}
