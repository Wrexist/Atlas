import XCTest
@testable import Peptide

@MainActor
final class WorkoutSessionServiceTests: XCTestCase {

    private var service: WorkoutSessionService!
    private var repo: SwiftDataRepository!

    override func setUp() {
        super.setUp()
        repo = SwiftDataRepository.shared
        repo.configureForTesting()
        service = WorkoutSessionService.shared
        // Wipe any singleton state from a previous test.
        service.discardWorkout()
        UserDefaults.standard.removeObject(forKey: WorkoutSessionService.deloadDeclineKey)
    }

    override func tearDown() {
        service.discardWorkout()
        repo.deleteAll()
        super.tearDown()
    }

    // MARK: - Lifecycle

    func test_startWorkout_setsActiveSession_andPersists() {
        let started = service.startWorkout()
        XCTAssertNotNil(service.activeSession)
        XCTAssertEqual(service.activeSession?.id, started.id)
        XCTAssertTrue(service.activeSession?.isActive ?? false)
        XCTAssertEqual(repo.loadWorkoutSessions().count, 1)
    }

    /// Two starts back-to-back are one workout, not two.
    ///
    /// This is the behaviour the service documents and the case that actually
    /// happens — a deep link plus a tab tap, two taps on the CTA. It was
    /// untested, and the test below it asserted the opposite because it
    /// predates the collapse window.
    func test_startWorkout_rapidSecondCall_collapsesIntoExisting() {
        let start = Date()
        let first = service.startWorkout(now: start)
        let second = service.startWorkout(now: start.addingTimeInterval(0.5))
        XCTAssertEqual(first.id, second.id,
                       "A re-start inside the duplicate window is the same workout")
        XCTAssertEqual(repo.loadWorkoutSessions().count, 1)
    }

    /// Past the window it is a genuine fresh start, and the stale session —
    /// typically one restored from a previous launch — is discarded.
    ///
    /// The gap is derived from the production constant rather than a literal,
    /// so moving the window moves the test with it. Both starts pass an
    /// explicit instant, so the test never waits on the wall clock.
    func test_startWorkout_afterDuplicateWindow_discardsPriorActive() {
        let start = Date()
        let first = service.startWorkout(now: start)
        let second = service.startWorkout(
            now: start.addingTimeInterval(WorkoutSessionService.duplicateStartWindow + 0.2)
        )
        XCTAssertNotEqual(first.id, second.id)
        let stored = repo.loadWorkoutSessions()
        XCTAssertEqual(stored.count, 1, "Prior active session should be discarded on a fresh start")
        XCTAssertEqual(stored.first?.id, second.id)
    }

    func test_startWorkout_fromRoutine_seedsExerciseSlots() {
        let routine = Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: "Barbell_Bench_Press_-_Medium_Grip", index: 0,
                            targetSets: 5, targetReps: 5),
            RoutineExercise(exerciseID: "Standing_Military_Press", index: 1,
                            targetSets: 3, targetReps: 8),
        ])
        let session = service.startWorkout(routine: routine)
        XCTAssertEqual(session.name, "Push")
        XCTAssertEqual(session.routineID, routine.id)
        XCTAssertEqual(session.exercises.count, 2)
        XCTAssertEqual(session.exercises.first?.sets.count, 5)
        XCTAssertEqual(session.exercises.first?.sets.first?.reps, 5)
    }

    func test_startWorkout_unlinkedTemplate_leavesRoutineIDNil() {
        let template = Routine(name: "Repeat", exercises: [
            RoutineExercise(exerciseID: "Standing_Military_Press", index: 0,
                            targetSets: 3, targetReps: 8),
        ])
        let session = service.startWorkout(routine: template, linksRoutine: false)
        XCTAssertNil(session.routineID)
        XCTAssertEqual(session.exercises.count, 1)
    }

    /// Starting a routine should open at the weights the user actually
    /// lifts, not at 0 kg — otherwise every set on a saved routine costs a
    /// keyboard trip before the first rep.
    func test_startWorkout_fromRoutine_seedsWeightFromLastLoggedSet() {
        _ = service.startWorkout()
        service.addExercise(benchPress)
        let entryID = service.activeSession!.exercises[0].id
        var logged = service.activeSession!.exercises[0].sets[0]
        logged.weightKg = 80
        logged.reps = 5
        logged.completed = true
        service.updateSet(logged, inExerciseEntryID: entryID)
        _ = service.finishWorkout()

        let routine = Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: benchPress.id, index: 0, targetSets: 3, targetReps: 8),
        ])
        let session = service.startWorkout(routine: routine)

        XCTAssertEqual(session.exercises[0].sets.map(\.weightKg), [80, 80, 80])
        XCTAssertEqual(session.exercises[0].sets.map(\.reps), [8, 8, 8],
                       "Reps stay on the routine's target even when history says otherwise")
    }

    private var benchPress: Exercise {
        Exercise(
            id: "Barbell_Bench_Press_-_Medium_Grip",
            name: "Barbell Bench Press - Medium Grip",
            force: .push,
            level: .beginner,
            mechanic: .compound,
            equipment: "barbell",
            primaryMuscles: ["chest"],
            secondaryMuscles: ["triceps"],
            instructions: [],
            category: .strength,
            images: []
        )
    }

    func test_finishWorkout_setsFinishedAt_andClearsActive() throws {
        try service.startWorkoutWithOneCompletedSet()
        let finished = service.finishWorkout(perceivedEffort: 4, note: "Good day")
        // FinishedWorkout is a wrapper — (session, detectedPRs) — so the
        // session's own fields are one level down, not beside it.
        XCTAssertNotNil(finished?.session.finishedAt)
        XCTAssertEqual(finished?.session.perceivedEffort, 4)
        XCTAssertEqual(finished?.session.note, "Good day")
        XCTAssertNil(service.activeSession,
                     "Service should drop activeSession after finish")
    }

    /// A retry after a failed save keeps the first attempt's finish time
    /// but saves the live session, so a set ticked on the Watch or Live
    /// Activity while the error showed isn't dropped.
    func test_finishWorkout_retryAfterFailure_keepsSetsLoggedInBetween() throws {
        let started = service.startWorkout(routine: Routine(name: "Test", exercises: [
            RoutineExercise(exerciseID: "Incline_Dumbbell_Press", index: 0, targetSets: 2, targetReps: 10)
        ]))
        let entry = try XCTUnwrap(service.activeSession?.exercises.first)
        var set = try XCTUnwrap(entry.sets.first)
        set.completed = true
        set.weightKg = 25
        service.updateSet(set, inExerciseEntryID: entry.id)
        let firstTap = Date()

        repo.forceCommitFailureForTesting = true
        defer { repo.forceCommitFailureForTesting = false }
        XCTAssertNil(service.finishWorkout(at: firstTap))
        var second = try XCTUnwrap(entry.sets.last)
        second.completed = true
        second.weightKg = 25
        service.updateSet(second, inExerciseEntryID: entry.id)
        repo.forceCommitFailureForTesting = false
        let finished = try XCTUnwrap(service.finishWorkout(at: firstTap.addingTimeInterval(120))?.session)

        XCTAssertEqual(finished.completedSetCount, 2)
        XCTAssertEqual(finished.finishedAt, firstTap)
        XCTAssertEqual(repo.loadWorkoutSession(id: started.id)?.completedSetCount, 2)
    }

    func test_finishWorkout_withoutActiveSession_returnsNil() {
        XCTAssertNil(service.finishWorkout())
    }

    func test_discardWorkout_removesPersistedRow() {
        let session = service.startWorkout()
        XCTAssertEqual(repo.loadWorkoutSessions().count, 1)
        service.discardWorkout()
        XCTAssertNil(service.activeSession)
        XCTAssertEqual(repo.loadWorkoutSessions().filter { $0.id == session.id }.count, 0)
    }

    // MARK: - Stale sessions

    func test_closeIfStale_emptySessionOpenForDays_discardsRow() {
        let started = service.startWorkout(now: Date().addingTimeInterval(-208 * 3600))
        XCTAssertEqual(service.closeIfStale(), .discarded)
        XCTAssertNil(service.activeSession)
        XCTAssertEqual(service.staleClosure, .discarded)
        XCTAssertTrue(repo.loadWorkoutSessions().filter { $0.id == started.id }.isEmpty)
        service.acknowledgeStaleClosure()
        XCTAssertNil(service.staleClosure)
    }

    func test_closeIfStale_loggedSession_finishesAtLastSetNotNow() throws {
        let start = Date().addingTimeInterval(-10 * 3600)
        let started = service.startWorkout(routine: Routine(name: "Test", exercises: [
            RoutineExercise(exerciseID: "Incline_Dumbbell_Press", index: 0, targetSets: 1, targetReps: 10)
        ]), now: start)
        let entry = try XCTUnwrap(service.activeSession?.exercises.first)
        var set = try XCTUnwrap(entry.sets.first)
        set.completed = true
        set.weightKg = 25
        let lastSet = start.addingTimeInterval(1800)
        service.updateSet(set, inExerciseEntryID: entry.id, now: lastSet)

        XCTAssertEqual(service.closeIfStale(), .finished)
        service.acknowledgeStaleClosure()
        XCTAssertNil(service.activeSession)
        let stored = try XCTUnwrap(repo.loadWorkoutSessions().first { $0.id == started.id })
        XCTAssertEqual(
            try XCTUnwrap(stored.finishedAt).timeIntervalSince1970,
            lastSet.addingTimeInterval(WorkoutStalenessEngine.finishBuffer).timeIntervalSince1970,
            accuracy: 0.001
        )
        XCTAssertEqual(stored.completedSetCount, 1)
    }

    func test_closeIfStale_recentSession_isLeftOpen() throws {
        try service.startWorkoutWithOneCompletedSet()
        XCTAssertNil(service.closeIfStale())
        XCTAssertNotNil(service.activeSession)
        XCTAssertNil(service.staleClosure)
    }

    func test_closeStaleOrphans_staleExtraUnfinishedRows_areClosed() throws {
        let active = service.startWorkout()
        // Whole seconds: orphans are read back from the store, whose
        // ISO 8601 exercise encoding drops sub-second precision.
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 30 * 3600).rounded(.down))
        let lastSet = start.addingTimeInterval(1800)
        let emptyOrphan = WorkoutSession(startedAt: start, finishedAt: nil, exercises: [])
        let loggedOrphan = WorkoutSession(startedAt: start, finishedAt: nil, exercises: [
            WorkoutExerciseEntry(exerciseID: "Incline_Dumbbell_Press", index: 0, sets: [
                SetEntry(index: 1, weightKg: 25, reps: 10, completed: true, completedAt: lastSet)
            ])
        ])
        repo.upsertWorkoutSession(emptyOrphan)
        repo.upsertWorkoutSession(loggedOrphan)

        service.closeStaleOrphans()

        XCTAssertEqual(repo.loadUnfinishedWorkoutSessions().map(\.id), [active.id])
        XCTAssertTrue(repo.loadWorkoutSessions().filter { $0.id == emptyOrphan.id }.isEmpty)
        let finished = try XCTUnwrap(repo.loadWorkoutSessions().first { $0.id == loggedOrphan.id })
        XCTAssertEqual(
            try XCTUnwrap(finished.finishedAt).timeIntervalSince1970,
            lastSet.addingTimeInterval(WorkoutStalenessEngine.finishBuffer).timeIntervalSince1970,
            accuracy: 0.001
        )
    }

    func test_closeStaleOrphans_closedOrphan_bumpsTrainingRevision() {
        let saved = DataStore.current
        let store = DataStore()
        defer { DataStore.current = saved }
        repo.upsertWorkoutSession(WorkoutSession(startedAt: Date().addingTimeInterval(-30 * 3600),
                                                 finishedAt: nil, exercises: []))
        let before = store.trainingRevision

        service.closeStaleOrphans()

        XCTAssertNotEqual(store.trainingRevision, before)
    }

    func test_closeStaleOrphans_recentOrphan_isLeftOpen() {
        let active = service.startWorkout()
        let orphan = WorkoutSession(startedAt: Date().addingTimeInterval(-60), finishedAt: nil, exercises: [])
        repo.upsertWorkoutSession(orphan)

        service.closeStaleOrphans()

        XCTAssertEqual(Set(repo.loadUnfinishedWorkoutSessions().map(\.id)), [active.id, orphan.id])
    }

    // MARK: - Mutations

    private func bench() -> Exercise {
        Exercise(
            id: "Barbell_Bench_Press_-_Medium_Grip",
            name: "Barbell Bench Press",
            force: .push, level: .intermediate, mechanic: .compound,
            equipment: "barbell",
            primaryMuscles: ["chest"], secondaryMuscles: ["triceps", "shoulders"],
            instructions: [],
            category: .strength, images: []
        )
    }

    func test_addExercise_appendsToSession_withSeedSet() {
        _ = service.startWorkout()
        service.addExercise(bench())
        let exercises = service.activeSession?.exercises ?? []
        XCTAssertEqual(exercises.count, 1)
        XCTAssertEqual(exercises.first?.sets.count, 1,
                       "Adding an exercise should seed one empty set")
    }

    func test_addExercise_reindexesByPosition() {
        _ = service.startWorkout()
        service.addExercise(bench())
        service.addExercise(bench())
        let indexes = service.activeSession?.exercises.map(\.index) ?? []
        XCTAssertEqual(indexes, [0, 1])
    }

    func test_addSet_prefillsFromPreviousSet() {
        _ = service.startWorkout()
        service.addExercise(bench())
        guard let entryID = service.activeSession?.exercises.first?.id else {
            return XCTFail("Missing entry")
        }
        // Manually update the seed set's values...
        guard var seed = service.activeSession?.exercises.first?.sets.first else {
            return XCTFail("Missing seed set")
        }
        seed.weightKg = 80
        seed.reps = 5
        service.updateSet(seed, inExerciseEntryID: entryID)

        service.addSet(toExerciseID: entryID)
        let sets = service.activeSession?.exercises.first?.sets ?? []
        XCTAssertEqual(sets.count, 2)
        XCTAssertEqual(sets.last?.weightKg, 80,
                       "New set should prefill from the previous set's weight")
        XCTAssertEqual(sets.last?.reps, 5)
    }

    func test_addSet_afterARatedSet_leavesRPEUnreported() {
        _ = service.startWorkout()
        service.addExercise(bench())
        guard let entryID = service.activeSession?.exercises.first?.id,
              var seed = service.activeSession?.exercises.first?.sets.first
        else { return XCTFail("Missing seed set") }
        seed.rpe = 9
        service.updateSet(seed, inExerciseEntryID: entryID)

        service.addSet(toExerciseID: entryID)

        XCTAssertNil(service.activeSession?.exercises.first?.sets.last?.rpe)
    }

    func test_addSet_assignsNextIndex() {
        _ = service.startWorkout()
        service.addExercise(bench())
        guard let entryID = service.activeSession?.exercises.first?.id else {
            return XCTFail()
        }
        service.addSet(toExerciseID: entryID)
        service.addSet(toExerciseID: entryID)
        let indexes = service.activeSession?.exercises.first?.sets.map(\.index) ?? []
        XCTAssertEqual(indexes, [1, 2, 3])
    }

    func test_removeSet_reindexesRemaining() {
        _ = service.startWorkout()
        service.addExercise(bench())
        guard let entryID = service.activeSession?.exercises.first?.id else {
            return XCTFail()
        }
        service.addSet(toExerciseID: entryID)
        service.addSet(toExerciseID: entryID)
        // Sets [1, 2, 3]; remove the middle.
        guard let middle = service.activeSession?.exercises.first?.sets[1].id else {
            return XCTFail()
        }
        service.removeSet(setID: middle, fromExerciseEntryID: entryID)
        let indexes = service.activeSession?.exercises.first?.sets.map(\.index) ?? []
        XCTAssertEqual(indexes, [1, 2],
                       "Remaining sets should be 1-indexed contiguously after a delete")
    }

    func test_undoRemoveSet_putsTheLoggedSetBackInPlace() {
        _ = service.startWorkout()
        service.addExercise(bench())
        guard let entryID = service.activeSession?.exercises.first?.id else {
            return XCTFail()
        }
        service.addSet(toExerciseID: entryID)
        service.addSet(toExerciseID: entryID)
        guard let added = service.activeSession?.exercises.first?.sets, added.count == 3 else {
            return XCTFail("Expected three sets after adding two")
        }
        var middle = added[1]
        middle.weightKg = 82.5
        middle.completed = true
        service.updateSet(middle, inExerciseEntryID: entryID)

        service.removeSet(setID: middle.id, fromExerciseEntryID: entryID)
        service.undoRemoveSet()

        let sets = service.activeSession?.exercises.first?.sets ?? []
        guard sets.count == 3 else {
            return XCTFail("Undo must put the removed set back; found \(sets.count) sets")
        }
        XCTAssertEqual(sets[1].id, middle.id)
        XCTAssertEqual(sets[1].weightKg, 82.5)
        XCTAssertTrue(sets[1].completed)
        XCTAssertEqual(sets.map(\.index), [1, 2, 3])
    }

    func test_undoRemoveSet_twice_restoresOnce() {
        _ = service.startWorkout()
        service.addExercise(bench())
        guard let entryID = service.activeSession?.exercises.first?.id,
              let first = service.activeSession?.exercises.first?.sets.first?.id else {
            return XCTFail()
        }
        service.removeSet(setID: first, fromExerciseEntryID: entryID)
        service.undoRemoveSet()
        service.undoRemoveSet()
        XCTAssertEqual(service.activeSession?.exercises.first?.sets.count, 1)
    }

    func test_undoRemoveSet_afterSwappingTheExercise_doesNothing() throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        service.addSet(toExerciseID: try XCTUnwrap(service.activeSession?.exercises.first?.id))
        let entry = try XCTUnwrap(service.activeSession?.exercises.first)
        var logged = try XCTUnwrap(entry.sets.first)
        logged.completed = true
        service.updateSet(logged, inExerciseEntryID: entry.id)
        service.removeSet(setID: logged.id, fromExerciseEntryID: entry.id)
        let dumbbell = Exercise(
            id: "Dumbbell_Bench_Press", name: "Dumbbell Bench Press",
            force: .push, level: .intermediate, mechanic: .compound,
            equipment: "dumbbell",
            primaryMuscles: ["chest"], secondaryMuscles: ["triceps", "shoulders"],
            instructions: [],
            category: .strength, images: []
        )
        service.swapExercise(entryID: entry.id, to: dumbbell)

        service.undoRemoveSet()

        let swapped = try XCTUnwrap(service.activeSession?.exercises.first)
        XCTAssertEqual(swapped.exerciseID, "Dumbbell_Bench_Press")
        XCTAssertFalse(swapped.sets.contains { $0.id == logged.id })
    }

    func test_undoRemoveSet_ofJustLoggedSet_bringsItsRestBack() throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        let entryID = try XCTUnwrap(service.activeSession?.exercises.first?.id)
        service.addSet(toExerciseID: entryID)
        var logged = try XCTUnwrap(service.activeSession?.exercises.first?.sets.first)
        logged.completed = true
        service.updateSet(logged, inExerciseEntryID: entryID)
        let rest = try XCTUnwrap(service.activeSession?.focus?.rest)

        service.removeSet(setID: logged.id, fromExerciseEntryID: entryID)
        XCTAssertNil(service.activeSession?.focus?.rest)
        service.undoRemoveSet()

        XCTAssertEqual(service.activeSession?.focus?.rest, rest)
    }

    func test_undoRemoveSet_afterSelectingAnotherExercise_keepsTheNewSelection() throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        service.addExercise(bench())
        let entries = try XCTUnwrap(service.activeSession?.exercises)
        service.selectExercise(entries[0].id)
        service.addSet(toExerciseID: entries[0].id)
        var logged = try XCTUnwrap(service.activeSession?.exercises.first?.sets.first)
        logged.completed = true
        service.updateSet(logged, inExerciseEntryID: entries[0].id)
        service.removeSet(setID: logged.id, fromExerciseEntryID: entries[0].id)

        service.selectExercise(entries[1].id)
        service.undoRemoveSet()

        XCTAssertEqual(service.activeSession?.focus?.selectedEntryID, entries[1].id)
        XCTAssertNil(service.activeSession?.focus?.rest)
        XCTAssertEqual(service.activeSession?.exercises.first?.sets.first?.id, logged.id)
    }

    func test_undoRemoveSet_afterDiscardingTheWorkout_leavesTheNextWorkoutAlone() throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        let entry = try XCTUnwrap(service.activeSession?.exercises.first)
        service.removeSet(setID: try XCTUnwrap(entry.sets.first?.id), fromExerciseEntryID: entry.id)
        service.discardWorkout()
        _ = service.startWorkout()
        service.addExercise(bench())
        let fresh = try XCTUnwrap(service.activeSession?.exercises)

        service.undoRemoveSet()

        XCTAssertEqual(service.activeSession?.exercises, fresh)
    }

    func test_updateSet_stampsCompletedAt_onCheckOff() {
        _ = service.startWorkout()
        service.addExercise(bench())
        guard let entryID = service.activeSession?.exercises.first?.id,
              var set = service.activeSession?.exercises.first?.sets.first
        else { return XCTFail() }

        set.completed = true
        service.updateSet(set, inExerciseEntryID: entryID)
        XCTAssertNotNil(service.activeSession?.exercises.first?.sets.first?.completedAt)

        // Toggle back off — completedAt should clear.
        set.completed = false
        service.updateSet(set, inExerciseEntryID: entryID)
        XCTAssertNil(service.activeSession?.exercises.first?.sets.first?.completedAt)
    }

    /// A weight committed on focus loss right after the check is tapped
    /// must start from the live set, not the row's pre-tap copy.
    func test_currentSet_weightCommitAfterCheckOff_keepsSetCompleted() {
        _ = service.startWorkout()
        service.addExercise(bench())
        guard let entryID = service.activeSession?.exercises.first?.id,
              var set = service.activeSession?.exercises.first?.sets.first
        else { return XCTFail() }

        set.completed = true
        service.updateSet(set, inExerciseEntryID: entryID)
        guard var live = service.currentSet(id: set.id, inExerciseEntryID: entryID)
        else { return XCTFail() }
        live.weightKg = 61.25
        service.updateSet(live, inExerciseEntryID: entryID)

        let stored = service.activeSession?.exercises.first?.sets.first
        XCTAssertEqual(stored?.completed, true)
        XCTAssertNotNil(stored?.completedAt)
        XCTAssertEqual(stored?.weightKg, 61.25)
    }

    func test_removeExercise_reindexesRemainingPositions() {
        _ = service.startWorkout()
        service.addExercise(bench())
        service.addExercise(bench())
        service.addExercise(bench())
        guard let middleID = service.activeSession?.exercises[1].id else {
            return XCTFail()
        }
        service.removeExercise(id: middleID)
        let indexes = service.activeSession?.exercises.map(\.index) ?? []
        XCTAssertEqual(indexes, [0, 1])
    }

    func test_setRestSeconds_updatesOnlyThatExercise() {
        _ = service.startWorkout()
        service.addExercise(bench())
        service.addExercise(bench())
        guard let firstID = service.activeSession?.exercises.first?.id else { return XCTFail() }

        service.setRestSeconds(180, forExerciseEntryID: firstID)

        XCTAssertEqual(service.activeSession?.exercises.map(\.restSeconds), [180, nil])
        XCTAssertEqual(repo.loadWorkoutSessions().first?.exercises.first?.restSeconds, 180,
                       "Rest change should persist with the session")
    }

    /// Logs one completed set of bench at `weightKg` and finishes the workout.
    private func logBenchWorkout(weightKg: Double, reps: Int) {
        _ = service.startWorkout()
        service.addExercise(bench())
        guard let entryID = service.activeSession?.exercises.first?.id,
              var set = service.activeSession?.exercises.first?.sets.first
        else { return XCTFail("Missing seeded set") }
        set.weightKg = weightKg
        set.reps = reps
        set.completed = true
        service.updateSet(set, inExerciseEntryID: entryID)
        _ = service.finishWorkout()
    }

    func test_exerciseNote_comesBackInTheNextWorkout() throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        let entryID = try XCTUnwrap(service.activeSession?.exercises.first?.id)
        service.updateNote("Seat height 4, backrest 2", inExerciseEntryID: entryID)
        var set = try XCTUnwrap(service.activeSession?.exercises.first?.sets.first)
        set.completed = true
        service.updateSet(set, inExerciseEntryID: entryID)
        _ = service.finishWorkout()

        _ = service.startWorkout()
        service.addExercise(bench())

        XCTAssertEqual(service.activeSession?.exercises.first?.note, "Seat height 4, backrest 2")
    }

    func test_exerciseNote_clearedInTheNewestWorkout_staysCleared() throws {
        try logBenchWorkout(note: "Seat height 4")
        try logBenchWorkout(note: "")

        _ = service.startWorkout()
        service.addExercise(bench())

        XCTAssertNil(service.activeSession?.exercises.first?.note,
                     "A note cleared last time must not come back from an older workout")
        XCTAssertNil(service.previousNote(forExerciseID: bench().id))
    }

    func test_exerciseNote_newerWorkoutWithoutANote_doesNotWipeIt() throws {
        try logBenchWorkout(note: "Seat height 4")
        // A Watch import or an after-the-fact edit logs the lift with no note.
        let later = Date().addingTimeInterval(3600)
        repo.upsertWorkoutSession(WorkoutSession(startedAt: later, finishedAt: later.addingTimeInterval(1800), exercises: [
            WorkoutExerciseEntry(exerciseID: bench().id, index: 0, sets: [
                SetEntry(index: 1, weightKg: 80, reps: 8, completed: true),
            ]),
        ]))

        _ = service.startWorkout(now: later.addingTimeInterval(3600))
        service.addExercise(bench())

        XCTAssertEqual(service.activeSession?.exercises.first?.note, "Seat height 4")
    }

    func test_exerciseNote_clearedAfterAWorkoutWithoutANote_staysCleared() throws {
        try logBenchWorkout(note: "Seat height 4")
        let later = Date().addingTimeInterval(3600)
        repo.upsertWorkoutSession(WorkoutSession(startedAt: later, finishedAt: later.addingTimeInterval(1800), exercises: [
            WorkoutExerciseEntry(exerciseID: bench().id, index: 0, sets: [
                SetEntry(index: 1, weightKg: 80, reps: 8, completed: true),
            ]),
        ]))
        _ = service.startWorkout(now: later.addingTimeInterval(3600))
        service.addExercise(bench())
        let entryID = try XCTUnwrap(service.activeSession?.exercises.first?.id)
        service.updateNote("", inExerciseEntryID: entryID)
        var set = try XCTUnwrap(service.activeSession?.exercises.first?.sets.first)
        set.completed = true
        service.updateSet(set, inExerciseEntryID: entryID)
        _ = service.finishWorkout(at: later.addingTimeInterval(5400))

        XCTAssertNil(service.previousNote(forExerciseID: bench().id))
    }

    /// Logs one completed set of bench with `note` written over the one
    /// carried in, and finishes the workout.
    private func logBenchWorkout(note: String) throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        let entryID = try XCTUnwrap(service.activeSession?.exercises.first?.id)
        service.updateNote(note, inExerciseEntryID: entryID)
        var set = try XCTUnwrap(service.activeSession?.exercises.first?.sets.first)
        set.completed = true
        service.updateSet(set, inExerciseEntryID: entryID)
        _ = service.finishWorkout()
    }

    func test_exerciseNote_blankClearsIt() throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        let entryID = try XCTUnwrap(service.activeSession?.exercises.first?.id)
        service.updateNote("Wide grip", inExerciseEntryID: entryID)
        service.updateNote("   ", inExerciseEntryID: entryID)

        XCTAssertNil(service.activeSession?.exercises.first?.note)
    }

    func test_previousSessionSets_ignoreTheActiveSessionsOwnEdits() {
        logBenchWorkout(weightKg: 80, reps: 5)

        _ = service.startWorkout()
        service.addExercise(bench())
        XCTAssertEqual(service.previousSessionSets(forExerciseID: bench().id).map(\.weightKg), [80])

        guard let entryID = service.activeSession?.exercises.first?.id,
              var set = service.activeSession?.exercises.first?.sets.first
        else { return XCTFail() }
        set.weightKg = 120
        set.completed = true
        service.updateSet(set, inExerciseEntryID: entryID)

        XCTAssertEqual(service.previousSessionSets(forExerciseID: bench().id).map(\.weightKg), [80],
                       "The in-flight session never counts as 'previous'")
    }

    func test_reloadActiveSessionAfterAccountSwitch_readsTheNewAccountsHistory() throws {
        logBenchWorkout(weightKg: 80, reps: 5)
        _ = service.startWorkout()
        XCTAssertEqual(service.previousSessionSets(forExerciseID: bench().id).map(\.weightKg), [80])

        repo.deleteAll()
        let day = Date().addingTimeInterval(-86_400)
        repo.upsertWorkoutSession(WorkoutSession(startedAt: day, finishedAt: day.addingTimeInterval(3600), exercises: [
            WorkoutExerciseEntry(exerciseID: bench().id, index: 0, sets: [
                SetEntry(index: 1, weightKg: 60, reps: 5, completed: true),
            ]),
        ]))
        // The new account's in-progress workout was started on another device.
        let otherDevicesWorkout = WorkoutSession(startedAt: Date())
        repo.upsertWorkoutSession(otherDevicesWorkout)
        service.reloadActiveSession()

        XCTAssertNil(service.activeSession, "Neither the old account's workout nor another device's is resumed")
        XCTAssertEqual(service.previousSessionSets(forExerciseID: bench().id).map(\.weightKg), [60])
        XCTAssertNil(try XCTUnwrap(repo.loadWorkoutSession(id: otherDevicesWorkout.id)).finishedAt,
                     "Reloading leaves the other device's workout untouched")
    }

    func test_reloadActiveSession_resumesThisDevicesWorkout() {
        let started = service.startWorkout()
        service.reloadActiveSession()
        XCTAssertEqual(service.activeSession?.id, started.id)
    }

    func test_previousSessionSets_refreshAfterFinishingAWorkout() {
        logBenchWorkout(weightKg: 80, reps: 5)
        XCTAssertEqual(service.lastCompletedSet(forExerciseID: bench().id)?.weightKg, 80)

        logBenchWorkout(weightKg: 90, reps: 3)
        _ = service.startWorkout()

        XCTAssertEqual(service.previousSessionSets(forExerciseID: bench().id).map(\.weightKg), [90])
        XCTAssertEqual(service.lastCompletedSet(forExerciseID: bench().id)?.reps, 3)
    }

    func test_previousSessionSets_exerciseLoggedTwice_mergesBothEntriesInOrder() {
        repo.upsertWorkoutSession(WorkoutSession(
            startedAt: Date().addingTimeInterval(-7200),
            finishedAt: Date().addingTimeInterval(-3600),
            exercises: [
                WorkoutExerciseEntry(exerciseID: bench().id, index: 0, sets: [
                    SetEntry(index: 1, weightKg: 80, reps: 5, completed: true),
                ]),
                WorkoutExerciseEntry(exerciseID: bench().id, index: 1, sets: [
                    SetEntry(index: 1, weightKg: 60, reps: 10, completed: true),
                ]),
            ]
        ))
        _ = service.startWorkout()

        XCTAssertEqual(service.previousSessionSets(forExerciseID: bench().id).map(\.weightKg), [80, 60])
    }

    func test_previousSessionSets_unfinishedSessionFromAnotherDevice_isIgnored() {
        logBenchWorkout(weightKg: 80, reps: 5)
        repo.upsertWorkoutSession(WorkoutSession(
            startedAt: Date().addingTimeInterval(-600),
            exercises: [
                WorkoutExerciseEntry(exerciseID: bench().id, index: 0, sets: [
                    SetEntry(index: 1, weightKg: 40, reps: 5, completed: true),
                ]),
            ]
        ))
        _ = service.startWorkout()

        XCTAssertEqual(service.previousSessionSets(forExerciseID: bench().id).map(\.weightKg), [80],
                       "A half-done workout still open elsewhere isn't 'last time'")
    }

    func test_previousSessionSets_beyondTheHistoryFetchCap_stillFound() {
        logBenchWorkout(weightKg: 70, reps: 5)
        for offset in 1...SwiftDataRepository.workoutHistoryFetchLimit {
            repo.upsertWorkoutSession(WorkoutSession(
                startedAt: Date().addingTimeInterval(Double(offset)),
                finishedAt: Date().addingTimeInterval(Double(offset) + 1)
            ))
        }
        _ = service.startWorkout()

        XCTAssertEqual(service.previousSessionSets(forExerciseID: bench().id).map(\.weightKg), [70])
    }

    func test_startWorkout_fromRoutine_afterHittingTheTarget_seedsTheNextLoad() {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        logBenchWorkout(weightKg: 80, reps: 8)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ]))

        XCTAssertEqual(session.exercises[0].sets.map(\.weightKg), [82.5, 82.5, 82.5])
        XCTAssertEqual(session.exercises[0].sets.map(\.reps), [8, 8, 8])
    }

    func test_deloadWeek_seedsLighterSetsAndUseNormalRestoresOnlyPendingOnes() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let calendar = Calendar.current
        let thisWeek = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: Date())).start
        // Week 5 is the baseline: the week of the first workout never
        // counts as a rise, so four rising weeks need one before them.
        for (weeksAgo, kg) in [(5, 60.0), (4, 65.0), (3, 70.0), (2, 75.0), (1, 80.0)] {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: 1 - 7 * weeksAgo, to: thisWeek))
            repo.upsertWorkoutSession(WorkoutSession(startedAt: day, finishedAt: day.addingTimeInterval(3600), exercises: [
                WorkoutExerciseEntry(exerciseID: bench().id, index: 0, sets: [
                    SetEntry(index: 1, weightKg: kg, reps: 8, completed: true),
                ]),
            ]))
        }

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ]))
        XCTAssertEqual(service.activeAdjustment, .deload)
        XCTAssertEqual(session.adjustment, .deload)
        XCTAssertEqual(session.exercises[0].sets.map(\.weightKg), [75, 75, 75])
        XCTAssertEqual(session.exercises[0].sets.map(\.reps), [5, 5, 5])

        let entry = session.exercises[0]
        var logged = entry.sets[0]
        logged.completed = true
        service.updateSet(logged, inExerciseEntryID: entry.id)
        service.useNormalSuggestions(true)

        let sets = try XCTUnwrap(service.activeSession?.exercises.first?.sets)
        XCTAssertNil(service.activeAdjustment)
        XCTAssertNil(service.activeSession?.adjustment, "The session records that it went back to normal")
        XCTAssertEqual(sets[0].weightKg, 75, "A logged set keeps what was lifted")
        XCTAssertEqual(sets[0].reps, 5)
        XCTAssertEqual(sets.dropFirst().map(\.weightKg), [82.5, 82.5])
        XCTAssertEqual(sets.dropFirst().map(\.reps), [8, 8])
    }

    /// A fixed Wednesday noon. The service reads weeks through
    /// `Calendar.current`, so the history is laid out in that calendar too.
    private func pinnedNow() throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 11, hour: 12)))
    }

    /// Bench, squat and deadlift at the same load for three weeks before
    /// `now`'s week (or before last week's deload): three stalled lifts,
    /// enough for `DeloadEngine` to call a deload. `deloadLastWeek` adds a
    /// lighter deload session after them.
    private func logStalledBlock(before now: Date, deloadLastWeek: Bool) throws {
        let calendar = Calendar.current
        let thisWeek = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: now)).start
        let lifts = [bench().id, "Barbell_Squat", "Barbell_Deadlift"]
        func logged(weeksAgo: Int, kg: Double, reps: Int, adjustment: ProgressionEngine.Adjustment?) throws {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: 1 - 7 * weeksAgo, to: thisWeek))
            var session = WorkoutSession(startedAt: day, finishedAt: day.addingTimeInterval(3600), exercises: lifts.enumerated().map { index, id in
                WorkoutExerciseEntry(exerciseID: id, index: index, sets: [
                    SetEntry(index: 1, weightKg: kg, reps: reps, completed: true),
                ])
            })
            session.adjustment = adjustment
            repo.upsertWorkoutSession(session)
        }
        // Without a deload the block runs up to last week, so no two-week
        // gap starts a return ramp.
        for weeksAgo in deloadLastWeek ? [4, 3, 2] : [3, 2, 1] {
            try logged(weeksAgo: weeksAgo, kg: 100, reps: 8, adjustment: nil)
        }
        if deloadLastWeek {
            try logged(weeksAgo: 1, kg: 90, reps: 5, adjustment: .deload)
        }
    }

    // MARK: - Effort read and the double step

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// A Wednesday noon in UTC: mid-week in any time zone, so the
    /// service's own calendar puts each history day in the same week.
    private func wednesdayNoonUTC() throws -> Date {
        try XCTUnwrap(Self.utc.date(from: DateComponents(year: 2026, month: 3, day: 11, hour: 12)))
    }

    /// Stores a finished bench workout `weeksAgo` weeks before `now`.
    private func storeBench(_ sets: [SetEntry], weeksAgo: Int, before now: Date) throws {
        let day = try XCTUnwrap(Self.utc.date(byAdding: .day, value: -7 * weeksAgo, to: now))
        repo.upsertWorkoutSession(WorkoutSession(startedAt: day, finishedAt: day.addingTimeInterval(3600), exercises: [
            WorkoutExerciseEntry(exerciseID: bench().id, index: 0, sets: sets),
        ]))
    }

    func test_backOffLastSetAtRPE10_holdsTheTopLoad() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try wednesdayNoonUTC()
        try storeBench([
            SetEntry(index: 1, weightKg: 100, reps: 10, completed: true),
            SetEntry(index: 2, weightKg: 100, reps: 10, completed: true),
            SetEntry(index: 3, weightKg: 90, reps: 10, rpe: ProgressionEngine.rpe(repsInReserve: 0), completed: true),
        ], weeksAgo: 1, before: now)

        _ = service.startWorkout(now: now)
        service.addExercise(bench())

        let entry = try XCTUnwrap(service.activeSession?.exercises.first)
        XCTAssertEqual(service.progression(for: entry), .init(weightKg: 100, reps: 10, reason: .repeatLoad),
                       "No reps left on the back-off must hold the top sets' load")
    }

    func test_threePlusLeftOnACompoundAtTheTop_addsTwoSteps() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try wednesdayNoonUTC()
        try storeBench([
            SetEntry(index: 1, weightKg: 100, reps: 10, completed: true),
            SetEntry(index: 2, weightKg: 100, reps: 10, rpe: ProgressionEngine.rpe(repsInReserve: 3), completed: true),
        ], weeksAgo: 1, before: now)

        _ = service.startWorkout(now: now)
        service.addExercise(bench())

        XCTAssertEqual(service.activeSession?.exercises.first?.sets.first?.weightKg, 105)
    }

    func test_deloadWeek_afterThreePlusLeft_takesNoDoubleStep() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try wednesdayNoonUTC()
        // Four rising weeks after a baseline call a deload; the last was easy.
        for (weeksAgo, kg) in [(5, 60.0), (4, 65.0), (3, 70.0), (2, 75.0)] {
            try storeBench([SetEntry(index: 1, weightKg: kg, reps: 8, completed: true)], weeksAgo: weeksAgo, before: now)
        }
        try storeBench([
            SetEntry(index: 1, weightKg: 80, reps: 8, rpe: ProgressionEngine.rpe(repsInReserve: 3), completed: true),
        ], weeksAgo: 1, before: now)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 2, targetReps: 8),
        ]), now: now)

        XCTAssertEqual(service.activeAdjustment, .deload)
        XCTAssertEqual(session.exercises[0].sets.map(\.weightKg), [75, 75],
                       "Lowered from one step up (82.5), not two (85)")

        service.useNormalSuggestions(true)
        XCTAssertEqual(service.activeSession?.exercises.first?.sets.map(\.weightKg), [85, 85],
                       "A normal day takes the double step")
    }

    func test_threeWeeksOff_firstWorkoutBackRunsLighterWithFewerSets() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try wednesdayNoonUTC()
        try storeBench([SetEntry(index: 1, weightKg: 100, reps: 8, completed: true)], weeksAgo: 3, before: now)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ]), now: now)

        XCTAssertEqual(service.returnRamp, ReturnRampEngine.Ramp(step: .firstWeek, daysOff: 21))
        XCTAssertEqual(session.adjustment, .returnFirstWeek)
        XCTAssertEqual(session.exercises[0].sets.map(\.weightKg), [85, 85],
                       "85 % of the last load (100) on the step, two of three sets")
    }

    func test_seeded_firstWeekBack_matchesWhatStartWorkoutOpens() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try wednesdayNoonUTC()
        try storeBench([SetEntry(index: 1, weightKg: 100, reps: 8, completed: true)], weeksAgo: 3, before: now)
        service.invalidatePreviousSetCache()
        let routine = Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ])
        let entry = try XCTUnwrap(RoutineSeedEngine.sessionExercises(for: routine, previousSet: { self.service.lastCompletedSet(forExerciseID: $0) }).first)

        let adjustment = service.upcomingAdjustment(now: now)
        let seeded = service.seeded(entry, routine: routine, adjustment: adjustment)
        let started = service.startWorkout(routine: routine, now: now)

        XCTAssertEqual(adjustment, .returnFirstWeek)
        XCTAssertEqual(seeded.sets.map(\.weightKg), [85, 85])
        XCTAssertEqual(seeded.sets.map(\.weightKg), started.exercises[0].sets.map(\.weightKg))
        XCTAssertEqual(seeded.sets.map(\.reps), started.exercises[0].sets.map(\.reps))
    }

    func test_seeded_usualDay_takesTheProgressionStepLikeStartWorkout() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try wednesdayNoonUTC()
        try storeBench([SetEntry(index: 1, weightKg: 100, reps: 8, completed: true)], weeksAgo: 1, before: now)
        service.invalidatePreviousSetCache()
        let routine = Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ])
        let entry = try XCTUnwrap(RoutineSeedEngine.sessionExercises(for: routine, previousSet: { self.service.lastCompletedSet(forExerciseID: $0) }).first)

        let adjustment = service.upcomingAdjustment(now: now)
        let seeded = service.seeded(entry, routine: routine, adjustment: adjustment)
        let started = service.startWorkout(routine: routine, now: now)

        XCTAssertNil(adjustment)
        XCTAssertEqual(seeded.sets.count, 3)
        XCTAssertGreaterThan(seeded.sets.first?.weightKg ?? 0, 100, "A step up from the last set, not a repeat")
        XCTAssertEqual(seeded.sets.map(\.weightKg), started.exercises[0].sets.map(\.weightKg))
    }

    func test_useNormalInFirstWeekBack_restoresTheTrimmedSets() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try wednesdayNoonUTC()
        try storeBench([SetEntry(index: 1, weightKg: 100, reps: 8, completed: true)], weeksAgo: 3, before: now)
        service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ]), now: now)

        service.useNormalSuggestions(true)

        XCTAssertEqual(service.activeSession?.exercises.first?.sets.map(\.weightKg), [102.5, 102.5, 102.5],
                       "All three sets back, at the normal load")
        XCTAssertEqual(service.activeSession?.exercises.first?.sets.map(\.index), [1, 2, 3])
    }

    func test_useLighterAfterUseNormalInFirstWeekBack_trimsTheSetsAgain() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try wednesdayNoonUTC()
        try storeBench([SetEntry(index: 1, weightKg: 100, reps: 8, completed: true)], weeksAgo: 3, before: now)
        service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ]), now: now)

        service.useNormalSuggestions(true)
        service.useNormalSuggestions(false)

        XCTAssertEqual(service.activeSession?.exercises.first?.sets.map(\.weightKg), [85, 85],
                       "Back to two of three sets, at the lighter load")
        XCTAssertEqual(service.activeSession?.adjustment, .returnFirstWeek)
    }

    func test_sessionAfterADeloadWeek_progressesFromTheLastNormalSession() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try pinnedNow()
        try logStalledBlock(before: now, deloadLastWeek: true)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 2, targetReps: 8),
        ]), now: now)

        XCTAssertNil(service.activeAdjustment,
                     "Three stalled lifts would call a deload, but one was just taken")
        XCTAssertEqual(session.exercises[0].sets.map(\.weightKg), [102.5, 102.5])
        XCTAssertEqual(service.previousSessionSets(forExerciseID: bench().id).map(\.weightKg), [90],
                       "The previous hint still shows what was really lifted")
    }

    func test_emptyWorkoutInADeloadWeek_recordsTheDeloadOnlyOnceASetIsLowered() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try pinnedNow()
        try logStalledBlock(before: now, deloadLastWeek: false)

        let session = service.startWorkout(now: now)
        XCTAssertEqual(service.activeAdjustment, .deload)
        XCTAssertNil(session.adjustment, "Nothing has been lightened yet")
        XCTAssertFalse(service.adjustmentAffectsSession, "No banner over a workout with nothing to lighten")

        service.addExercise(bench())
        XCTAssertEqual(service.activeSession?.adjustment, .deload)
        XCTAssertTrue(service.adjustmentAffectsSession)
        service.useNormalSuggestions(true)
        XCTAssertTrue(service.adjustmentAffectsSession, "The banner stays so the user can switch back")
    }

    func test_deloadDeclined_laterWorkoutThatWeek_startsAtNormalLoads() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try pinnedNow()
        try logStalledBlock(before: now, deloadLastWeek: false)
        let routine = Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 2, targetReps: 8),
        ])

        _ = service.startWorkout(routine: routine, now: now)
        XCTAssertEqual(service.activeAdjustment, .deload)
        service.useNormalSuggestions(true)
        XCTAssertEqual(service.proposedAdjustment, .deload, "The workout it was turned down in can still switch back")

        let later = service.startWorkout(routine: routine, now: now.addingTimeInterval(2 * 86_400))
        XCTAssertNil(service.activeAdjustment)
        XCTAssertEqual(later.exercises[0].sets.map(\.weightKg), [102.5, 102.5])
    }

    func test_deloadDeclined_upcomingDeloadLaterThatWeek_isNil() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try pinnedNow()
        try logStalledBlock(before: now, deloadLastWeek: false)
        XCTAssertNotNil(service.upcomingDeload(now: now))

        _ = service.startWorkout(now: now)
        service.useNormalSuggestions(true)

        XCTAssertNil(service.upcomingDeload(now: now.addingTimeInterval(86_400)),
                     "Plan a workout must not preview a deload the next workout won't apply")
    }

    func test_deloadDeclinedThenRestored_laterWorkoutThatWeek_isLighter() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        let now = try pinnedNow()
        try logStalledBlock(before: now, deloadLastWeek: false)

        _ = service.startWorkout(now: now)
        service.useNormalSuggestions(true)
        service.useNormalSuggestions(false)

        _ = service.startWorkout(now: now.addingTimeInterval(2 * 86_400))
        XCTAssertEqual(service.activeAdjustment, .deload)
    }

    func test_deloadWeekWithAutoProgressionOff_recordsNoAdjustment() throws {
        let saved = DataStore.current
        defer { DataStore.current = saved }
        let store = DataStore(seedSampleData: false)
        store.profile.trainingPreferences = TrainingPreferences(autoProgression: false)
        DataStore.current = store
        let now = try pinnedNow()
        try logStalledBlock(before: now, deloadLastWeek: false)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 2, targetReps: 8),
        ]), now: now)

        XCTAssertEqual(service.activeAdjustment, .deload)
        XCTAssertNil(session.adjustment, "The sets kept the user's own loads")
        service.useNormalSuggestions(true)
        XCTAssertNil(service.activeSession?.adjustment)
        service.useNormalSuggestions(false)
        XCTAssertNil(service.activeSession?.adjustment, "Toggling back doesn't tag the session either")
    }

    func test_plannedSetTwoRepsShort_dropsTheRemainingSetsOneStep() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        logBenchWorkout(weightKg: 80, reps: 8)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ]))
        let entry = session.exercises[0]
        let planned = try XCTUnwrap(entry.sets.first?.weightKg)

        var logged = entry.sets[0]
        logged.reps = entry.sets[0].reps - 2
        logged.completed = true
        service.updateSet(logged, inExerciseEntryID: entry.id)

        let sets = try XCTUnwrap(service.activeSession?.exercises.first?.sets)
        XCTAssertEqual(sets.map(\.weightKg), [planned, planned - 2.5, planned - 2.5])
    }

    /// The check is tapped before the typed reps commit (the field saves on
    /// focus loss), so the short reps arrive on a set that is already done.
    /// The remaining sets must still drop.
    func test_repsCommittedAfterCheck_stillDropsTheRemainingSets() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        logBenchWorkout(weightKg: 80, reps: 8)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ]))
        let entry = session.exercises[0]
        let planned = try XCTUnwrap(entry.sets.first?.weightKg)

        var checked = entry.sets[0]
        checked.completed = true
        service.updateSet(checked, inExerciseEntryID: entry.id)
        var typed = try XCTUnwrap(service.currentSet(id: checked.id, inExerciseEntryID: entry.id))
        typed.reps = entry.sets[0].reps - 2
        service.updateSet(typed, inExerciseEntryID: entry.id)

        let sets = try XCTUnwrap(service.activeSession?.exercises.first?.sets)
        XCTAssertEqual(sets.map(\.weightKg), [planned, planned - 2.5, planned - 2.5])
    }

    /// A heavier weight typed and then checked carries to the sets after it,
    /// even though it commits after the check.
    func test_weightCommittedAfterCheck_carriesToThePendingSets() throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        let entryID = try XCTUnwrap(service.activeSession?.exercises.first?.id)
        service.addSet(toExerciseID: entryID)
        service.addSet(toExerciseID: entryID)
        let first = try XCTUnwrap(service.activeSession?.exercises.first?.sets.first)
        let planned = first.weightKg

        var checked = first
        checked.completed = true
        service.updateSet(checked, inExerciseEntryID: entryID)
        var typed = try XCTUnwrap(service.currentSet(id: first.id, inExerciseEntryID: entryID))
        typed.weightKg = planned + 10
        service.updateSet(typed, inExerciseEntryID: entryID)

        let sets = try XCTUnwrap(service.activeSession?.exercises.first?.sets)
        XCTAssertEqual(sets.map(\.weightKg), [planned + 10, planned + 10, planned + 10])
        XCTAssertEqual(sets.map(\.completed), [true, false, false])
    }

    /// Unchecking the set that lowered the rest puts their load back.
    func test_uncheckingAShortSet_restoresTheDroppedLoad() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        logBenchWorkout(weightKg: 80, reps: 8)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ]))
        let entry = session.exercises[0]
        let planned = try XCTUnwrap(entry.sets.first?.weightKg)

        var logged = entry.sets[0]
        logged.reps = entry.sets[0].reps - 2
        logged.completed = true
        service.updateSet(logged, inExerciseEntryID: entry.id)
        var unchecked = try XCTUnwrap(service.currentSet(id: logged.id, inExerciseEntryID: entry.id))
        unchecked.completed = false
        service.updateSet(unchecked, inExerciseEntryID: entry.id)

        let sets = try XCTUnwrap(service.activeSession?.exercises.first?.sets)
        XCTAssertEqual(sets.map(\.weightKg), [planned, planned, planned])
    }

    /// The lowered sets' undo record is written to disk as it is made, so a
    /// relaunch mid-rest keeps it, and ending the workout drops it with the seed.
    func test_shortSet_savesItsEffect_andFinishingClearsTheWorkoutMemory() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        logBenchWorkout(weightKg: 80, reps: 8)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ]))
        let entry = session.exercises[0]
        var logged = entry.sets[0]
        logged.reps = entry.sets[0].reps - 2
        logged.completed = true
        service.updateSet(logged, inExerciseEntryID: entry.id)

        let stored = try XCTUnwrap(SetCompletionEffect.load())
        XCTAssertEqual(stored.entryID, entry.id)
        XCTAssertEqual(stored.setID, logged.id)
        XCTAssertFalse(stored.moves.isEmpty)
        XCTAssertEqual(SeedRoutine.load()?.sessionID, session.id)

        service.finishWorkout()

        XCTAssertNil(SetCompletionEffect.load())
        XCTAssertNil(SeedRoutine.load())
    }

    /// Correcting the reps during rest re-decides: a short set fixed to the
    /// target no longer lowers the rest, and a set the user edited by hand
    /// keeps its value.
    func test_correctingRepsToTarget_undoesTheDropButKeepsManualEdits() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        logBenchWorkout(weightKg: 80, reps: 8)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ]))
        let entry = session.exercises[0]
        let planned = try XCTUnwrap(entry.sets.first?.weightKg)
        let target = entry.sets[0].reps

        var logged = entry.sets[0]
        logged.reps = target - 2
        logged.completed = true
        service.updateSet(logged, inExerciseEntryID: entry.id)
        var manual = try XCTUnwrap(service.currentSet(id: entry.sets[2].id, inExerciseEntryID: entry.id))
        manual.weightKg = planned - 10
        service.updateSet(manual, inExerciseEntryID: entry.id)
        var corrected = try XCTUnwrap(service.currentSet(id: logged.id, inExerciseEntryID: entry.id))
        corrected.reps = target
        service.updateSet(corrected, inExerciseEntryID: entry.id)

        let sets = try XCTUnwrap(service.activeSession?.exercises.first?.sets)
        XCTAssertEqual(sets.map(\.weightKg), [planned, planned, planned - 10])
    }

    /// Pending sets the user put back to the planned load by hand (the edit
    /// carries down) stay there when the short set is saved again without
    /// new values, such as a note.
    func test_unchangedResave_keepsAPendingSetEditedBackByHand() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        logBenchWorkout(weightKg: 80, reps: 8)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 3, targetReps: 8),
        ]))
        let entry = session.exercises[0]
        let planned = try XCTUnwrap(entry.sets.first?.weightKg)

        var logged = entry.sets[0]
        logged.reps = entry.sets[0].reps - 2
        logged.completed = true
        service.updateSet(logged, inExerciseEntryID: entry.id)
        var manual = try XCTUnwrap(service.currentSet(id: entry.sets[1].id, inExerciseEntryID: entry.id))
        manual.weightKg = planned
        service.updateSet(manual, inExerciseEntryID: entry.id)
        var noted = try XCTUnwrap(service.currentSet(id: logged.id, inExerciseEntryID: entry.id))
        noted.note = "Felt heavy"
        service.updateSet(noted, inExerciseEntryID: entry.id)

        let sets = try XCTUnwrap(service.activeSession?.exercises.first?.sets)
        XCTAssertEqual(sets.map(\.weightKg), [planned, planned, planned])
    }

    /// Unchecking keeps a typed load on the sets below, so checking again
    /// still finds them at the logged weight.
    func test_uncheckAfterTypedWeight_keepsTheCarriedLoad() throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        let entryID = try XCTUnwrap(service.activeSession?.exercises.first?.id)
        service.addSet(toExerciseID: entryID)
        let first = try XCTUnwrap(service.activeSession?.exercises.first?.sets.first)
        let planned = first.weightKg

        var checked = first
        checked.completed = true
        service.updateSet(checked, inExerciseEntryID: entryID)
        var typed = try XCTUnwrap(service.currentSet(id: first.id, inExerciseEntryID: entryID))
        typed.weightKg = planned + 20
        service.updateSet(typed, inExerciseEntryID: entryID)
        var unchecked = try XCTUnwrap(service.currentSet(id: first.id, inExerciseEntryID: entryID))
        unchecked.completed = false
        service.updateSet(unchecked, inExerciseEntryID: entryID)

        let sets = try XCTUnwrap(service.activeSession?.exercises.first?.sets)
        XCTAssertEqual(sets.map(\.weightKg), [planned + 20, planned + 20])
    }

    func test_uncheckingARatedSet_clearsItsEffort() throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        let entryID = try XCTUnwrap(service.activeSession?.exercises.first?.id)
        service.addSet(toExerciseID: entryID)
        let first = try XCTUnwrap(service.activeSession?.exercises.first?.sets.first)

        var rated = first
        rated.completed = true
        rated.rpe = 10
        service.updateSet(rated, inExerciseEntryID: entryID)
        var unchecked = try XCTUnwrap(service.currentSet(id: first.id, inExerciseEntryID: entryID))
        unchecked.completed = false
        service.updateSet(unchecked, inExerciseEntryID: entryID)

        XCTAssertNil(service.currentSet(id: first.id, inExerciseEntryID: entryID)?.rpe)
    }

    func test_addingASetAfterARatedOne_clearsTheStaleEffort() throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        let entryID = try XCTUnwrap(service.activeSession?.exercises.first?.id)
        let first = try XCTUnwrap(service.activeSession?.exercises.first?.sets.first)
        var rated = first
        rated.completed = true
        rated.rpe = 10
        service.updateSet(rated, inExerciseEntryID: entryID)

        service.addSet(toExerciseID: entryID)

        let sets = try XCTUnwrap(service.activeSession?.exercises.first?.sets)
        XCTAssertEqual(sets.count, 2)
        XCTAssertNil(sets[0].rpe, "A middle set must not keep the answer about the old last set")
        XCTAssertTrue(sets[0].completed)
    }

    func test_startWorkout_routineListingAnExerciseTwice_keepsEachSlotsTarget() {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        logBenchWorkout(weightKg: 80, reps: 8)

        let session = service.startWorkout(routine: Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: bench().id, index: 0, targetSets: 1, targetReps: 8),
            RoutineExercise(exerciseID: bench().id, index: 1, targetSets: 1, targetReps: 12),
        ]))

        XCTAssertEqual(session.exercises[0].sets[0].reps, 8)
        XCTAssertEqual(session.exercises[1].sets[0].reps, 12, "The second slot keeps its own target")
    }

    func test_applyProgression_fillsTheUncheckedSets() throws {
        let saved = DataStore.current
        DataStore.current = nil
        defer { DataStore.current = saved }
        logBenchWorkout(weightKg: 80, reps: 10)
        _ = service.startWorkout()
        service.addExercise(bench())
        let entry = try XCTUnwrap(service.activeSession?.exercises.first)
        var set = try XCTUnwrap(entry.sets.first)
        set.weightKg = 70
        set.reps = 12
        service.updateSet(set, inExerciseEntryID: entry.id)

        service.applyProgression(toExerciseEntryID: entry.id)

        let applied = try XCTUnwrap(service.activeSession?.exercises.first?.sets.first)
        XCTAssertEqual(applied.weightKg, 82.5)
        XCTAssertEqual(applied.reps, 6)
    }

    func test_supersetSet_movesToThePartnerWithoutResting() throws {
        _ = service.startWorkout()
        service.addExercise(bench())
        service.addExercise(bench())
        let first = try XCTUnwrap(service.activeSession?.exercises.first)
        service.supersetWithNext(first.id)

        var set = try XCTUnwrap(first.sets.first)
        set.completed = true
        service.updateSet(set, inExerciseEntryID: first.id)

        let session = try XCTUnwrap(service.activeSession)
        XCTAssertNil(session.focus?.rest, "Rest waits until the round is done")
        XCTAssertEqual(session.focus?.selectedEntryID, session.exercises[1].id)
    }

    func test_renameWorkout_emptyStringClearsName() {
        _ = service.startWorkout(routine: Routine(name: "Old", exercises: []))
        service.renameWorkout("  ")
        XCTAssertNil(service.activeSession?.name,
                     "Whitespace-only rename should clear name to nil")
    }

    // MARK: - Workouts finished on another device

    func test_reconcileWithStore_rowFinishedElsewhere_dropsActiveWithoutOverwriting() throws {
        try service.startWorkoutWithOneCompletedSet()
        var finishedElsewhere = try XCTUnwrap(service.activeSession)
        let end = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        finishedElsewhere.finishedAt = end
        finishedElsewhere.perceivedEffort = 8
        finishedElsewhere.note = "Finished on the iPad"
        repo.upsertWorkoutSession(finishedElsewhere)

        service.reconcileWithStore()

        XCTAssertNil(service.activeSession)
        XCTAssertNil(service.closeIfStale())
        let stored = try XCTUnwrap(repo.loadWorkoutSession(id: finishedElsewhere.id))
        XCTAssertEqual(stored.note, "Finished on the iPad")
        XCTAssertEqual(stored.perceivedEffort, 8)
        XCTAssertEqual(try XCTUnwrap(stored.finishedAt).timeIntervalSince1970, end.timeIntervalSince1970, accuracy: 0.001)
    }

    func test_reconcileWithStore_rowStillInProgress_keepsActive() throws {
        let started = try service.startWorkoutWithOneCompletedSet()
        service.reconcileWithStore()
        XCTAssertEqual(service.activeSession?.id, started.id)
    }

    func test_workoutSessionClaim_adoptsOnlyThisDevicesWorkout() {
        let mine = WorkoutSession(startedAt: Date().addingTimeInterval(-600))
        let otherDevice = WorkoutSession(startedAt: Date())
        let unfinished = [otherDevice, mine]

        XCTAssertEqual(WorkoutSessionClaim.session(mine.id).adoptable(from: unfinished)?.id, mine.id)
        XCTAssertNil(WorkoutSessionClaim.idle.adoptable(from: unfinished))
        XCTAssertNil(WorkoutSessionClaim.session(UUID()).adoptable(from: unfinished))
        XCTAssertEqual(WorkoutSessionClaim.unknown.adoptable(from: unfinished)?.id, otherDevice.id,
                       "Before claims were kept, the newest unfinished row was resumed")
    }

    func test_workoutSessionClaim_roundTripsThroughDefaults() throws {
        let suite = "WorkoutSessionClaimTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(WorkoutSessionClaim.load(from: defaults), .unknown)
        let id = UUID()
        WorkoutSessionClaim.save(.session(id), to: defaults)
        XCTAssertEqual(WorkoutSessionClaim.load(from: defaults), .session(id))
        WorkoutSessionClaim.save(.idle, to: defaults)
        XCTAssertEqual(WorkoutSessionClaim.load(from: defaults), .idle)
    }

    func test_startAndFinish_recordThisDevicesClaim() throws {
        let started = try service.startWorkoutWithOneCompletedSet()
        XCTAssertEqual(WorkoutSessionClaim.load(), .session(started.id))
        service.finishWorkout()
        XCTAssertEqual(WorkoutSessionClaim.load(), .idle)
    }
}

// Renamed from `PRDetectionServiceTests` — that name is already taken
// by the dedicated `PRDetectionServiceTests.swift` (bodyweight-rep PR
// coverage). Two classes with the same name failed the test build with
// "invalid redeclaration". These ingest-focused tests keep a distinct
// name so both suites compile and run.
@MainActor
final class PRDetectionServiceIngestTests: XCTestCase {

    private var repo: SwiftDataRepository!

    override func setUp() {
        super.setUp()
        repo = SwiftDataRepository.shared
        repo.configureForTesting()
    }

    override func tearDown() {
        repo.deleteAll()
        super.tearDown()
    }

    private func session(exerciseID: String, sets: [SetEntry]) -> WorkoutSession {
        WorkoutSession(
            startedAt: Date().addingTimeInterval(-3600),
            finishedAt: Date(),
            exercises: [WorkoutExerciseEntry(exerciseID: exerciseID, index: 0, sets: sets)]
        )
    }

    func test_ingest_firstSession_storesBaselineWithoutCelebrating() {
        let s = session(exerciseID: "Bench", sets: [
            SetEntry(index: 1, weightKg: 100, reps: 5, completed: true),
            SetEntry(index: 2, weightKg: 100, reps: 5, completed: true),
        ])
        let detected = PRDetectionService.shared.ingest(session: s)
        XCTAssertTrue(detected.isEmpty,
                      "The first log of an exercise is a baseline, not a PR")
        let stored = repo.loadPersonalRecords()
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored.first?.exerciseID, "Bench")
        XCTAssertNotNil(stored.first?.bestEstimatedOneRepMaxKg)
    }

    func test_ingest_subsequentLowerSession_doesNotOverwrite() {
        let big = session(exerciseID: "Bench", sets: [
            SetEntry(index: 1, weightKg: 120, reps: 5, completed: true),
        ])
        PRDetectionService.shared.ingest(session: big)

        let small = session(exerciseID: "Bench", sets: [
            SetEntry(index: 1, weightKg: 80, reps: 5, completed: true),
        ])
        let detected = PRDetectionService.shared.ingest(session: small)
        XCTAssertTrue(detected.isEmpty,
                      "A weaker session should not detect new PRs")
        let stored = repo.loadPersonalRecords().first
        XCTAssertEqual(stored?.bestAbsoluteWeightKg, 120)
    }

    func test_ingest_warmupAndIncompleteSets_excluded() {
        let s = session(exerciseID: "Bench", sets: [
            SetEntry(index: 1, weightKg: 200, reps: 1, completed: true, isWarmup: true),
            SetEntry(index: 2, weightKg: 150, reps: 1, completed: false),
            SetEntry(index: 3, weightKg: 100, reps: 5, completed: true),
        ])
        PRDetectionService.shared.ingest(session: s)
        let stored = repo.loadPersonalRecords().first
        XCTAssertEqual(stored?.bestAbsoluteWeightKg, 100,
                       "Warmup + incomplete sets should not contribute to PRs")
    }

    func test_ingest_inProgressSession_isSkipped() {
        let s = WorkoutSession(
            startedAt: Date(),
            finishedAt: nil,
            exercises: [WorkoutExerciseEntry(exerciseID: "Bench", index: 0,
                sets: [SetEntry(index: 1, weightKg: 999, reps: 1, completed: true)])]
        )
        let detected = PRDetectionService.shared.ingest(session: s)
        XCTAssertTrue(detected.isEmpty,
                      "Only finished sessions should produce PRs")
        XCTAssertTrue(repo.loadPersonalRecords().isEmpty)
    }
}
