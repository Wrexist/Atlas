import Foundation

/// Supersets: adjacent exercises worked in rounds, one set of each, with
/// rest only after the round. Membership is the shared `supersetGroup`.
extension WorkoutSession {

    /// The other members of `entryID`'s superset, in workout order.
    func supersetPartners(of entryID: UUID) -> [WorkoutExerciseEntry] {
        guard let group = exercises.first(where: { $0.id == entryID })?.supersetGroup else { return [] }
        return exercises
            .filter { $0.supersetGroup == group && $0.id != entryID }
            .sorted { $0.index < $1.index }
    }

    /// "A", "B"… lettered in the order supersets first appear.
    func supersetLetter(for entryID: UUID) -> String? {
        guard let group = exercises.first(where: { $0.id == entryID })?.supersetGroup else { return nil }
        var seen: [UUID] = []
        for entry in exercises.sorted(by: { $0.index < $1.index }) {
            if let other = entry.supersetGroup, !seen.contains(other) { seen.append(other) }
        }
        guard let position = seen.firstIndex(of: group) else { return nil }
        return String(Character(UnicodeScalar(UInt8(65 + position % 26))))
    }

    /// True while a round is still going: the target is another member
    /// that hasn't matched the source's set count yet, so the rest timer
    /// waits. Counting sets rather than comparing positions keeps a round
    /// started on a later member (B, then A) rest-free too.
    func continuesSuperset(from entryID: UUID, to targetID: UUID) -> Bool {
        guard let source = exercises.first(where: { $0.id == entryID }),
              let target = exercises.first(where: { $0.id == targetID })
        else { return false }
        return SupersetOrder.continuesRound(
            sourceID: source.id, sourceGroup: source.supersetGroup, sourceCompleted: roundProgress(of: source),
            targetID: target.id, targetGroup: target.supersetGroup, targetCompleted: roundProgress(of: target)
        )
    }

    /// Working sets `entry` has done in its superset's rounds. A lift
    /// swapped in mid-exercise carries on the rounds of the entry it split
    /// from, so that entry's logged sets count too.
    private func roundProgress(of entry: WorkoutExerciseEntry, depth: Int = 0) -> Int {
        let own = entry.completedWorkingSets.count
        guard depth < exercises.count,
              let sourceID = entry.swappedFromEntryID,
              let source = exercises.first(where: { $0.id == sourceID && $0.supersetGroup == entry.supersetGroup })
        else { return own }
        return own + roundProgress(of: source, depth: depth + 1)
    }

    /// The exercise below `entryID` in the workout, if any.
    func entryBelow(_ entryID: UUID) -> WorkoutExerciseEntry? {
        let ordered = exercises.sorted { $0.index < $1.index }
        guard let position = ordered.firstIndex(where: { $0.id == entryID }),
              ordered.indices.contains(position + 1)
        else { return nil }
        return ordered[position + 1]
    }

    /// Joins `entryID` and the exercise below it into one superset. Either
    /// side's existing superset is absorbed, so chaining builds a giant set.
    mutating func linkSupersetWithNext(_ entryID: UUID) {
        guard let source = exercises.first(where: { $0.id == entryID }),
              let below = entryBelow(entryID)
        else { return }
        let group = source.supersetGroup ?? below.supersetGroup ?? UUID()
        let absorbed: Set<UUID?> = [source.supersetGroup, below.supersetGroup]
        for i in exercises.indices
        where exercises[i].id == source.id || exercises[i].id == below.id
            || (exercises[i].supersetGroup != nil && absorbed.contains(exercises[i].supersetGroup)) {
            exercises[i].supersetGroup = group
        }
    }

    /// Takes `entryID` out of its superset. Supersets are contiguous, so
    /// taking out a middle member splits the rest into the run above and
    /// the run below; a superset left with one member is no superset, so
    /// that member is released too.
    mutating func unlinkSuperset(_ entryID: UUID) {
        guard let i = exercises.firstIndex(where: { $0.id == entryID }) else { return }
        if let group = exercises[i].supersetGroup {
            let position = exercises[i].index
            let members = exercises.indices.filter { exercises[$0].supersetGroup == group && $0 != i }
            let above = members.filter { exercises[$0].index < position }
            if !above.isEmpty, above.count < members.count {
                let split = UUID()
                for member in above { exercises[member].supersetGroup = split }
            }
        }
        exercises[i].supersetGroup = nil
        dissolveLoneSupersets()
    }

    mutating func dissolveLoneSupersets() {
        let counts = Dictionary(grouping: exercises.compactMap(\.supersetGroup), by: { $0 }).mapValues(\.count)
        for i in exercises.indices where exercises[i].supersetGroup.map({ counts[$0] == 1 }) == true {
            exercises[i].supersetGroup = nil
        }
    }
}
