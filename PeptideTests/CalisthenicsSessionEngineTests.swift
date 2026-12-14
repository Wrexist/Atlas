import XCTest
@testable import Peptide

final class CalisthenicsSessionEngineTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func log(_ id: String, seconds: [Int], daysAgo: Int, pain: Bool = false) -> SkillLadderEngine.Log {
        let sets = seconds.enumerated().map { offset, value in
            SetEntry(index: offset + 1, weightKg: 0, reps: 0, completed: true,
                     measurement: .init(kind: .timed, seconds: Double(value)), pain: pain ? true : nil)
        }
        return .init(date: calendar.date(byAdding: .day, value: -daysAgo, to: now)!, exerciseID: id, sets: sets)
    }

    private func build(
        _ preferences: CalisthenicsPreferences,
        logs: [SkillLadderEngine.Log] = [],
        lighterDay: Bool = false,
        deload: Bool = false
    ) -> Routine {
        let statuses = CalisthenicsSessionEngine.statuses(preferences, logs: logs, now: now, calendar: calendar)
        return CalisthenicsSessionEngine.routine(
            statuses: statuses, logs: logs, lighterDay: lighterDay, deload: deload, now: now, calendar: calendar
        )
    }

    private func ids(_ routine: Routine) -> [String] {
        routine.exercises.sorted { $0.index < $1.index }.map(\.exerciseID)
    }

    // MARK: - Setup

    func test_preferences_goalsComeFirstAndCoreLast() {
        let preferences = CalisthenicsPreferences(goals: [.frontLever, .handstand])
        XCTAssertEqual(preferences.ladders.first, .handstand)
        XCTAssertEqual(preferences.ladders[1], .frontLever)
        XCTAssertEqual(preferences.ladders.last, .hollow)
    }

    func test_preferences_withGym_leavesTheLegLaddersOut() {
        let preferences = CalisthenicsPreferences(withGym: true)
        XCTAssertFalse(preferences.ladders.contains(.pistol))
        XCTAssertFalse(preferences.ladders.contains(.nordic))
    }

    func test_preferences_decodeWithoutTheField() throws {
        let encoded = try JSONEncoder().encode(TrainingPreferences())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "calisthenics")
        let data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNil(try JSONDecoder().decode(TrainingPreferences.self, from: data).calisthenics)
    }

    // MARK: - Session

    func test_session_skillsFirst_thenPairs_coreLast() {
        let routine = build(CalisthenicsPreferences(goals: [.handstand, .lSit]))
        let order = ids(routine)
        XCTAssertEqual(order.first, "Chest-To-Wall_Handstand")
        XCTAssertEqual(order[1], "Tuck_L-Sit")
        XCTAssertEqual(order.last, "Tuck_Hollow_Hold")
        XCTAssertEqual(routine.calisthenics, true)
    }

    func test_session_pairsPushAndPullAsSupersets() throws {
        let routine = build(CalisthenicsPreferences())
        let pull = try XCTUnwrap(routine.exercises.first { $0.exerciseID == "Pullups" })
        let dip = try XCTUnwrap(routine.exercises.first { $0.exerciseID == "Parallel_Bar_Dip" })
        XCTAssertNotNil(pull.supersetGroup)
        XCTAssertEqual(pull.supersetGroup, dip.supersetGroup)
    }

    func test_session_holdsCarrySeconds_repsCarryReps() throws {
        let routine = build(CalisthenicsPreferences(goals: [.frontLever]))
        let lever = try XCTUnwrap(routine.exercises.first { $0.exerciseID == "Tuck_Front_Lever" })
        XCTAssertEqual(lever.targetSeconds, 15)
        let pull = try XCTUnwrap(routine.exercises.first { $0.exerciseID == "Pullups" })
        XCTAssertNil(pull.targetSeconds)
        XCTAssertEqual(pull.targetReps, 8)
    }

    func test_straightArmHolds_stayWithinTheSessionBudget() throws {
        // A fresh step prescribes 8 × 3 s; a long step 3 × 15 s, capped at 60 s.
        let routine = build(CalisthenicsPreferences(goals: [.frontLever]))
        let lever = try XCTUnwrap(routine.exercises.first { $0.exerciseID == "Tuck_Front_Lever" })
        XCTAssertLessThanOrEqual(lever.targetSets * (lever.targetSeconds ?? 0), CalisthenicsSessionEngine.straightArmSecondsPerSession)
    }

    func test_lighterDay_dropsTheStraightArmSkillOnly() {
        let routine = build(CalisthenicsPreferences(goals: [.frontLever, .handstand]), lighterDay: true)
        XCTAssertFalse(ids(routine).contains("Tuck_Front_Lever"))
        XCTAssertTrue(ids(routine).contains("Chest-To-Wall_Handstand"))
        XCTAssertTrue(ids(routine).contains("Pullups"))
    }

    func test_leverTrainedYesterday_waitsADay() {
        let preferences = CalisthenicsPreferences(goals: [.frontLever])
        let yesterday = build(preferences, logs: [log("Tuck_Front_Lever", seconds: [10, 10, 10], daysAgo: 1)])
        XCTAssertFalse(ids(yesterday).contains("Tuck_Front_Lever"))
        let twoDaysAgo = build(preferences, logs: [log("Tuck_Front_Lever", seconds: [10, 10, 10], daysAgo: 2)])
        XCTAssertTrue(ids(twoDaysAgo).contains("Tuck_Front_Lever"))
    }

    func test_painInTwoSessions_pausesTheSkill() {
        let routine = build(CalisthenicsPreferences(goals: [.lSit]), logs: [
            log("Tuck_L-Sit", seconds: [20, 20], daysAgo: 2, pain: true),
            log("Tuck_L-Sit", seconds: [20, 20], daysAgo: 4, pain: true),
        ])
        XCTAssertFalse(ids(routine).contains("Tuck_L-Sit"))
    }

    func test_deload_keepsTheStepsWithFewerSets() throws {
        let normal = build(CalisthenicsPreferences())
        let light = build(CalisthenicsPreferences(), deload: true)
        XCTAssertEqual(ids(normal), ids(light))
        let pull = try XCTUnwrap(light.exercises.first { $0.exerciseID == "Pullups" })
        XCTAssertEqual(pull.targetSets, 2)
    }

    func test_logs_skipUnfinishedWorkouts() {
        let finished = WorkoutSession(startedAt: now, finishedAt: now, exercises: [WorkoutExerciseEntry(exerciseID: "Pullups", index: 0)])
        let open = WorkoutSession(startedAt: now, exercises: [WorkoutExerciseEntry(exerciseID: "Pushups", index: 0)])
        let logs = CalisthenicsSessionEngine.logs(from: [finished, open])
        XCTAssertEqual(logs.map(\.exerciseID), ["Pullups"])
    }

    func test_logs_sameExerciseTwiceInAWorkout_isOneAttempt() {
        let set = SetEntry(index: 1, weightKg: 0, reps: 8, completed: true)
        let session = WorkoutSession(startedAt: now, finishedAt: now, exercises: [
            WorkoutExerciseEntry(exerciseID: "Pullups", index: 0, sets: [set]),
            WorkoutExerciseEntry(exerciseID: "Pushups", index: 1, sets: [set]),
            WorkoutExerciseEntry(exerciseID: "Pullups", index: 2, sets: [set, set]),
        ])
        let logs = CalisthenicsSessionEngine.logs(from: [session])
        XCTAssertEqual(logs.map(\.exerciseID), ["Pullups", "Pushups"])
        XCTAssertEqual(logs.first?.sets.count, 3)
    }

    // MARK: - Unlocks

    private func unlocked(earlier: [SkillLadderEngine.Log], workout: [SkillLadderEngine.Log]) -> [CalisthenicsLadder.ID] {
        let preferences = CalisthenicsPreferences()
        let before = CalisthenicsSessionEngine.statuses(preferences, logs: earlier, now: now, calendar: calendar)
        let after = CalisthenicsSessionEngine.statuses(preferences, logs: earlier + workout, now: now, calendar: calendar)
        return CalisthenicsSessionEngine.unlocks(before: before, after: after, earlierLogs: earlier).map(\.ladder)
    }

    func test_unlocks_secondSessionAtTarget_unlocksTheLadder() {
        let result = unlocked(
            earlier: [log("Tuck_Hollow_Hold", seconds: [30, 30, 30], daysAgo: 3)],
            workout: [log("Tuck_Hollow_Hold", seconds: [30, 31, 30], daysAgo: 0)]
        )
        XCTAssertEqual(result, [.hollow])
    }

    func test_unlocks_workoutUnderTheTarget_unlocksNothing() {
        let result = unlocked(
            earlier: [log("Tuck_Hollow_Hold", seconds: [30, 30, 30], daysAgo: 3)],
            workout: [log("Tuck_Hollow_Hold", seconds: [30, 20, 20], daysAgo: 0)]
        )
        XCTAssertEqual(result, [])
    }

    func test_unlocks_stepUnlockedByAnEarlierWorkout_isNotNew() {
        let result = unlocked(
            earlier: [
                log("Tuck_Hollow_Hold", seconds: [30, 30, 30], daysAgo: 6),
                log("Tuck_Hollow_Hold", seconds: [30, 30, 30], daysAgo: 4),
            ],
            workout: [log("Hollow_Body_Hold", seconds: [10, 10, 10], daysAgo: 0)]
        )
        XCTAssertEqual(result, [])
    }

    func test_unlocks_stepRegainedAfterPain_isNotNew() {
        let result = unlocked(
            earlier: [log("Hollow_Body_Hold", seconds: [10, 10, 10], daysAgo: 4, pain: true)],
            workout: [log("Hollow_Body_Hold", seconds: [12, 12, 12], daysAgo: 0)]
        )
        XCTAssertEqual(result, [])
    }

    func test_unlocks_stepReachedAgainAfterAPainStepDown_isNotNew() {
        let result = unlocked(
            earlier: [
                log("Hollow_Body_Hold", seconds: [10, 10, 10], daysAgo: 8, pain: true),
                log("Tuck_Hollow_Hold", seconds: [30, 30, 30], daysAgo: 4),
            ],
            workout: [log("Tuck_Hollow_Hold", seconds: [30, 30, 30], daysAgo: 0)]
        )
        XCTAssertEqual(result, [])
    }
}
