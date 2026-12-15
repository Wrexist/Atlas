import XCTest
@testable import Peptide

/// Timed holds in the live workout: a static exercise opens as a hold,
/// at the length last held, and a held set counts like any other.
@MainActor
final class WorkoutSessionHoldTests: XCTestCase {

    private var service: WorkoutSessionService!
    private var repo: SwiftDataRepository!

    override func setUp() async throws {
        try await super.setUp()
        repo = SwiftDataRepository.shared
        repo.configureForTesting()
        service = WorkoutSessionService.shared
        service.discardWorkout()
        UserDefaults.standard.removeObject(forKey: WorkoutSessionService.deloadDeclineKey)
        await ExerciseLibrary.shared.load()
    }

    override func tearDown() {
        service.discardWorkout()
        repo.deleteAll()
        super.tearDown()
    }

    private func tuckLever() -> Exercise {
        Exercise(
            id: "Tuck_Front_Lever",
            name: "Tuck Front Lever",
            force: .static, level: .intermediate, mechanic: .compound,
            equipment: "body only",
            primaryMuscles: ["lats"], secondaryMuscles: ["abdominals"],
            instructions: [],
            category: .strength, images: []
        )
    }

    func test_addExercise_holdWithoutHistory_seedsATwentySecondHold() {
        _ = service.startWorkout()
        service.addExercise(tuckLever())
        let set = service.activeSession?.exercises.first?.sets.first
        XCTAssertEqual(set?.isTimed, true)
        XCTAssertEqual(set?.heldSeconds, 20)
        XCTAssertEqual(set?.reps, 0)
    }

    func test_addExercise_hold_opensAtTheLastLoggedHold_andCountsAsASet() {
        _ = service.startWorkout()
        service.addExercise(tuckLever())
        guard let entryID = service.activeSession?.exercises.first?.id,
              var held = service.activeSession?.exercises.first?.sets.first
        else { return XCTFail("Missing hold") }
        held.measurement?.seconds = 14
        held.completed = true
        service.updateSet(held, inExerciseEntryID: entryID)
        XCTAssertEqual(service.activeSession?.completedSetCount, 1)
        XCTAssertEqual(service.activeSession?.totalVolumeKg, 0, "A hold moves no load")
        XCTAssertNotNil(service.finishWorkout())

        _ = service.startWorkout()
        service.addExercise(tuckLever())

        XCTAssertEqual(service.previousSessionSets(forExerciseID: "Tuck_Front_Lever").map(\.heldSeconds), [14])
        XCTAssertEqual(service.activeSession?.exercises.first?.sets.first?.heldSeconds, 14)
    }

    func test_addSet_toAHoldWithNoSets_seedsAHold() {
        _ = service.startWorkout()
        service.addExercise(tuckLever())
        guard let entry = service.activeSession?.exercises.first, let only = entry.sets.first
        else { return XCTFail("Missing hold") }
        service.removeSet(setID: only.id, fromExerciseEntryID: entry.id)

        service.addSet(toExerciseID: entry.id)

        let set = service.activeSession?.exercises.first?.sets.first
        XCTAssertEqual(set?.isTimed, true)
        XCTAssertEqual(set?.heldSeconds, 20)
    }

    func test_addSet_afterAHold_copiesItsSeconds() {
        _ = service.startWorkout()
        service.addExercise(tuckLever())
        guard let entryID = service.activeSession?.exercises.first?.id,
              var held = service.activeSession?.exercises.first?.sets.first
        else { return XCTFail("Missing hold") }
        held.measurement?.seconds = 12
        held.completed = true
        held.pain = true
        service.updateSet(held, inExerciseEntryID: entryID)

        service.addSet(toExerciseID: entryID)

        let next = service.activeSession?.exercises.first?.sets.last
        XCTAssertEqual(next?.heldSeconds, 12)
        XCTAssertNil(next?.pain, "A hurt joint belongs to the set it hurt on")
        XCTAssertEqual(next?.completed, false)
    }
}
