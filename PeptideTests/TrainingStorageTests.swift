import SwiftData
import XCTest
@testable import Peptide

/// Round-trip tests for the training-side SwiftData layer:
/// `StoredWorkoutSession`, `StoredCustomExercise`, `StoredRoutine`, and
/// `StoredPersonalRecord`. These models embed JSON blobs for their
/// nested arrays (sets, exercises, instructions), so the encode →
/// decode → re-encode path is the most fragile surface to regress.
@MainActor
final class TrainingStorageTests: XCTestCase {

    private var repo: SwiftDataRepository!

    override func setUp() {
        super.setUp()
        repo = SwiftDataRepository.shared
        repo.configureForTesting()
    }

    override func tearDown() {
        repo.deleteAll()
        repo = nil
        super.tearDown()
    }

    // MARK: - Workout session round-trip

    private func makeSession() -> WorkoutSession {
        WorkoutSession(
            name: "Push day",
            routineID: UUID(),
            programID: nil,
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            finishedAt: Date(timeIntervalSince1970: 1_700_003_600),
            exercises: [
                WorkoutExerciseEntry(
                    exerciseID: "Barbell_Bench_Press_-_Medium_Grip",
                    index: 0,
                    sets: [
                        SetEntry(index: 1, weightKg: 60, reps: 10,
                                 completed: true, isWarmup: true),
                        SetEntry(index: 2, weightKg: 100, reps: 5,
                                 rpe: 8.0, completed: true),
                        SetEntry(index: 3, weightKg: 100, reps: 5,
                                 rpe: 8.5, note: "felt heavy",
                                 completed: true),
                    ],
                    note: "narrow grip variant",
                    restSeconds: 120
                ),
                WorkoutExerciseEntry(
                    exerciseID: "Dumbbell_Shoulder_Press",
                    index: 1,
                    sets: [
                        SetEntry(index: 1, weightKg: 25, reps: 10, completed: true),
                    ]
                ),
            ],
            note: "good day",
            perceivedEffort: 4
        )
    }

    func test_upsertWorkoutSession_roundTrips_allFields() {
        let original = makeSession()
        repo.upsertWorkoutSession(original)
        let loaded = repo.loadWorkoutSessions()
        XCTAssertEqual(loaded.count, 1)
        let restored = try? XCTUnwrap(loaded.first)
        XCTAssertEqual(restored?.id, original.id)
        XCTAssertEqual(restored?.name, original.name)
        XCTAssertEqual(restored?.routineID, original.routineID)
        XCTAssertEqual(restored?.note, original.note)
        XCTAssertEqual(restored?.perceivedEffort, original.perceivedEffort)
        XCTAssertEqual(restored?.exercises.count, 2)
        XCTAssertEqual(restored?.exercises.first?.sets.count, 3)
        XCTAssertEqual(restored?.exercises.first?.sets[2].note, "felt heavy")
        XCTAssertEqual(restored?.exercises.first?.sets[2].rpe, 8.5)
    }

    func test_upsertWorkoutSession_isIdempotent() {
        let session = makeSession()
        repo.upsertWorkoutSession(session)
        repo.upsertWorkoutSession(session)
        XCTAssertEqual(repo.loadWorkoutSessions().count, 1,
                       "Re-saving the same id must not duplicate the row")
    }

    func test_upsertWorkoutSession_updatesExistingRow() {
        var session = makeSession()
        repo.upsertWorkoutSession(session)
        session.note = "edited note"
        repo.upsertWorkoutSession(session)

        let loaded = repo.loadWorkoutSessions()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.note, "edited note")
    }

    func test_deleteWorkoutSession_removesRow() {
        let session = makeSession()
        repo.upsertWorkoutSession(session)
        repo.deleteWorkoutSession(id: session.id)
        XCTAssertTrue(repo.loadWorkoutSessions().isEmpty)
    }

    func test_loadActiveWorkoutSession_returnsOnlyInProgress() {
        let finished = makeSession()  // already has a finishedAt
        let active = WorkoutSession(
            name: "Active",
            startedAt: Date(),
            finishedAt: nil,
            exercises: []
        )
        repo.upsertWorkoutSession(finished)
        repo.upsertWorkoutSession(active)

        let resolved = repo.loadActiveWorkoutSession()
        XCTAssertEqual(resolved?.id, active.id)
        XCTAssertNil(resolved?.finishedAt)
    }

    func test_loadActiveWorkoutSession_isNilWhenNoneActive() {
        repo.upsertWorkoutSession(makeSession())  // has finishedAt
        XCTAssertNil(repo.loadActiveWorkoutSession())
    }

    func test_loadWorkoutSessions_isSortedByStartedAt_desc() {
        let earlier = WorkoutSession(
            startedAt: Date(timeIntervalSince1970: 1),
            finishedAt: Date(timeIntervalSince1970: 100),
            exercises: []
        )
        let later = WorkoutSession(
            startedAt: Date(timeIntervalSince1970: 100_000),
            finishedAt: Date(timeIntervalSince1970: 100_100),
            exercises: []
        )
        repo.upsertWorkoutSession(earlier)
        repo.upsertWorkoutSession(later)

        let loaded = repo.loadWorkoutSessions()
        XCTAssertEqual(loaded.map(\.id), [later.id, earlier.id])
    }

    func test_loadWorkoutRecapWeek_undecodableRow_skipsOnlyThatRow() throws {
        let session = makeSession()
        repo.upsertWorkoutSession(session)
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(StoredWorkoutSession(
            id: UUID(), name: nil, routineID: nil, programID: nil,
            startedAt: session.startedAt.addingTimeInterval(60), finishedAt: nil,
            note: nil, perceivedEffort: nil, exercisesData: Data("not json".utf8),
            totalVolumeKg: 0, completedSetCount: 0
        ))
        try context.save()

        let week = session.startedAt.addingTimeInterval(-3600)..<session.startedAt.addingTimeInterval(3600)
        let loaded = try repo.loadWorkoutRecapWeek(in: week)
        XCTAssertEqual(loaded.map(\.id), [session.id])
    }

    func test_loadWorkoutSessionPage_undecodableRowInAFullPage_stillReachesTheLimit() throws {
        let first = makeSession()
        repo.upsertWorkoutSession(first)
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(StoredWorkoutSession(
            id: UUID(), name: nil, routineID: nil, programID: nil,
            startedAt: first.startedAt.addingTimeInterval(60), finishedAt: first.startedAt.addingTimeInterval(120),
            note: nil, perceivedEffort: nil, exercisesData: Data("not json".utf8),
            totalVolumeKg: 0, completedSetCount: 0
        ))
        try context.save()

        let page = repo.loadWorkoutSessionPage(limit: 2)
        XCTAssertEqual(page.sessions.map(\.id), [first.id])
        XCTAssertTrue(page.reachedLimit, "Older workouts may exist past a full page")
        XCTAssertFalse(repo.loadWorkoutSessionPage(limit: 3).reachedLimit)
    }

    // MARK: - Sessions touching exercises

    private func finishedSession(_ exerciseID: String, finished: Bool = true) -> WorkoutSession {
        WorkoutSession(
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            finishedAt: finished ? Date(timeIntervalSince1970: 1_700_003_600) : nil,
            exercises: [WorkoutExerciseEntry(exerciseID: exerciseID, index: 0, sets: [
                SetEntry(index: 1, weightKg: 100, reps: 5, completed: true),
            ])]
        )
    }

    func test_loadFinishedWorkoutSessionsTouching_returnsOnlyFinishedSessionsLoggingThem() {
        let squat = finishedSession("Barbell_Squat")
        repo.upsertWorkoutSession(squat)
        repo.upsertWorkoutSession(finishedSession("Barbell_Bench_Press_-_Medium_Grip"))
        repo.upsertWorkoutSession(finishedSession("Barbell_Squat", finished: false))

        let loaded = repo.loadFinishedWorkoutSessions(touching: ["Barbell_Squat"])

        XCTAssertEqual(loaded.map(\.id), [squat.id])
    }

    /// JSONEncoder escapes "/" — the byte screen must match the stored form.
    func test_loadFinishedWorkoutSessionsTouching_idWithSlash_isFound() {
        let session = finishedSession("3/4_Sit-Up")
        repo.upsertWorkoutSession(session)

        XCTAssertEqual(repo.loadFinishedWorkoutSessions(touching: ["3/4_Sit-Up"]).map(\.id), [session.id])
    }

    // MARK: - Rows CloudKit duplicated

    func test_workoutSessionCount_twinRowsAndActiveSession_countsFinishedOnce() throws {
        let finished = makeSession()
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(try StoredWorkoutSession.make(from: finished))
        context.insert(try StoredWorkoutSession.make(from: finished))
        try context.save()
        repo.upsertWorkoutSession(WorkoutSession(name: "Active", startedAt: Date(), finishedAt: nil, exercises: []))

        XCTAssertEqual(repo.workoutSessionCount(), 1)
    }

    func test_upsertWorkoutSession_withDuplicateStoredRows_updatesEveryRowAndLoadsOne() throws {
        var session = makeSession()
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(try StoredWorkoutSession.make(from: session))
        context.insert(try StoredWorkoutSession.make(from: session))
        try context.save()

        session.name = "Renamed"
        repo.upsertWorkoutSession(session)

        let rows = try context.fetch(FetchDescriptor<StoredWorkoutSession>())
        XCTAssertEqual(rows.map(\.name), ["Renamed", "Renamed"])
        XCTAssertEqual(repo.loadWorkoutSessions().map(\.id), [session.id])
        XCTAssertEqual(repo.loadAllWorkoutSessions().map(\.id), [session.id])
    }

    func test_upsertRoutine_withDuplicateStoredRows_updatesEveryRowAndLoadsOne() throws {
        var routine = Routine(name: "Legs")
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(try StoredRoutine.make(from: routine))
        context.insert(try StoredRoutine.make(from: routine))
        try context.save()

        routine.name = "Leg day"
        repo.upsertRoutine(routine)

        let rows = try context.fetch(FetchDescriptor<StoredRoutine>())
        XCTAssertEqual(rows.map(\.name), ["Leg day", "Leg day"])
        XCTAssertEqual(repo.loadRoutines().map(\.id), [routine.id])
    }

    func test_upsertCustomExercise_withDuplicateStoredRows_updatesEveryRowAndLoadsOne() throws {
        var exercise = CustomExercise(
            name: "Reverse Pec Deck", primaryMuscles: ["shoulders"], secondaryMuscles: [],
            equipment: "machine", instructions: []
        )
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(try StoredCustomExercise.make(from: exercise))
        context.insert(try StoredCustomExercise.make(from: exercise))
        try context.save()

        exercise.name = "Rear Delt Fly"
        repo.upsertCustomExercise(exercise)

        let rows = try context.fetch(FetchDescriptor<StoredCustomExercise>())
        XCTAssertEqual(rows.map(\.name), ["Rear Delt Fly", "Rear Delt Fly"])
        XCTAssertEqual(repo.loadCustomExercises().map(\.id), [exercise.id])
    }

    // MARK: - Custom exercise round-trip

    func test_customExercise_roundTrips() {
        let original = CustomExercise(
            name: "Reverse Pec Deck",
            primaryMuscles: ["shoulders"],
            secondaryMuscles: ["traps"],
            equipment: "machine",
            instructions: ["sit", "squeeze", "return"]
        )
        repo.upsertCustomExercise(original)
        let loaded = repo.loadCustomExercises()
        XCTAssertEqual(loaded.count, 1)
        let restored = loaded.first
        XCTAssertEqual(restored?.id, original.id)
        XCTAssertEqual(restored?.name, original.name)
        XCTAssertEqual(restored?.primaryMuscles, ["shoulders"])
        XCTAssertEqual(restored?.instructions, ["sit", "squeeze", "return"])
    }

    func test_customExercise_upsertIsIdempotent() {
        let exercise = CustomExercise(name: "Test")
        repo.upsertCustomExercise(exercise)
        repo.upsertCustomExercise(exercise)
        XCTAssertEqual(repo.loadCustomExercises().count, 1)
    }

    func test_customExercise_deleteRemovesRow() {
        let exercise = CustomExercise(name: "Test")
        repo.upsertCustomExercise(exercise)
        repo.deleteCustomExercise(id: exercise.id)
        XCTAssertTrue(repo.loadCustomExercises().isEmpty)
    }

    // MARK: - Routine round-trip

    func test_routine_roundTrips() {
        let original = Routine(
            name: "Upper A",
            subtitle: "Strength",
            exercises: [
                RoutineExercise(exerciseID: "Barbell_Bench_Press_-_Medium_Grip",
                                index: 0, targetSets: 5, targetReps: 5,
                                targetRPE: 8.0, restSeconds: 180),
                RoutineExercise(exerciseID: "Pullups",
                                index: 1, targetSets: 4, targetReps: 8),
            ],
            defaultRestSeconds: 120
        )
        repo.upsertRoutine(original)
        let loaded = repo.loadRoutines()
        XCTAssertEqual(loaded.count, 1)
        let restored = loaded.first
        XCTAssertEqual(restored?.name, "Upper A")
        XCTAssertEqual(restored?.subtitle, "Strength")
        XCTAssertEqual(restored?.exercises.count, 2)
        XCTAssertEqual(restored?.exercises.first?.targetSets, 5)
        XCTAssertEqual(restored?.exercises.first?.restSeconds, 180)
        XCTAssertEqual(restored?.defaultRestSeconds, 120)
    }

    func test_routines_sortedByUpdatedAt_desc() {
        let earlier = Routine(name: "Old",
                              updatedAt: Date(timeIntervalSince1970: 1))
        let later = Routine(name: "New",
                            updatedAt: Date(timeIntervalSince1970: 100_000))
        repo.upsertRoutine(earlier)
        repo.upsertRoutine(later)
        XCTAssertEqual(repo.loadRoutines().map(\.name), ["New", "Old"])
    }

    /// Once the user drags a routine, their order outranks recency —
    /// otherwise editing a routine silently promotes it to the top.
    func test_routines_sortIndexOutranksUpdatedAt() {
        let pinned = Routine(name: "Pinned",
                             updatedAt: Date(timeIntervalSince1970: 1),
                             sortIndex: 0)
        let recent = Routine(name: "Recent",
                             updatedAt: Date(timeIntervalSince1970: 100_000),
                             sortIndex: 1)
        repo.upsertRoutine(recent)
        repo.upsertRoutine(pinned)
        XCTAssertEqual(repo.loadRoutines().map(\.name), ["Pinned", "Recent"])
    }

    func test_routine_sortIndex_roundTrips() {
        repo.upsertRoutine(Routine(name: "Third", sortIndex: 3))
        XCTAssertEqual(repo.loadRoutines().first?.sortIndex, 3)
    }

    /// A routine written before routines were orderable has no key at
    /// all; it has to land at the front rather than vanish or crash.
    func test_routine_withoutSortIndex_storesAsZero() {
        repo.upsertRoutine(Routine(name: "Legacy"))
        XCTAssertEqual(repo.loadRoutines().first?.sortIndex, 0)
    }

    // MARK: - Personal record round-trip

    func test_personalRecord_roundTrips() {
        let original = PersonalRecord(
            exerciseID: "Barbell_Bench_Press_-_Medium_Grip",
            bestEstimatedOneRepMaxKg: 140,
            bestEstimatedOneRepMaxAt: Date(timeIntervalSince1970: 1_000),
            bestAbsoluteWeightKg: 135,
            bestAbsoluteWeightAt: Date(timeIntervalSince1970: 1_000),
            bestSessionVolumeKg: 5400,
            bestSessionVolumeAt: Date(timeIntervalSince1970: 1_000)
        )
        repo.upsertPersonalRecord(original)
        let loaded = repo.loadPersonalRecords()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.exerciseID, "Barbell_Bench_Press_-_Medium_Grip")
        XCTAssertEqual(loaded.first?.bestEstimatedOneRepMaxKg, 140)
        XCTAssertEqual(loaded.first?.bestSessionVolumeKg, 5400)
    }

    func test_personalRecord_upsertReplaces_byExerciseID() {
        let initial = PersonalRecord(
            exerciseID: "Squat",
            bestEstimatedOneRepMaxKg: 100
        )
        let updated = PersonalRecord(
            exerciseID: "Squat",
            bestEstimatedOneRepMaxKg: 150
        )
        repo.upsertPersonalRecord(initial)
        repo.upsertPersonalRecord(updated)
        let loaded = repo.loadPersonalRecords()
        XCTAssertEqual(loaded.count, 1,
                       "PR upsert by exerciseID must not create duplicates")
        XCTAssertEqual(loaded.first?.bestEstimatedOneRepMaxKg, 150)
    }

    func test_personalRecordMerge_keepsEachBestWithItsDate() {
        let early = Date(timeIntervalSince1970: 1_000)
        let late = Date(timeIntervalSince1970: 2_000)
        let phone = PersonalRecord(
            exerciseID: "Squat",
            bestEstimatedOneRepMaxKg: 120, bestEstimatedOneRepMaxAt: early,
            bestAbsoluteWeightKg: 100, bestAbsoluteWeightAt: early
        )
        let ipad = PersonalRecord(
            exerciseID: "Squat",
            bestEstimatedOneRepMaxKg: 110, bestEstimatedOneRepMaxAt: late,
            bestAbsoluteWeightKg: 105, bestAbsoluteWeightAt: late,
            bestSessionVolumeKg: 2000, bestSessionVolumeAt: late
        )
        let merged = phone.merged(with: ipad)
        XCTAssertEqual(merged.bestEstimatedOneRepMaxKg, 120)
        XCTAssertEqual(merged.bestEstimatedOneRepMaxAt, early)
        XCTAssertEqual(merged.bestAbsoluteWeightKg, 105)
        XCTAssertEqual(merged.bestAbsoluteWeightAt, late)
        XCTAssertEqual(merged.bestSessionVolumeKg, 2000)
        XCTAssertNil(merged.bestRepsBodyweight)
    }

    func test_loadPersonalRecords_mergesDuplicateSyncedRows() throws {
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(StoredPersonalRecord(exerciseID: "Squat", bestEstimatedOneRepMaxKg: 120, bestAbsoluteWeightKg: 100))
        context.insert(StoredPersonalRecord(exerciseID: "Squat", bestEstimatedOneRepMaxKg: 110, bestAbsoluteWeightKg: 105))
        context.insert(StoredPersonalRecord(exerciseID: "Bench", bestEstimatedOneRepMaxKg: 90, bestAbsoluteWeightKg: 80))
        try context.save()

        let loaded = repo.loadPersonalRecords()

        XCTAssertEqual(loaded.map(\.exerciseID), ["Bench", "Squat"])
        XCTAssertEqual(loaded.last?.bestEstimatedOneRepMaxKg, 120)
        XCTAssertEqual(loaded.last?.bestAbsoluteWeightKg, 105)
    }

    func test_deleteAll_reportsSuccessAndEmptiesTheStore() throws {
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(StoredPersonalRecord(exerciseID: "Squat", bestEstimatedOneRepMaxKg: 120))
        try context.save()

        XCTAssertTrue(repo.deleteAll())
        XCTAssertTrue(repo.loadPersonalRecords().isEmpty)
    }

    func test_duplicateSyncedPRRows_ingestMergesAndCollapsesRows() throws {
        let context = try XCTUnwrap(repo.contextForTesting)
        context.insert(StoredPersonalRecord(
            exerciseID: "Squat", bestEstimatedOneRepMaxKg: 120, bestAbsoluteWeightKg: 100
        ))
        context.insert(StoredPersonalRecord(
            exerciseID: "Squat", bestEstimatedOneRepMaxKg: 110, bestAbsoluteWeightKg: 105
        ))
        try context.save()
        let finishedAt = Date(timeIntervalSince1970: 1_700_003_600)
        let session = WorkoutSession(
            startedAt: finishedAt.addingTimeInterval(-3600),
            finishedAt: finishedAt,
            exercises: [
                WorkoutExerciseEntry(
                    exerciseID: "Squat",
                    index: 0,
                    sets: [SetEntry(index: 1, weightKg: 60, reps: 5, completed: true)]
                )
            ]
        )

        let detected = PRDetectionService.shared.ingest(session: session)

        XCTAssertTrue(detected.isEmpty, "A first volume is a baseline and no merged best was beaten")
        let loaded = repo.loadPersonalRecords()
        XCTAssertEqual(loaded.count, 1, "Upsert must collapse synced duplicate rows")
        XCTAssertEqual(loaded.first?.bestEstimatedOneRepMaxKg, 120)
        XCTAssertEqual(loaded.first?.bestAbsoluteWeightKg, 105)
        XCTAssertEqual(loaded.first?.bestSessionVolumeKg, 300)
    }

    // MARK: - Empty state

    func test_loadOnEmptyStore_returnsEmptyArrays() {
        XCTAssertTrue(repo.loadWorkoutSessions().isEmpty)
        XCTAssertTrue(repo.loadCustomExercises().isEmpty)
        XCTAssertTrue(repo.loadRoutines().isEmpty)
        XCTAssertTrue(repo.loadPersonalRecords().isEmpty)
    }

    // MARK: - Unchanged columns stay clean (C243)

    func test_routineUpdate_withUnchangedRoutine_leavesContextClean() throws {
        let context = try XCTUnwrap(repo.contextForTesting)
        let routine = Routine(name: "Push", exercises: [
            RoutineExercise(exerciseID: "Barbell_Bench_Press_-_Medium_Grip", index: 0,
                            targetSets: 5, targetReps: 5),
        ])
        let row = try StoredRoutine.make(from: routine)
        context.insert(row)
        try context.save()

        try row.update(from: routine)

        XCTAssertFalse(context.hasChanges,
                       "Re-saving an unchanged routine must not dirty CloudKit fields")
    }

    func test_workoutSessionUpdate_withUnchangedSession_leavesContextClean() throws {
        let context = try XCTUnwrap(repo.contextForTesting)
        let session = makeSession()
        let row = try StoredWorkoutSession.make(from: session)
        context.insert(row)
        try context.save()

        try row.update(from: session)

        XCTAssertFalse(context.hasChanges)
    }
}
