import XCTest
@testable import Peptide

@MainActor
final class SkillLadderEngineTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        await ExerciseLibrary.shared.load()
    }

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: now)!
    }

    private func reps(_ values: [Int], weightKg: Double = 0) -> [SetEntry] {
        values.enumerated().map { SetEntry(index: $0.offset + 1, weightKg: weightKg, reps: $0.element, completed: true) }
    }

    private func holds(_ seconds: [Int]) -> [SetEntry] {
        seconds.enumerated().map { offset, value in
            SetEntry(index: offset + 1, weightKg: 0, reps: 0, completed: true,
                     measurement: .init(kind: .timed, seconds: Double(value)))
        }
    }

    /// `sets` with the set at `index` flagged "Hurt a joint".
    private func hurting(_ sets: [SetEntry], at index: Int = 0) -> [SetEntry] {
        var flagged = sets
        flagged[index].pain = true
        return flagged
    }

    private func log(_ id: String, _ sets: [SetEntry], daysAgo: Int) -> SkillLadderEngine.Log {
        .init(date: day(-daysAgo), exerciseID: id, sets: sets)
    }

    private func status(_ ladder: CalisthenicsLadder.ID, _ logs: [SkillLadderEngine.Log], startStep: Int? = nil) -> SkillLadderEngine.Status {
        SkillLadderEngine.status(of: .ladder(ladder), logs: logs, startStep: startStep, now: now, calendar: calendar)
    }

    // MARK: - Data

    func test_everyStep_isABundledExercise() {
        let library = ExerciseLibrary.shared
        for ladder in CalisthenicsLadder.all {
            XCTAssertFalse(ladder.steps.isEmpty, "\(ladder.id)")
            for step in ladder.steps {
                XCTAssertNotNil(library.lookup(id: step.exerciseID), "\(ladder.id): \(step.exerciseID)")
                XCTAssertGreaterThanOrEqual(step.target, SkillLadderEngine.floor, step.exerciseID)
            }
        }
    }

    func test_holds_areStaticExercises_andRepWorkIsNot() throws {
        for ladder in CalisthenicsLadder.all {
            for step in ladder.steps {
                let exercise = try XCTUnwrap(ExerciseLibrary.shared.lookup(id: step.exerciseID))
                XCTAssertEqual(exercise.force == .static, step.metric == .seconds, step.exerciseID)
            }
        }
    }

    func test_onlyTheLastStep_addsLoad() {
        for ladder in CalisthenicsLadder.all {
            for (index, step) in ladder.steps.enumerated() where step.addsLoad {
                XCTAssertEqual(index, ladder.steps.count - 1, "\(ladder.id)")
            }
        }
    }

    // MARK: - No history

    func test_noHistory_startsAtThePickedStepAtItsFullTarget() {
        let result = status(.pull, [], startStep: 1)
        XCTAssertEqual(result.step.exerciseID, "Pullups")
        XCTAssertEqual(result.prescription, .init(sets: 3, perSet: 8, metric: .reps))
        XCTAssertEqual(result.move, .hold)
    }

    func test_noHistory_clampsAStartStepOffTheLadder() {
        XCTAssertEqual(status(.nordic, [], startStep: 9).stepIndex, 1)
        XCTAssertEqual(status(.nordic, [], startStep: -2).stepIndex, 0)
    }

    // MARK: - Up

    func test_targetHitTwiceInARow_unlocksTheNextStepAsClusterSets() {
        let result = status(.push, [
            log("Pushups", reps([8, 8, 8]), daysAgo: 2),
            log("Pushups", reps([9, 8, 8]), daysAgo: 4),
        ])
        XCTAssertEqual(result.step.exerciseID, "Diamond_Push-Up")
        XCTAssertEqual(result.move, .advanced)
        // 3 × 8 of volume in sets of 3: 8 sets.
        XCTAssertEqual(result.prescription, .init(sets: 8, perSet: 3, metric: .reps))
    }

    func test_targetHitOnce_holdsTheStep() {
        let result = status(.push, [
            log("Pushups", reps([8, 8, 8]), daysAgo: 2),
            log("Pushups", reps([8, 7, 6]), daysAgo: 4),
        ])
        XCTAssertEqual(result.step.exerciseID, "Pushups")
        XCTAssertEqual(result.sessionsAtTarget, 1)
        XCTAssertEqual(result.move, .hold)
    }

    func test_straightArmStep_needsTwoWeeksBeforeItUnlocks() {
        let early = status(.frontLever, [
            log("Tuck_Front_Lever", holds([15, 15, 15]), daysAgo: 1),
            log("Tuck_Front_Lever", holds([15, 16, 15]), daysAgo: 4),
        ])
        XCTAssertEqual(early.step.exerciseID, "Tuck_Front_Lever")

        let later = status(.frontLever, [
            log("Tuck_Front_Lever", holds([15, 15, 15]), daysAgo: 1),
            log("Tuck_Front_Lever", holds([15, 16, 15]), daysAgo: 4),
            log("Tuck_Front_Lever", holds([8, 8, 8]), daysAgo: 15),
        ])
        XCTAssertEqual(later.step.exerciseID, "Advanced_Tuck_Front_Lever")
        // 45 s of holds in 3 s sets caps at 8 sets.
        XCTAssertEqual(later.prescription, .init(sets: 8, perSet: 3, metric: .seconds))
    }

    func test_loadedStep_neverUnlocksPastTheLadder() {
        let result = status(.pull, [
            log("Weighted_Pull_Ups", reps([8, 8, 8], weightKg: 10), daysAgo: 2),
            log("Weighted_Pull_Ups", reps([8, 8, 8], weightKg: 10), daysAgo: 4),
        ])
        XCTAssertEqual(result.stepIndex, 3)
        XCTAssertEqual(result.prescription, .init(sets: 3, perSet: 8, metric: .reps))
    }

    func test_loadedDips_countAsTheLoadedStep() {
        let result = status(.dip, [log("Parallel_Bar_Dip", reps([6, 6, 5], weightKg: 10), daysAgo: 2)])
        XCTAssertEqual(result.stepIndex, 3)
        let unloaded = status(.dip, [log("Parallel_Bar_Dip", reps([6, 6, 5]), daysAgo: 2)])
        XCTAssertEqual(unloaded.stepIndex, 2)
    }

    // MARK: - Growing within a step

    func test_withinAStep_eachSetGrowsByARepOrTwoSeconds() {
        let pushups = status(.push, [log("Diamond_Push-Up", reps([5, 5, 4, 4, 4]), daysAgo: 2)])
        XCTAssertEqual(pushups.prescription, .init(sets: 5, perSet: 5, metric: .reps))

        let lever = status(.frontLever, [log("Advanced_Tuck_Front_Lever", holds([6, 5, 5, 5, 5, 5, 5]), daysAgo: 2)])
        XCTAssertEqual(lever.prescription, .init(sets: 6, perSet: 7, metric: .seconds))
    }

    func test_withinAStep_neverAsksPastTheTarget() {
        let result = status(.hollow, [log("Hollow_Body_Hold", holds([30, 29, 30]), daysAgo: 2)])
        XCTAssertEqual(result.prescription, .init(sets: 3, perSet: 30, metric: .seconds))
    }

    // MARK: - Down

    func test_threeSessionsUnderTheFloor_stepDownQuietly() {
        let result = status(.frontLever, [
            log("Advanced_Tuck_Front_Lever", holds([2, 2, 1]), daysAgo: 2),
            log("Advanced_Tuck_Front_Lever", holds([2, 1, 1]), daysAgo: 5),
            log("Advanced_Tuck_Front_Lever", holds([2, 2, 2]), daysAgo: 8),
            log("Tuck_Front_Lever", holds([15, 15, 15]), daysAgo: 20),
        ])
        XCTAssertEqual(result.step.exerciseID, "Tuck_Front_Lever")
        XCTAssertEqual(result.move, .regressed)
        XCTAssertEqual(result.prescription.perSet, 15)
    }

    func test_twoBadSessions_keepTheStep() {
        let result = status(.frontLever, [
            log("Advanced_Tuck_Front_Lever", holds([2, 2, 1]), daysAgo: 2),
            log("Advanced_Tuck_Front_Lever", holds([2, 1, 1]), daysAgo: 5),
        ])
        XCTAssertEqual(result.step.exerciseID, "Advanced_Tuck_Front_Lever")
        XCTAssertEqual(result.prescription.perSet, SkillLadderEngine.floor)
    }

    func test_warmupsAndUncheckedSets_doNotCount() {
        var sets = reps([8, 8])
        sets.append(SetEntry(index: 3, weightKg: 0, reps: 8, completed: false))
        sets.append(SetEntry(index: 0, weightKg: 0, reps: 8, completed: true, isWarmup: true))
        let result = status(.pull, [
            log("Pullups", sets, daysAgo: 2),
            log("Pullups", sets, daysAgo: 4),
        ])
        XCTAssertEqual(result.step.exerciseID, "Pullups")
    }

    func test_skippedExerciseInAFinishedWorkout_isNoAttempt() {
        let skipped = [SetEntry(index: 1, weightKg: 0, reps: 8, completed: false)]
        let result = status(.frontLever, [
            log("Advanced_Tuck_Front_Lever", skipped, daysAgo: 1),
            log("Advanced_Tuck_Front_Lever", skipped, daysAgo: 3),
            log("Advanced_Tuck_Front_Lever", skipped, daysAgo: 5),
            log("Advanced_Tuck_Front_Lever", holds([6, 6, 6]), daysAgo: 7),
        ])
        XCTAssertEqual(result.step.exerciseID, "Advanced_Tuck_Front_Lever")
        XCTAssertEqual(result.move, .hold)
    }

    // MARK: - Pain

    func test_painInTheNewestSession_stepsDownWithSeventyPercentOfTheSets() {
        let result = status(.frontLever, [
            log("Advanced_Tuck_Front_Lever", hurting(holds([10, 10, 10]), at: 1), daysAgo: 2),
            log("Tuck_Front_Lever", holds([15, 15, 15]), daysAgo: 20),
        ])
        XCTAssertEqual(result.step.exerciseID, "Tuck_Front_Lever")
        XCTAssertEqual(result.move, .regressed)
        // 3 sets × 0.7 rounds to 2.
        XCTAssertEqual(result.prescription, .init(sets: 2, perSet: 15, metric: .seconds))
        XCTAssertFalse(result.paused)
    }

    func test_painOnTheFirstStep_staysThereWithFewerSets() {
        let result = status(.pull, [log("Negative_Pull-Up", hurting(reps([5, 5, 5])), daysAgo: 2)])
        XCTAssertEqual(result.stepIndex, 0)
        XCTAssertEqual(result.move, .hold)
        XCTAssertEqual(result.prescription, .init(sets: 2, perSet: 5, metric: .reps))
    }

    func test_painAtTheTarget_beatsTheUnlock() {
        let result = status(.push, [
            log("Pushups", hurting(reps([8, 8, 8])), daysAgo: 2),
            log("Pushups", reps([8, 8, 8]), daysAgo: 4),
        ])
        XCTAssertEqual(result.step.exerciseID, "Incline_Push-Up")
        XCTAssertEqual(result.move, .regressed)
    }

    func test_painInTheTwoNewestSessions_pausesTheSkill() {
        let result = status(.lSit, [
            log("Tuck_L-Sit", hurting(holds([20, 20, 20])), daysAgo: 2),
            log("One-Leg_L-Sit", hurting(holds([10, 10, 10])), daysAgo: 5),
        ])
        XCTAssertTrue(result.paused)
        XCTAssertEqual(result.step.exerciseID, "Tuck_L-Sit")
    }

    func test_painPause_endsAWeekAfterTheSessionThatHurt() {
        let result = status(.lSit, [
            log("Tuck_L-Sit", hurting(holds([20, 20, 20])), daysAgo: 8),
            log("One-Leg_L-Sit", hurting(holds([10, 10, 10])), daysAgo: 11),
        ])
        XCTAssertFalse(result.paused)
        XCTAssertEqual(result.step.exerciseID, "Tuck_L-Sit")
    }

    func test_painInAnOlderSessionOnly_changesNothing() {
        let result = status(.push, [
            log("Pushups", reps([8, 8, 7]), daysAgo: 2),
            log("Pushups", hurting(reps([8, 8, 8])), daysAgo: 4),
        ])
        XCTAssertEqual(result.step.exerciseID, "Pushups")
        XCTAssertEqual(result.move, .hold)
        XCTAssertFalse(result.paused)
    }

    func test_painOnAWarmup_doesNotCount() {
        var sets = reps([5, 5, 5])
        sets.append(SetEntry(index: 0, weightKg: 0, reps: 5, completed: true, isWarmup: true, pain: true))
        let result = status(.pull, [log("Pullups", sets, daysAgo: 2)])
        XCTAssertEqual(result.step.exerciseID, "Pullups")
        XCTAssertEqual(result.move, .hold)
    }

    func test_eased_neverDropsBelowOneSet() {
        let eased = SkillLadderEngine.eased(.init(sets: 1, perSet: 15, metric: .seconds))
        XCTAssertEqual(eased.sets, 1)
        XCTAssertEqual(SkillLadderEngine.eased(.init(sets: 8, perSet: 3, metric: .seconds)).sets, 6)
    }

    // MARK: - History

    private func history(_ ladder: CalisthenicsLadder.ID, _ logs: [SkillLadderEngine.Log]) -> [SkillLadderEngine.Point] {
        SkillLadderEngine.history(of: .ladder(ladder), logs: logs, since: day(-84))
    }

    func test_history_bestHoldPerSession_oldestFirstWithItsStep() {
        let points = history(.frontLever, [
            log("Advanced_Tuck_Front_Lever", holds([4, 6, 5]), daysAgo: 1),
            log("Tuck_Front_Lever", holds([12, 15, 14]), daysAgo: 5),
        ])
        XCTAssertEqual(points, [
            .init(date: day(-5), stepIndex: 0, best: 15),
            .init(date: day(-1), stepIndex: 1, best: 6),
        ])
    }

    func test_history_repStep_readsReps_andSkipsWarmups() {
        var sets = reps([6, 7])
        sets.append(SetEntry(index: 0, weightKg: 0, reps: 12, completed: true, isWarmup: true))
        let points = history(.pull, [log("Pullups", sets, daysAgo: 2)])
        XCTAssertEqual(points.map(\.best), [7])
    }

    func test_history_leavesOutOldSessionsSkipsAndOtherLadders() {
        let skipped = [SetEntry(index: 1, weightKg: 0, reps: 0, completed: false)]
        let points = history(.lSit, [
            log("Tuck_L-Sit", holds([20, 20, 20]), daysAgo: 100),
            log("Tuck_L-Sit", skipped, daysAgo: 3),
            log("Pullups", reps([8, 8, 8]), daysAgo: 2),
            log("Tuck_L-Sit", holds([22, 25, 20]), daysAgo: 1),
        ])
        XCTAssertEqual(points, [.init(date: day(-1), stepIndex: 0, best: 25)])
    }
}
