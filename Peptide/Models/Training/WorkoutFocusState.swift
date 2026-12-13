import Foundation

/// Optional on older sessions. Stored separately from the exercise payload so
/// adding the focus experience never changes existing set IDs or history.
struct WorkoutFocusState: Codable, Hashable, Sendable {
    enum Timing: String, Codable, Sendable { case tracked, notTracked, unavailable }
    var timing: Timing?
    var selectedEntryID: UUID?
    var pausedAt: Date?
    var pausedSeconds: TimeInterval = 0
    var rest: WorkoutRestContext?
    /// What the workout's suggestions were lowered for, as last chosen.
    /// Kept here, in the session's JSON state, so history can tell a
    /// deliberately light session from a stall without a new stored column.
    var adjustment: ProgressionEngine.Adjustment?
    /// Each pause, recorded on resume so Apple Health can leave it out of
    /// the workout's duration. Kept in the same JSON state as `pausedAt`;
    /// nil on sessions from before it was recorded.
    var pauses: [DateInterval]?

    mutating func pause(at now: Date) {
        guard pausedAt == nil else { return }
        pausedAt = now
        if var rest {
            rest.frozenSeconds = rest.remaining(at: now)
            rest.endsAt = nil
            self.rest = rest.frozenSeconds == 0 ? nil : rest
        }
    }

    mutating func resume(at now: Date) {
        guard let pausedAt else { return }
        pausedSeconds += max(0, now.timeIntervalSince(pausedAt))
        if now > pausedAt {
            pauses = (pauses ?? []) + [DateInterval(start: pausedAt, end: now)]
        }
        self.pausedAt = nil
        if var rest, let remaining = rest.frozenSeconds {
            rest.endsAt = now.addingTimeInterval(remaining)
            rest.frozenSeconds = nil
            self.rest = rest
        }
    }
}

struct WorkoutRestContext: Codable, Hashable, Sendable {
    var sourceEntryID: UUID
    var sourceSetID: UUID
    var targetEntryID: UUID
    var targetSetID: UUID
    var endsAt: Date?
    var totalSeconds: TimeInterval
    var frozenSeconds: TimeInterval?

    func remaining(at now: Date) -> TimeInterval {
        max(0, frozenSeconds ?? endsAt?.timeIntervalSince(now) ?? 0)
    }

    func remainingFraction(at now: Date) -> Double {
        guard totalSeconds > 0 else { return 0 }
        return min(1, remaining(at: now) / totalSeconds)
    }
}

extension WorkoutSession {
    /// True when the current rest had started and not yet run out at
    /// `date` — so a queued watch tap from then was aimed at this rest,
    /// not at one a later set started. The start check allows a couple of
    /// seconds because a set ticked on the phone is stamped by the phone's
    /// clock, which the watch's may trail.
    func restWasRunning(at date: Date) -> Bool {
        guard let rest = focus?.rest, rest.remaining(at: date) > 0 else { return false }
        let startedAt = exercises.first { $0.id == rest.sourceEntryID }?
            .sets.first { $0.id == rest.sourceSetID }?.completedAt
        return (startedAt ?? .distantPast).addingTimeInterval(-2) <= date
    }

    var isPaused: Bool { focus?.pausedAt != nil }

    /// The stretches Apple Health should count as paused, inside
    /// `startedAt...end`, so its duration matches the active time Atlas
    /// shows. Paused time with no recorded stretch — a session from an
    /// older build, or one the Watch ran offline, which sends only the
    /// total — is placed at the end, where it still shortens the duration.
    func healthPauseIntervals(end: Date) -> [DateInterval] {
        guard let focus, end > startedAt else { return [] }
        var intervals: [DateInterval] = []
        for pause in (focus.pauses ?? []).sorted(by: { $0.start < $1.start }) {
            let start = max(pause.start, intervals.last?.end ?? startedAt)
            let stop = min(pause.end, end)
            if stop > start { intervals.append(DateInterval(start: start, end: stop)) }
        }
        let recorded = intervals.reduce(0) { $0 + $1.duration }
        let unplaced = focus.pausedSeconds - recorded
        let tailStart = max(end.addingTimeInterval(-unplaced), intervals.last?.end ?? startedAt)
        if unplaced >= 1, end > tailStart {
            intervals.append(DateInterval(start: tailStart, end: end))
        }
        return intervals
    }

    /// The adjustment this workout's suggestions ran under: nil for a
    /// normal session, `.deload` or `.lowRecovery` for a deliberately
    /// lighter one.
    var adjustment: ProgressionEngine.Adjustment? {
        get { focus?.adjustment }
        set {
            guard newValue != nil || focus != nil else { return }
            if focus == nil { focus = WorkoutFocusState() }
            focus?.adjustment = newValue
        }
    }

    var selectedExercise: WorkoutExerciseEntry? {
        exercises.first { $0.id == focus?.selectedEntryID }
            ?? exercises.first { $0.sets.contains { !$0.completed } }
            ?? exercises.first
    }

    /// Continue the selected exercise before moving through the rest of the
    /// workout. Stable entry IDs allow the same catalog exercise twice.
    /// Inside a superset the round comes first, so sets alternate A, B, A, B.
    func nextPendingSet(after entryID: UUID) -> (entry: UUID, set: UUID)? {
        let ordered = exercises.sorted { $0.index < $1.index }
        let preferred = SupersetOrder.searchOrder(after: entryID, in: ordered, id: \.id, group: \.supersetGroup)
        for entry in preferred {
            if let set = entry.sets.first(where: { !$0.completed && !$0.isWarmup }) {
                return (entry.id, set.id)
            }
        }
        return nil
    }

    mutating func repairFocus() {
        guard var focus else { return }
        if !exercises.contains(where: { $0.id == focus.selectedEntryID }) {
            focus.selectedEntryID = selectedExercise?.id
        }
        if var rest = focus.rest {
            let sourceValid = exercises.contains { entry in
                entry.id == rest.sourceEntryID && entry.sets.contains { $0.id == rest.sourceSetID && $0.completed }
            }
            let targetValid = exercises.contains { entry in
                entry.id == rest.targetEntryID && entry.sets.contains { $0.id == rest.targetSetID && !$0.completed }
            }
            let targetDeleted = !exercises.contains { entry in entry.sets.contains { $0.id == rest.targetSetID } }
            // A deleted target still leaves the rest to take before whatever
            // comes next, so the countdown carries on toward that.
            if sourceValid, !targetValid, targetDeleted, let next = nextPendingSet(after: rest.sourceEntryID) {
                rest.targetEntryID = next.entry
                rest.targetSetID = next.set
                focus.rest = rest
            } else if !sourceValid || !targetValid {
                focus.rest = nil
            }
        }
        self.focus = focus
    }
}
