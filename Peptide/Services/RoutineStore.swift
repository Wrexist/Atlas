import Foundation
import OSLog

/// The user's routine library, held in memory so the list, the builder,
/// and the Train overview all read the same array and re-render together.
/// Every mutation runs a `RoutineEditEngine` transform, writes through to
/// `SwiftDataRepository`, and leaves `routines` in the order the list
/// should draw.
@MainActor @Observable
final class RoutineStore {
    static let shared = RoutineStore()

    private(set) var routines: [Routine] = []
    /// False until the first `load()`, so an empty `routines` can be told
    /// from an empty library.
    private(set) var hasLoaded = false

    /// Blank routines this device opened from "New routine". Only these may
    /// be discarded as abandoned: an empty "New routine" synced from
    /// another device may still be open in that device's builder. Kept in
    /// this device's defaults, not CloudKit, so a draft whose builder was
    /// open when the app was killed is still discarded after relaunch.
    private var untitledDrafts: Set<UUID> {
        get {
            Set((UserDefaults.standard.stringArray(forKey: Self.untitledDraftsKey) ?? []).compactMap(UUID.init(uuidString:)))
        }
        set {
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: Self.untitledDraftsKey) }
            else { UserDefaults.standard.set(newValue.map(\.uuidString), forKey: Self.untitledDraftsKey) }
        }
    }
    static let untitledDraftsKey = "routineStore.untitledDraftIDs"

    private var repository: SwiftDataRepository { .shared }

    private init() {}

    /// Pulls the library out of SwiftData. Cheap enough to call from
    /// `.task` on every routine surface — the rows are small and the
    /// exercise list is a single JSON blob per routine.
    func load() {
        routines = repository.loadRoutines()
        let firstLoad = !hasLoaded
        hasLoaded = true
        // No builder is open yet this launch, so a draft still listed was
        // left behind by one the app was killed in.
        if firstLoad, !untitledDrafts.isEmpty { discardAbandonedDrafts() }
        #if DEBUG
        // In memory only, so a screenshot run never writes demo routines
        // to the store (or iCloud).
        if routines.isEmpty, RoutinesFixture.isRequested {
            routines = RoutinesFixture.routines()
        }
        #endif
        DataStore.current?.pushTrainingCatalogToWatch()
    }

    // MARK: - Library

    @discardableResult
    func create(name: String, exercises: [RoutineExercise] = []) -> Routine {
        let routine = RoutineEditEngine.normalized(
            Routine(
                name: RoutineEditEngine.sanitizedName(name) ?? Self.untitledName,
                exercises: exercises,
                sortIndex: nextSortIndex
            )
        )
        repository.upsertRoutine(routine)
        load()
        return routine
    }

    /// A blank routine for the builder, discarded by
    /// `discardAbandonedDrafts()` if the user leaves it untouched.
    func createDraft() -> Routine {
        let routine = create(name: Self.untitledName)
        untitledDrafts.insert(routine.id)
        return routine
    }

    /// Deletes drafts still blank and unnamed once the builder is left.
    func discardAbandonedDrafts() {
        for routine in routines
        where untitledDrafts.contains(routine.id) && routine.exercises.isEmpty && routine.name == Self.untitledName {
            delete(id: routine.id)
        }
        untitledDrafts.removeAll()
    }

    /// Appends already-built routines — a generated program's days — below
    /// the existing library, in the order given, each under a name no
    /// other routine has.
    func add(_ newRoutines: [Routine]) {
        var sortIndex = nextSortIndex
        var taken = Set(routines.map(\.name))
        for routine in newRoutines {
            var stored = RoutineEditEngine.normalized(routine)
            stored.name = RoutineEditEngine.uniqueName(stored.name, avoiding: taken)
            taken.insert(stored.name)
            stored.sortIndex = sortIndex
            stored.updatedAt = Date()
            repository.upsertRoutine(stored)
            sortIndex += 1
        }
        load()
    }

    /// Persists an edited routine and re-sorts the library around it.
    /// The builder's own edits come through here on every keystroke-free
    /// commit (add exercise, change targets, reorder slots), several at
    /// once from a multi-pick, so the edit is adopted in memory rather
    /// than re-read, and the Watch catalog goes out once they settle.
    func save(_ routine: Routine) {
        var updated = routine
        updated.updatedAt = Date()
        if updated.sortIndex == nil { updated.sortIndex = nextSortIndex }
        repository.upsertRoutine(updated)
        var library = routines.filter { $0.id != updated.id }
        library.append(updated)
        // The store's own order: sortIndex, then most recently edited.
        routines = library.sorted { ($0.sortIndex ?? 0, $1.updatedAt) < ($1.sortIndex ?? 0, $0.updatedAt) }
        scheduleCatalogPush()
    }

    func rename(id: UUID, to name: String) {
        guard var routine = routines.first(where: { $0.id == id }),
              let sanitized = RoutineEditEngine.sanitizedName(name)
        else { return }
        routine.name = sanitized
        save(routine)
    }

    @discardableResult
    func duplicate(id: UUID) -> Routine? {
        guard let original = routines.first(where: { $0.id == id }) else { return nil }
        let copy = RoutineEditEngine.duplicate(original, existingNames: routines.map(\.name))
        // Land the copy directly under its original rather than at the
        // bottom — the user duplicated it to edit it, and a library of
        // twelve routines would otherwise scroll away from the source.
        var reordered = routines
        let position = reordered.firstIndex { $0.id == id }.map { $0 + 1 } ?? reordered.count
        reordered.insert(copy, at: position)
        let ordered = RoutineEditEngine.reindexed(reordered)
        if let indexedCopy = ordered.first(where: { $0.id == copy.id }) {
            repository.upsertRoutine(indexedCopy)
        }
        persist(ordered)
        return copy
    }

    func delete(id: UUID) {
        repository.deleteRoutine(id: id)
        persist(RoutineEditEngine.reindexed(routines.filter { $0.id != id }))
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        persist(RoutineEditEngine.moved(routines, fromOffsets: source, toOffset: destination))
    }

    // MARK: - Starting a workout

    /// The payoff: one tap from the routine card to a session seeded with
    /// the routine's exercises, target sets and the user's last weights.
    @discardableResult
    func startWorkout(from routine: Routine) -> WorkoutSession {
        AppLog.training.info("Starting workout from routine (id: \(routine.id, privacy: .public))")
        return WorkoutSessionService.shared.startWorkout(routine: routine)
    }

    // MARK: - Internals

    static let untitledName = String(localized: "New routine")

    private var nextSortIndex: Int {
        (routines.compactMap(\.sortIndex).max() ?? routines.count - 1) + 1
    }

    @ObservationIgnored private var catalogPush: Task<Void, Never>?

    /// Builds and sends the Watch's routine catalog once a burst of saves
    /// has settled, rather than once per save.
    private func scheduleCatalogPush() {
        catalogPush?.cancel()
        catalogPush = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            DataStore.current?.pushTrainingCatalogToWatch()
        }
    }

    /// Writes an already-ordered list's order back and adopts it as the
    /// in-memory order, rather than re-reading — a fetch would re-sort by
    /// the values we just wrote and cost a round-trip to show the same array.
    private func persist(_ ordered: [Routine]) {
        repository.updateRoutineOrder(ordered)
        routines = ordered
        DataStore.current?.pushTrainingCatalogToWatch()
    }
}
