import XCTest
@testable import Peptide

final class ProgressionEngineTests: XCTestCase {

    private func sets(_ pairs: [(Double, Int)], rpe: Double? = nil) -> [SetEntry] {
        pairs.enumerated().map { index, pair in
            SetEntry(index: index + 1, weightKg: pair.0, reps: pair.1, rpe: rpe, completed: true)
        }
    }

    // MARK: - Reps left

    func test_rpe_repsInReserveMapsToTenMinus() {
        XCTAssertEqual(ProgressionEngine.repsInReserveOptions.map(ProgressionEngine.rpe(repsInReserve:)), [10, 9, 8, 7])
        XCTAssertEqual(ProgressionEngine.rpe(repsInReserve: 5), 7)
    }

    func test_rir0_compoundAtTopOfRange_holdsLoad() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(100, 10), (100, 10)], rpe: ProgressionEngine.rpe(repsInReserve: 0)),
            repRange: 6...10, incrementKg: 2.5,
            grindRPE: ProgressionEngine.grindRPE(for: .compound)
        )
        XCTAssertEqual(suggestion?.reason, .repeatLoad)
    }

    func test_rir0_isolationAtTopOfRange_addsLoad() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(20, 12), (20, 12)], rpe: ProgressionEngine.rpe(repsInReserve: 0)),
            repRange: 8...12, incrementKg: 2.5,
            grindRPE: ProgressionEngine.grindRPE(for: .isolation)
        )
        XCTAssertEqual(suggestion, .init(weightKg: 22.5, reps: 8, reason: .addWeight))
    }

    // MARK: - Effort on a back-off set

    /// The effort chip rates only the last working set. Top sets at 100,
    /// then a lighter back-off rated 0 reps left.
    private func topSetsThenBackOff(backOffRPE: Double) -> [SetEntry] {
        var history = sets([(100, 10), (100, 10), (90, 10)])
        history[2].rpe = backOffRPE
        return history
    }

    func test_backOffLastSetAtRPE10_unratedTopSets_holdsLoad() {
        let suggestion = ProgressionEngine.suggestion(
            previous: topSetsThenBackOff(backOffRPE: ProgressionEngine.rpe(repsInReserve: 0)),
            repRange: 6...10, incrementKg: 2.5,
            grindRPE: ProgressionEngine.grindRPE(for: .compound)
        )
        XCTAssertEqual(suggestion, .init(weightKg: 100, reps: 10, reason: .repeatLoad))
    }

    func test_ratedTopSet_winsOverTheBackOffsRating() {
        var history = topSetsThenBackOff(backOffRPE: ProgressionEngine.rpe(repsInReserve: 0))
        history[1].rpe = 8
        let suggestion = ProgressionEngine.suggestion(
            previous: history, repRange: 6...10, incrementKg: 2.5,
            grindRPE: ProgressionEngine.grindRPE(for: .compound)
        )
        XCTAssertEqual(suggestion?.reason, .addWeight)
    }

    // MARK: - Two steps after "3+ left"

    func test_threePlusLeft_compoundAtTopOfRange_addsTwoSteps() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(100, 10), (100, 10)], rpe: ProgressionEngine.rpe(repsInReserve: 3)),
            repRange: 6...10, incrementKg: 2.5,
            grindRPE: ProgressionEngine.grindRPE(for: .compound),
            allowsDoubleStep: ProgressionEngine.allowsDoubleStep(for: .compound, adjustment: nil)
        )
        XCTAssertEqual(suggestion, .init(weightKg: 105, reps: 6, reason: .addWeight))
    }

    func test_threePlusLeft_onARackStep_addsTwoGridSteps() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(14.5, 10)], rpe: ProgressionEngine.rpe(repsInReserve: 3)),
            repRange: 6...10, incrementKg: 2.5, snapsToStep: true, allowsDoubleStep: true
        )
        XCTAssertEqual(suggestion?.weightKg, 17.5)
    }

    func test_threePlusLeft_isolation_addsOneStep() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(20, 12), (20, 12)], rpe: ProgressionEngine.rpe(repsInReserve: 3)),
            repRange: 8...12, incrementKg: 2.5,
            grindRPE: ProgressionEngine.grindRPE(for: .isolation),
            allowsDoubleStep: ProgressionEngine.allowsDoubleStep(for: .isolation, adjustment: nil)
        )
        XCTAssertEqual(suggestion, .init(weightKg: 22.5, reps: 8, reason: .addWeight))
    }

    // MARK: - Easy isolation sets

    private func easyIsolation(_ pairs: [(Double, Int)], rir: Int = 3) -> ProgressionEngine.Suggestion? {
        ProgressionEngine.suggestion(
            previous: sets(pairs, rpe: ProgressionEngine.rpe(repsInReserve: rir)),
            repRange: 8...12, incrementKg: 2.5,
            grindRPE: ProgressionEngine.grindRPE(for: .isolation),
            allowsRepJump: ProgressionEngine.allowsRepJump(for: .isolation, adjustment: nil)
        )
    }

    func test_threePlusLeft_isolationShortOfCeiling_addsTwoReps() {
        XCTAssertEqual(easyIsolation([(20, 9), (20, 9)]), .init(weightKg: 20, reps: 11, reason: .addTwoReps))
    }

    func test_threePlusLeft_isolationOneShortOfCeiling_stopsAtCeiling() {
        XCTAssertEqual(easyIsolation([(20, 11), (20, 11)]), .init(weightKg: 20, reps: 12, reason: .addRep))
    }

    func test_twoLeft_isolation_addsOneRep() {
        XCTAssertEqual(easyIsolation([(20, 9), (20, 9)], rir: 2), .init(weightKg: 20, reps: 10, reason: .addRep))
    }

    func test_threePlusLeft_isolationBelowFloor_buildsToFloor() {
        XCTAssertEqual(easyIsolation([(20, 5), (20, 5)]), .init(weightKg: 20, reps: 8, reason: .reachRange))
    }

    func test_repJump_onlyIsolation_andNeverOnALighterDay() {
        XCTAssertTrue(ProgressionEngine.allowsRepJump(for: .isolation, adjustment: nil))
        XCTAssertFalse(ProgressionEngine.allowsRepJump(for: .compound, adjustment: nil))
        XCTAssertFalse(ProgressionEngine.allowsRepJump(for: .isolation, adjustment: .deload))
        XCTAssertFalse(ProgressionEngine.allowsRepJump(for: .isolation, adjustment: .lowRecovery))
    }

    func test_doubleStep_neverOnADeloadOrLowRecoveryDay() {
        XCTAssertFalse(ProgressionEngine.allowsDoubleStep(for: .compound, adjustment: .deload))
        XCTAssertFalse(ProgressionEngine.allowsDoubleStep(for: .compound, adjustment: .lowRecovery))
        XCTAssertTrue(ProgressionEngine.allowsDoubleStep(for: .compound, adjustment: nil))
    }

    func test_twoLeft_compound_addsOneStep() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(100, 10)], rpe: ProgressionEngine.rpe(repsInReserve: 2)),
            repRange: 6...10, incrementKg: 2.5, allowsDoubleStep: true
        )
        XCTAssertEqual(suggestion?.weightKg, 102.5)
    }

    func test_threePlusLeftOnlyOnABackOff_addsOneStep() {
        let suggestion = ProgressionEngine.suggestion(
            previous: topSetsThenBackOff(backOffRPE: ProgressionEngine.rpe(repsInReserve: 3)),
            repRange: 6...10, incrementKg: 2.5, allowsDoubleStep: true
        )
        XCTAssertEqual(suggestion?.weightKg, 102.5, "An easy back-off says nothing about the top sets")
    }

    func test_threePlusLeft_shortOfTheCeiling_addsARepNotWeight() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(100, 8)], rpe: ProgressionEngine.rpe(repsInReserve: 3)),
            repRange: 6...10, incrementKg: 2.5, allowsDoubleStep: true
        )
        XCTAssertEqual(suggestion, .init(weightKg: 100, reps: 9, reason: .addRep))
    }

    // MARK: - Rule

    func test_everySetAtRangeCeiling_addsIncrementAndDropsToFloor() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(60, 10), (60, 10), (60, 10)]), repRange: 6...10, incrementKg: 2.5
        )
        XCTAssertEqual(suggestion, .init(weightKg: 62.5, reps: 6, reason: .addWeight))
    }

    func test_oneSetShortOfCeiling_holdsWeightAndAddsARepToTheWeakestSet() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(60, 10), (60, 9), (60, 8)]), repRange: 6...10, incrementKg: 2.5
        )
        XCTAssertEqual(suggestion, .init(weightKg: 60, reps: 9, reason: .addRep))
    }

    func test_weakestSetBelowRangeFloor_holdsWeightAndAimsForTheFloor() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(60, 6), (60, 3)]), repRange: 6...10, incrementKg: 2.5
        )
        XCTAssertEqual(suggestion, .init(weightKg: 60, reps: 6, reason: .reachRange))
    }

    func test_fixedRoutineTargetHit_addsWeightAtTheTarget() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(80, 8), (80, 8), (80, 9)]), repRange: 8...8, incrementKg: 2.5
        )
        XCTAssertEqual(suggestion, .init(weightKg: 82.5, reps: 8, reason: .addWeight))
    }

    func test_fixedRoutineTargetMissed_repeatsTheLoadAtTheTarget() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(80, 8), (80, 6)]), repRange: 8...8, incrementKg: 2.5
        )
        XCTAssertEqual(suggestion, .init(weightKg: 80, reps: 8, reason: .repeatLoad))
    }

    func test_ceilingReachedButNearFailure_doesNotAddWeight() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(100, 10), (100, 10)], rpe: 10), repRange: 6...10, incrementKg: 2.5
        )
        XCTAssertEqual(suggestion, .init(weightKg: 100, reps: 10, reason: .repeatLoad))
    }

    func test_onlyTheHeaviestSetsCount_backoffSetsDoNotHoldProgressionBack() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(100, 10), (100, 10), (80, 6)]), repRange: 6...10, incrementKg: 2.5
        )
        XCTAssertEqual(suggestion?.weightKg, 102.5)
    }

    func test_warmupsAndUncheckedSetsAreIgnored() {
        var history = sets([(60, 10), (60, 10)])
        history.append(SetEntry(index: 3, weightKg: 70, reps: 2, completed: false))
        history.append(SetEntry(index: 0, weightKg: 90, reps: 1, completed: true, isWarmup: true))
        let suggestion = ProgressionEngine.suggestion(previous: history, repRange: 6...10, incrementKg: 2.5)
        XCTAssertEqual(suggestion, .init(weightKg: 62.5, reps: 6, reason: .addWeight))
    }

    func test_bodyweight_progressesByReps() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(0, 12), (0, 10)]), repRange: 8...12, incrementKg: 0
        )
        XCTAssertEqual(suggestion, .init(weightKg: 0, reps: 11, reason: .addRep))
    }

    func test_bodyweight_atFixedTarget_holdsTheTarget() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(0, 10), (0, 10), (0, 10)]), repRange: 10...10, incrementKg: 0
        )
        XCTAssertEqual(suggestion, .init(weightKg: 0, reps: 10, reason: .repeatLoad))
    }

    func test_bodyweight_lastSetToFailure_holdsTheReps() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(0, 12), (0, 10)], rpe: 10), repRange: 8...12, incrementKg: 0
        )
        XCTAssertEqual(suggestion, .init(weightKg: 0, reps: 10, reason: .repeatLoad))
    }

    func test_weightedBodyweightLift_atFixedTarget_holdsTheTarget() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(20, 8), (20, 8)]), repRange: 8...8, incrementKg: 0
        )
        XCTAssertEqual(suggestion, .init(weightKg: 20, reps: 8, reason: .repeatLoad))
    }

    /// A weighted pull-up or dip is bodyweight kit with a belt: once every
    /// set reaches the range's top it gains a plate, not another rep.
    func test_weightedBodyweight_addsLoadAtTheTopOfTheRange() throws {
        let step = try XCTUnwrap(ProgressionEngine.incrementKg(for: .bodyweight, unit: .metric))
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(10, 10), (10, 10)]), repRange: 6...10, incrementKg: step
        )
        XCTAssertEqual(suggestion, .init(weightKg: 12.5, reps: 6, reason: .addWeight))
    }

    func test_unloadedBodyweight_stillProgressesByReps() throws {
        let step = try XCTUnwrap(ProgressionEngine.incrementKg(for: .bodyweight, unit: .metric))
        let suggestion = ProgressionEngine.suggestion(previous: sets([(0, 12), (0, 12)]), repRange: 8...12, incrementKg: step)
        XCTAssertEqual(suggestion, .init(weightKg: 0, reps: 13, reason: .addRep))
    }

    func test_noHistoryOrNoComparableLoad_hasNoSuggestion() {
        XCTAssertNil(ProgressionEngine.suggestion(previous: [], repRange: 6...10, incrementKg: 2.5))
        XCTAssertNil(ProgressionEngine.suggestion(previous: sets([(20, 10)]), repRange: 6...10, incrementKg: nil))
    }

    func test_timedSets_areNotTreatedAsReps() {
        var plank = SetEntry(index: 1, weightKg: 0, reps: 1, completed: true)
        plank.measurement = .init(kind: .timed, seconds: 60)
        XCTAssertNil(ProgressionEngine.suggestion(previous: [plank], repRange: 8...12, incrementKg: 0))
    }

    // MARK: - Inputs

    func test_repRange_prefersTheRoutineTarget() {
        XCTAssertEqual(ProgressionEngine.repRange(targetReps: 5, mechanic: .compound), 5...5)
        XCTAssertEqual(ProgressionEngine.repRange(targetReps: nil, mechanic: .compound), 6...10)
        XCTAssertEqual(ProgressionEngine.repRange(targetReps: nil, mechanic: .isolation), 8...12)
    }

    func test_imperialIncrement_isFivePoundsInKilograms() throws {
        let increment = try XCTUnwrap(ProgressionEngine.incrementKg(for: .barbell, unit: .imperial))
        XCTAssertEqual(MeasurementUnit.imperial.weightForDisplay(increment), 5, accuracy: 0.001)
        XCTAssertEqual(ProgressionEngine.incrementKg(for: .dumbbell, unit: .metric), 2)
        XCTAssertNil(ProgressionEngine.incrementKg(for: .band, unit: .metric))
    }

    func test_barbellIncrement_withPlates_isAPairOfTheLightestPlate() {
        XCTAssertEqual(ProgressionEngine.incrementKg(for: .barbell, unit: .metric, plates: [25, 20, 10, 5, 1.25]), 2.5)
        XCTAssertEqual(ProgressionEngine.incrementKg(for: .smith, unit: .metric, plates: [25, 20, 10, 5]), 10)
        XCTAssertEqual(ProgressionEngine.incrementKg(for: .trapBar, unit: .metric, plates: [20, 2.5]), 5)
    }

    func test_imperialBarbellIncrement_withPlates_convertsThePairToKilos() throws {
        let increment = try XCTUnwrap(ProgressionEngine.incrementKg(for: .ezBar, unit: .imperial, plates: [45, 10, 5]))
        XCTAssertEqual(MeasurementUnit.imperial.weightForDisplay(increment), 10, accuracy: 0.001)
    }

    func test_barbellIncrement_withNoPlates_fallsBackToTheStandardJump() {
        XCTAssertEqual(ProgressionEngine.incrementKg(for: .barbell, unit: .metric, plates: []), 2.5)
    }

    func test_nonBarIncrement_ignoresPlates() {
        XCTAssertEqual(ProgressionEngine.incrementKg(for: .machine, unit: .metric, plates: [25, 5]), 2.5)
        XCTAssertEqual(ProgressionEngine.incrementKg(for: .dumbbell, unit: .metric, plates: [25, 5]), 2)
        XCTAssertNil(ProgressionEngine.incrementKg(for: .medicineBall, unit: .metric, plates: [25, 5]))
    }

    func test_dumbbellAndStackIncrement_useTheUsersStep() throws {
        XCTAssertEqual(ProgressionEngine.incrementKg(for: .dumbbell, unit: .metric, loadStep: 2.5), 2.5)
        XCTAssertEqual(ProgressionEngine.incrementKg(for: .kettlebell, unit: .metric, loadStep: 1), 1)
        XCTAssertEqual(ProgressionEngine.incrementKg(for: .cable, unit: .metric, loadStep: 5), 5)
        let pounds = try XCTUnwrap(ProgressionEngine.incrementKg(for: .machine, unit: .imperial, loadStep: 10))
        XCTAssertEqual(MeasurementUnit.imperial.weightForDisplay(pounds), 10, accuracy: 0.001)
        XCTAssertEqual(ProgressionEngine.incrementKg(for: .barbell, unit: .metric, loadStep: 5), 2.5,
                       "A bar moves by its plates, not a rack step")
    }

    func test_addWeightOnARackStep_offTheGrid_landsOnTheNextStep() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(14.5, 12), (14.5, 12)]), repRange: 8...12, incrementKg: 2.5, snapsToStep: true
        )
        XCTAssertEqual(suggestion?.weightKg, 15)
    }

    func test_addWeightOnARackStep_onTheGrid_addsOneStep() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(12.5, 12), (12.5, 12)]), repRange: 8...12, incrementKg: 2.5, snapsToStep: true
        )
        XCTAssertEqual(suggestion?.weightKg, 15)
    }

    func test_addWeightOnAPoundRack_convertedLoad_addsOneStepNotZero() throws {
        let unit = MeasurementUnit.imperial
        let step = unit.kilograms(fromDisplayed: 5)
        let suggestion = try XCTUnwrap(ProgressionEngine.suggestion(
            previous: sets([(unit.kilograms(fromDisplayed: 50), 12)]), repRange: 8...12, incrementKg: step, snapsToStep: true
        ))
        XCTAssertEqual(unit.weightForDisplay(suggestion.weightKg), 55, accuracy: 0.001)
    }

    func test_addWeightOnABar_offTheStepGrid_addsTheStepWithoutSnapping() {
        let suggestion = ProgressionEngine.suggestion(
            previous: sets([(15, 10)]), repRange: 6...10, incrementKg: 10
        )
        XCTAssertEqual(suggestion?.weightKg, 25, "A 15 kg Smith bar loads 25, not the grid's 20")
    }

    // MARK: - Swapped start load

    func test_swappedLoad_barbellToDumbbell_isAHandsShareOnTheRackStep() {
        XCTAssertEqual(ProgressionEngine.swappedLoadKg(100, from: .barbell, to: .dumbbell, stepKg: 2), 40)
        XCTAssertEqual(ProgressionEngine.swappedLoadKg(85, from: .barbell, to: .dumbbell, stepKg: 2.5), 35)
    }

    func test_swappedLoad_dumbbellToBarbellOrMachine_scalesBack() {
        XCTAssertEqual(ProgressionEngine.swappedLoadKg(30, from: .dumbbell, to: .barbell, stepKg: 2.5), 75)
        XCTAssertEqual(ProgressionEngine.swappedLoadKg(100, from: .barbell, to: .machine, stepKg: 5), 80)
    }

    func test_swappedLoad_sameKit_keepsTheLoad() {
        XCTAssertEqual(ProgressionEngine.swappedLoadKg(61.3, from: .cable, to: .cable, stepKg: 2.5), 61.3)
    }

    func test_swappedLoad_withoutComparableLoad_isNil() {
        XCTAssertNil(ProgressionEngine.swappedLoadKg(100, from: .barbell, to: .band, stepKg: nil))
        XCTAssertNil(ProgressionEngine.swappedLoadKg(100, from: .barbell, to: .bodyweight, stepKg: 0))
        XCTAssertNil(ProgressionEngine.swappedLoadKg(0, from: .barbell, to: .dumbbell, stepKg: 2))
        XCTAssertNil(ProgressionEngine.swappedLoadKg(2, from: .barbell, to: .dumbbell, stepKg: 2.5),
                     "Less than half a step carries nothing over")
    }

    // MARK: - Apply

    func test_apply_fillsOnlyPendingWorkingSets() {
        let logged = SetEntry(index: 1, weightKg: 60, reps: 10, completed: true)
        let warmup = SetEntry(index: 0, weightKg: 20, reps: 10, isWarmup: true)
        let pending = SetEntry(index: 2, weightKg: 60, reps: 10)
        let suggestion = ProgressionEngine.Suggestion(weightKg: 62.5, reps: 6, reason: .addWeight)

        let applied = ProgressionEngine.apply(suggestion, to: [warmup, logged, pending])

        XCTAssertEqual(applied[0], warmup)
        XCTAssertEqual(applied[1], logged)
        XCTAssertEqual(applied[2].weightKg, 62.5)
        XCTAssertEqual(applied[2].reps, 6)
        XCTAssertTrue(ProgressionEngine.isPending(suggestion, in: [pending]))
        XCTAssertFalse(ProgressionEngine.isPending(suggestion, in: applied))
    }

    // MARK: - In-session tuning

    private func logged(_ weight: Double, _ reps: Int, rpe: Double? = nil) -> SetEntry {
        SetEntry(index: 1, weightKg: weight, reps: reps, rpe: rpe, completed: true)
    }

    func test_setTwoRepsShortOfTarget_dropsOneStep() {
        XCTAssertEqual(ProgressionEngine.nextSetLoad(after: logged(80, 6), targetReps: 8, incrementKg: 2.5), 77.5)
    }

    func test_setTwoRepsOverTargetAtManageableEffort_addsOneStep() {
        XCTAssertEqual(ProgressionEngine.nextSetLoad(after: logged(80, 10, rpe: 8), targetReps: 8, incrementKg: 2.5), 82.5)
    }

    func test_setOverTargetButAGrind_keepsTheLoad() {
        XCTAssertNil(ProgressionEngine.nextSetLoad(after: logged(80, 10, rpe: 10), targetReps: 8, incrementKg: 2.5))
    }

    func test_isolationSetOverTargetAtZeroLeft_addsOneStep() {
        XCTAssertEqual(ProgressionEngine.nextSetLoad(
            after: logged(20, 14, rpe: 10), targetReps: 12, incrementKg: 2.5,
            grindRPE: ProgressionEngine.grindRPE(for: .isolation)
        ), 22.5, "Isolation work is meant to end near failure")
        XCTAssertNil(ProgressionEngine.nextSetLoad(
            after: logged(80, 10, rpe: 10), targetReps: 8, incrementKg: 2.5,
            grindRPE: ProgressionEngine.grindRPE(for: .compound)
        ))
    }

    func test_setOneRepOffTarget_keepsTheLoad() {
        XCTAssertNil(ProgressionEngine.nextSetLoad(after: logged(80, 7), targetReps: 8, incrementKg: 2.5))
        XCTAssertNil(ProgressionEngine.nextSetLoad(after: logged(80, 9), targetReps: 8, incrementKg: 2.5))
    }

    func test_bodyweightSet_keepsTheLoad() {
        XCTAssertNil(ProgressionEngine.nextSetLoad(after: logged(0, 4), targetReps: 10, incrementKg: 0))
    }

    func test_offGridDumbbellSet_retunesOntoTheRackSteps() {
        XCTAssertEqual(ProgressionEngine.nextSetLoad(after: logged(14.5, 6), targetReps: 8, incrementKg: 2.5, snapsToStep: true), 12.5)
        XCTAssertEqual(ProgressionEngine.nextSetLoad(after: logged(14.5, 10, rpe: 8), targetReps: 8, incrementKg: 2.5, snapsToStep: true), 15)
    }

    func test_onGridDumbbellSet_retunesOneFullStep() {
        XCTAssertEqual(ProgressionEngine.nextSetLoad(after: logged(15, 6), targetReps: 8, incrementKg: 2.5, snapsToStep: true), 12.5)
        XCTAssertEqual(ProgressionEngine.nextSetLoad(after: logged(15, 10, rpe: 8), targetReps: 8, incrementKg: 2.5, snapsToStep: true), 17.5)
    }

    func test_retuned_movesOnlyPendingSetsStillAtTheOldLoad() {
        let done = SetEntry(index: 1, weightKg: 80, reps: 6, completed: true)
        let pending = SetEntry(index: 2, weightKg: 80, reps: 8, completed: false)
        let edited = SetEntry(index: 3, weightKg: 70, reps: 8, completed: false)
        let warmup = SetEntry(index: 0, weightKg: 80, reps: 5, completed: false, isWarmup: true)

        let result = ProgressionEngine.retuned([warmup, done, pending, edited], fromKg: 80, toKg: 77.5)

        XCTAssertEqual(result.map(\.weightKg), [80, 80, 77.5, 70])
    }
}
