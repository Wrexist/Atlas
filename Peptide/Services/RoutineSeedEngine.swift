import Foundation

/// Turns a `Routine` — the plan — into the concrete exercise/set rows a
/// `WorkoutSession` starts life with, plus the two derived numbers the
/// routine list renders (set count, estimated duration).
///
/// Pure and synchronous so the seeding contract is testable without a
/// store: `WorkoutSessionService` owns persistence, this owns the shape.
enum RoutineSeedEngine {

    /// Upper bound on seeded sets per exercise. A routine slot is user
    /// input, and a mistyped `targetSets` shouldn't hand the active
    /// workout screen thousands of rows to lay out.
    static let maxSeededSets = 20

    /// Seconds a working set takes, excluding rest. Used only for the
    /// "~48 min" estimate on the routine card — deliberately coarse.
    static let secondsPerSet = 40

    /// Rest used for the duration estimate when neither the slot nor the
    /// routine specifies one and the caller has no user default to pass.
    /// Mirrors `TrainingPreferences.restTimerDefault`'s own default.
    static let fallbackRestSeconds = 90

    /// Builds the session's exercise entries from the routine's slots.
    ///
    /// `previousSet` supplies the user's last logged set for an exercise
    /// so the first row opens at the weight they actually lift instead of
    /// 0 kg. Reps still come from the routine — that target is the reason
    /// the user wrote the routine down.
    /// `isHold` names static exercises, so a slot with no seconds target
    /// still opens as a timed hold rather than reps.
    static func sessionExercises(
        for routine: Routine,
        isHold: (String) -> Bool = { _ in false },
        previousSet: (String) -> SetEntry? = { _ in nil }
    ) -> [WorkoutExerciseEntry] {
        let supersets = supersetMembers(in: routine)
        return routine.exercises
            .sorted { $0.index < $1.index }
            .enumerated()
            .map { position, slot in
                WorkoutExerciseEntry(
                    exerciseID: slot.exerciseID,
                    index: position,
                    sets: seededSets(for: slot, isHold: isHold(slot.exerciseID), previous: previousSet(slot.exerciseID)),
                    note: slot.note,
                    restSeconds: slot.restSeconds ?? routine.defaultRestSeconds,
                    supersetGroup: slot.supersetGroup.flatMap { supersets[$0] == nil ? nil : $0 }
                )
            }
    }

    /// Slots of each superset with at least two members, in routine order.
    /// A group left with one slot (its partner deleted in the builder) is
    /// no superset, so it's dropped here rather than seeded.
    static func supersetMembers(in routine: Routine) -> [UUID: [RoutineExercise]] {
        let grouped = routine.exercises
            .sorted { $0.index < $1.index }
            .compactMap { slot in slot.supersetGroup.map { (group: $0, slot: slot) } }
        return Dictionary(grouping: grouped, by: { $0.group })
            .mapValues { members in members.map { $0.slot } }
            .filter { $0.value.count > 1 }
    }

    private static func seededSets(
        for slot: RoutineExercise,
        isHold: Bool,
        previous: SetEntry?
    ) -> [SetEntry] {
        let count = clampedSets(slot)
        if let seconds = holdSeconds(for: slot, isHold: isHold, previous: previous) {
            return (1...count).map { SetEntry.hold(index: $0, seconds: seconds) }
        }
        let compatible = previous.flatMap { $0.supportsRepLogging ? $0 : nil }
        let weight = SetEntryLimits.clampWeightKg(compatible?.weightKg ?? 0)
        let reps = SetEntryLimits.clampReps(slot.targetReps)
        // The slot's target RPE stays a prescription on the routine: a set's
        // `rpe` is what the lifter reported, and recovery and progression
        // read it as such.
        return (1...count).map { index in
            SetEntry(index: index, weightKg: weight, reps: reps, measurement: compatible?.measurement)
        }
    }

    /// A slot with a seconds target seeds holds of that length. One without
    /// keeps a lift the user last logged as a hold timed, at what they held,
    /// so repeating a plank doesn't turn it into reps. A static exercise
    /// with neither opens at the default hold.
    private static func holdSeconds(for slot: RoutineExercise, isHold: Bool, previous: SetEntry?) -> Double? {
        if let target = slot.targetSeconds { return Double(SetEntryLimits.clampHoldSeconds(target)) }
        if let previous, previous.isTimed {
            return previous.heldSeconds > 0 ? Double(previous.heldSeconds) : SetEntry.defaultHoldSeconds
        }
        return isHold ? SetEntry.defaultHoldSeconds : nil
    }

    // MARK: - Derived figures

    /// Total target sets across the routine. The routine card's headline
    /// number, and what makes two routines comparable at a glance.
    static func totalSets(in routine: Routine) -> Int {
        routine.exercises.reduce(0) { $0 + clampedSets($1) }
    }

    /// Rough wall-clock minutes: work plus rest between sets. Rounded to
    /// the nearest 5 so the card reads as the estimate it is rather than
    /// promising "47 min".
    /// `defaultRestSeconds` is the user's rest-timer default, the rest the
    /// timer will actually run for a slot and routine that set none.
    static func estimatedMinutes(for routine: Routine, defaultRestSeconds: Int = fallbackRestSeconds) -> Int {
        guard !routine.exercises.isEmpty else { return 0 }
        let seconds = estimatedSeconds(for: routine, defaultRestSeconds: defaultRestSeconds)
        return max(5, Int((Double(seconds) / 60.0 / 5.0).rounded()) * 5)
    }

    /// Unrounded work plus rest. A superset rests once per round, after its
    /// last member, so pairing two exercises saves their in-between rests.
    static func estimatedSeconds(for routine: Routine, defaultRestSeconds: Int = fallbackRestSeconds) -> Int {
        let supersets = supersetMembers(in: routine)
        return routine.exercises.reduce(0) { total, slot in
            let sets = clampedSets(slot)
            let rest = slot.restSeconds ?? routine.defaultRestSeconds ?? defaultRestSeconds
            let work = sets * secondsPerSet
            guard let members = slot.supersetGroup.flatMap({ supersets[$0] }) else {
                // One fewer rest than sets — the last set of an exercise runs
                // into the next exercise's setup, not a logged rest.
                return total + work + max(0, sets - 1) * rest
            }
            guard members.last?.id == slot.id else { return total + work }
            let rounds = members.map(clampedSets).max() ?? sets
            return total + work + max(0, rounds - 1) * rest
        }
    }

    /// The working sets a slot seeds.
    static func clampedSets(_ slot: RoutineExercise) -> Int {
        min(max(1, slot.targetSets), maxSeededSets)
    }
}
