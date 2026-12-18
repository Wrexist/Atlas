import XCTest
@testable import Peptide

final class NowActionEngineTests: XCTestCase {

    private static let pushA = NowActionEngine.Routine(id: UUID(), name: "Push A")

    private func at(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

    /// A plain training day: reminders at their defaults, nothing logged.
    private func day(
        logged: Set<MealCategory> = [],
        checkedIn: Bool = false,
        weighedIn: Bool = false,
        trainingDay: Bool = true,
        trained: Bool = false,
        active: Bool = false,
        routine: NowActionEngine.Routine? = NowActionEngineTests.pushA,
        protein: Int? = nil,
        waterDone: Bool = true,
        doses: [NowActionEngine.Dose] = [],
        box: String? = nil
    ) -> NowActionEngine.Input {
        NowActionEngine.Input(
            checkedIn: checkedIn,
            weighedIn: weighedIn,
            loggedMeals: logged,
            mealMinutes: [.breakfast: at(8, 30), .lunch: at(12, 30), .dinner: at(19)],
            weighInMinute: at(7, 30),
            isTrainingDay: trainingDay,
            trainedToday: trained,
            workoutActive: active,
            workoutMinute: at(17),
            nextRoutine: routine,
            proteinRemainingG: protein,
            waterDone: waterDone,
            openDoses: doses,
            box: box
        )
    }

    private func kinds(_ input: NowActionEngine.Input, _ minute: Int) -> [NowActionEngine.Kind] {
        NowActionEngine.actions(input, minute: minute).map(\.kind)
    }

    // MARK: - Morning

    func test_earlyMorning_weighInThenCheckInThenBreakfast() {
        XCTAssertEqual(kinds(day(), at(7, 15)), [
            .weighIn(beforeBreakfast: true), .checkIn, .meal(.breakfast, box: nil, beforeDose: false),
        ])
    }

    func test_earlyMorning_weighInIsDue() {
        let first = NowActionEngine.actions(day(), minute: at(7, 15)).first
        XCTAssertEqual(first?.isDue, true)
    }

    func test_beforeTheMorning_firstActionIsNextWithItsTime() {
        let first = NowActionEngine.actions(day(), minute: at(5))[0]
        XCTAssertEqual(first.kind, .weighIn(beforeBreakfast: true))
        XCTAssertFalse(first.isDue)
        XCTAssertEqual(first.minute, at(7, 30))
    }

    func test_morningDose_breakfastComesFirstWithProtein() {
        let dose = NowActionEngine.Dose(name: "Elvanse", entryID: UUID(), minute: at(7))
        let input = day(checkedIn: true, weighedIn: true, doses: [dose])
        XCTAssertEqual(kinds(input, at(6, 45)).prefix(2), [
            .meal(.breakfast, box: nil, beforeDose: true),
            .dose(name: "Elvanse", entryID: dose.entryID),
        ])
    }

    func test_morningDose_weighInStillBeforeBreakfast() {
        let dose = NowActionEngine.Dose(name: "Elvanse", entryID: UUID(), minute: at(7))
        XCTAssertEqual(kinds(day(checkedIn: true, doses: [dose]), at(6, 45)).first, .weighIn(beforeBreakfast: true))
    }

    func test_weighInDropsAfterEleven() {
        let result = kinds(day(checkedIn: true), at(11, 30))
        XCTAssertFalse(result.contains(.weighIn(beforeBreakfast: true)))
        XCTAssertFalse(result.contains(.weighIn(beforeBreakfast: false)))
    }

    func test_checkInAfterNoon_waitsBehindTheDay() {
        let input = day(logged: [.breakfast], weighedIn: true, trainingDay: false)
        let actions = NowActionEngine.actions(input, minute: at(12, 15))
        XCTAssertEqual(actions.first?.kind, .meal(.lunch, box: nil, beforeDose: false))
        let checkIn = actions.first { $0.kind == .checkIn }
        XCTAssertEqual(checkIn?.isDue, false)
        XCTAssertNil(checkIn?.minute)
    }

    func test_lateWake_weighInAndBreakfastStayOpenPastTheirUsualHours() {
        var input = day()
        input.weighInMinute = at(11, 40)
        input.mealMinutes[.breakfast] = at(12, 25)
        let actions = NowActionEngine.actions(input, minute: at(12, 10))
        XCTAssertEqual(actions.map(\.kind), [
            .weighIn(beforeBreakfast: true), .checkIn, .meal(.breakfast, box: nil, beforeDose: false),
        ])
        XCTAssertEqual(actions[1].minute, at(11, 40))
        XCTAssertTrue(actions.allSatisfy(\.isDue))
    }

    func test_lateWake_checkInWaitsAnHourAfterItsTime() {
        var input = day(logged: [.breakfast], weighedIn: true, trainingDay: false)
        input.weighInMinute = at(11, 40)
        let checkIn = NowActionEngine.actions(input, minute: at(12, 50)).first { $0.kind == .checkIn }
        XCTAssertEqual(checkIn?.isDue, false)
        XCTAssertNil(checkIn?.minute)
    }

    // MARK: - Midday

    func test_lunchTime_logLunchWithTheBox() {
        let input = day(logged: [.breakfast], checkedIn: true, weighedIn: true, box: "Kycklinggryta")
        XCTAssertEqual(kinds(input, at(12, 10)).first, .meal(.lunch, box: "Kycklinggryta", beforeDose: false))
    }

    func test_lunchWithoutABox_suggestsTheFridgeItemGoingOff() {
        var input = day(logged: [.breakfast], checkedIn: true, weighedIn: true)
        input.useFirst = "Kycklingfilé"
        XCTAssertEqual(kinds(input, at(12, 10)).first, .meal(.lunch, box: nil, beforeDose: false, useFirst: "Kycklingfilé"))
    }

    func test_aPrepBoxOrBreakfast_leavesTheFridgeItemOut() {
        var input = day(logged: [.breakfast], checkedIn: true, weighedIn: true, box: "Kycklinggryta")
        input.useFirst = "Kycklingfilé"
        XCTAssertEqual(kinds(input, at(12, 10)).first, .meal(.lunch, box: "Kycklinggryta", beforeDose: false))
        var morning = day()
        morning.useFirst = "Mjölk"
        XCTAssertTrue(kinds(morning, at(7, 15)).contains(.meal(.breakfast, box: nil, beforeDose: false)))
    }

    func test_lunchMissedAtTwo_eatNowLeads() {
        let input = day(logged: [.breakfast], checkedIn: true, weighedIn: true, box: "Kycklinggryta")
        XCTAssertEqual(kinds(input, at(14)).first, .eatNow(box: "Kycklinggryta"))
    }

    func test_lunchMissedBeforeTwo_staysLogLunch() {
        let input = day(logged: [.breakfast], checkedIn: true, weighedIn: true)
        XCTAssertEqual(kinds(input, at(13, 59)).first, .meal(.lunch, box: nil, beforeDose: false))
    }

    func test_lunchWindowClosed_noEatNow() {
        let input = day(logged: [.breakfast], checkedIn: true, weighedIn: true, trainingDay: false)
        XCTAssertFalse(kinds(input, at(16)).contains(.eatNow(box: nil)))
    }

    // MARK: - Training

    func test_hourBeforeWorkout_startRoutine() {
        let input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true)
        XCTAssertEqual(kinds(input, at(16)).first, .workout(Self.pushA))
    }

    func test_workoutLater_isNextWithTime() {
        let input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true)
        let first = NowActionEngine.actions(input, minute: at(15))[0]
        XCTAssertEqual(first.kind, .workout(Self.pushA))
        XCTAssertFalse(first.isDue)
    }

    func test_noRoutine_plansAWorkout() {
        let input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, routine: nil)
        XCTAssertEqual(kinds(input, at(16, 30)).first, .workout(nil))
    }

    func test_noRoutine_withDayPlan_offersThePlan() {
        var input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, routine: nil)
        input.dayPlan = .lift(.quads, setsLeft: 6)
        XCTAssertEqual(kinds(input, at(16, 30)).first, .dayPlan(.lift(.quads, setsLeft: 6)))
    }

    func test_dayPlanInCut_doesNotAskForMoreSets() {
        let cut = NowActionEngine.Kind.dayPlan(.lift(.quads, setsLeft: 6, inCut: true))
        let usual = NowActionEngine.Kind.dayPlan(.lift(.quads, setsLeft: 6))
        XCTAssertEqual(cut.title, usual.title)
        XCTAssertEqual(cut.detail, NowActionEngine.Kind.dayPlan(.lift(.quads, setsLeft: 0)).detail,
                       "In a cut the lift reads as the most rested muscle, not as sets to catch up on")
        XCTAssertNotEqual(cut.detail, usual.detail)
    }

    func test_noRoutine_withEasyRunPlan_offersTheRun() {
        var input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, routine: nil)
        input.dayPlan = .easyRun(km: 8, paceSecondsPerKm: 345, unit: .metric)
        XCTAssertEqual(kinds(input, at(16, 30)).first, .dayPlan(.easyRun(km: 8, paceSecondsPerKm: 345, unit: .metric)))
    }

    func test_rotationRoutine_beatsTheDayPlan() {
        var input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true)
        input.dayPlan = .easyCardio(minutes: 30)
        XCTAssertEqual(kinds(input, at(16)).first, .workout(Self.pushA))
    }

    func test_lighterDay_beatsTheDayPlan() {
        var input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, routine: nil)
        input.dayPlan = .lift(.chest, setsLeft: 4)
        input.lighterDay = .lowEnergy
        XCTAssertEqual(kinds(input, at(16)).first, .workout(nil, lighter: .lowEnergy))
    }

    func test_restOrWalkRow_hasNoSeparateWhy() {
        XCTAssertFalse(NowActionEngine.Kind.workout(nil, lighter: .illnessRest([.restingHeartRate, .wristTemperature])).hasWhy,
                       "Tapping a rest or walk row already opens the Why")
        XCTAssertFalse(NowActionEngine.Kind.workout(Self.pushA, lighter: .illnessRest([.restingHeartRate])).hasWhy)
        XCTAssertTrue(NowActionEngine.Kind.workout(nil, lighter: .illness([.restingHeartRate, .wristTemperature])).hasWhy)
        XCTAssertTrue(NowActionEngine.Kind.workout(Self.pushA).hasWhy)
        XCTAssertFalse(NowActionEngine.Kind.workout(nil).hasWhy)
    }

    func test_restDay_noWorkout() {
        let input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, trainingDay: false)
        XCTAssertFalse(kinds(input, at(17)).contains(.workout(Self.pushA)))
    }

    func test_trainedToday_noWorkout() {
        let input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, trained: true)
        XCTAssertFalse(kinds(input, at(17)).contains(.workout(Self.pushA)))
    }

    func test_activeWorkout_resumeLeadsAndNoStart() {
        let input = day(logged: [.breakfast], checkedIn: true, weighedIn: true, active: true)
        let result = kinds(input, at(14, 30))
        XCTAssertEqual(result.first, .resumeWorkout)
        XCTAssertFalse(result.contains(.workout(Self.pushA)))
    }

    func test_sustainedHighStress_offersBreathingForHalfAnHour() {
        var input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, trainingDay: false)
        input.stressHighAt = at(15)
        XCTAssertTrue(kinds(input, at(15, 10)).contains(.breathe))
        XCTAssertFalse(kinds(input, at(15, 30)).contains(.breathe), "Gone once the reading is half an hour old")
        XCTAssertFalse(kinds(input, at(14, 50)).contains(.breathe), "Never before the reading")
    }

    func test_activeWorkout_noBreathingRow() {
        var input = day(logged: [.breakfast], checkedIn: true, weighedIn: true, active: true)
        input.stressHighAt = at(14)
        XCTAssertFalse(kinds(input, at(14, 10)).contains(.breathe))
    }

    func test_lighterDay_plansAShortWorkoutInsteadOfTheRoutine() {
        var input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true)
        input.lighterDay = .shortSleep
        XCTAssertEqual(kinds(input, at(16)).first, .workout(nil, lighter: .shortSleep))
    }

    func test_lighterDay_keepsTheWorkoutsTime() {
        var input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true)
        input.lighterDay = .lateShift
        let first = NowActionEngine.actions(input, minute: at(15))[0]
        XCTAssertEqual(first.minute, at(17))
        XCTAssertFalse(first.isDue)
    }

    func test_lighterDayOnRestDay_addsNoWorkout() {
        var input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, trainingDay: false)
        input.lighterDay = .lowEnergy
        XCTAssertFalse(kinds(input, at(17)).contains(.workout(nil, lighter: .lowEnergy)))
    }

    func test_paused_noWeighInRow() {
        var input = day(checkedIn: true)
        input.isPaused = true
        XCTAssertFalse(kinds(input, at(7, 30)).contains { if case .weighIn = $0 { return true } else { return false } })
    }

    // MARK: - Fasting

    func test_fast_holdsMealsBeforeItsTarget() {
        var input = day(checkedIn: true, weighedIn: true)
        input.fastWindow = 0..<at(12)
        let result = kinds(input, at(8))
        XCTAssertFalse(result.contains(.meal(.breakfast, box: nil, beforeDose: false)))
    }

    func test_fast_keepsMealsAfterItsTarget() {
        var input = day(logged: [.breakfast], checkedIn: true, weighedIn: true)
        input.fastWindow = 0..<at(12)
        XCTAssertTrue(kinds(input, at(12, 15)).contains(.meal(.lunch, box: nil, beforeDose: false)))
    }

    func test_fastStartedThisEvening_keepsTheMorningsMeals() {
        var input = day(checkedIn: true, weighedIn: true)
        input.fastWindow = at(20)..<(24 * 60)
        XCTAssertTrue(kinds(input, at(8)).contains(.meal(.breakfast, box: nil, beforeDose: false)))
    }

    func test_fastStartedAfterLunchTime_noEatNowAt14() {
        var input = day(logged: [.breakfast], checkedIn: true, weighedIn: true)
        input.fastWindow = at(13)..<(24 * 60)
        let result = kinds(input, at(14))
        XCTAssertFalse(result.contains(.eatNow(box: nil)))
        XCTAssertFalse(result.contains(.meal(.lunch, box: nil, beforeDose: false)))
    }

    func test_fastTargetPassed_mealPlannedInsideItComesBack() {
        var input = day(logged: [.breakfast], checkedIn: true, weighedIn: true)
        input.fastWindow = 0..<at(13)
        XCTAssertTrue(kinds(input, at(13, 5)).contains(.meal(.lunch, box: nil, beforeDose: false)))
    }

    func test_fastHoldingTheLeaveMinute_noEatBeforeLeaving() {
        var input = leaving(at: at(13, 30))
        input.fastWindow = 0..<at(15)
        XCTAssertFalse(kinds(input, at(13)).contains(.beforeLeaving(box: nil, leaveMinute: at(13, 30))))
    }

    func test_fastAllDay_holdsTheProteinRow() {
        var input = day(logged: [.breakfast, .lunch, .dinner], checkedIn: true, weighedIn: true, trainingDay: false, protein: 60)
        input.fastWindow = 0..<(24 * 60)
        XCTAssertFalse(kinds(input, at(20, 30)).contains { if case .protein = $0 { return true } else { return false } })
    }

    // MARK: - Before a long shift

    private func leaving(at leave: Int, logged: Set<MealCategory> = [], box: String? = nil) -> NowActionEngine.Input {
        var input = day(logged: logged, box: box)
        input.longShiftLeaveMinute = leave
        return input
    }

    func test_halfHourBeforeLeaving_eatBeforeYouLeaveIsDue() {
        let first = NowActionEngine.actions(leaving(at: at(7, 15)), minute: at(6, 45))[0]
        XCTAssertEqual(first.kind, .beforeLeaving(box: nil, leaveMinute: at(7, 15)))
        XCTAssertTrue(first.isDue)
    }

    func test_earlierThanThat_isNextAtHalfAnHourBefore() {
        let first = NowActionEngine.actions(leaving(at: at(7, 15)), minute: at(6, 15))[0]
        XCTAssertEqual(first.kind, .beforeLeaving(box: nil, leaveMinute: at(7, 15)))
        XCTAssertFalse(first.isDue)
        XCTAssertEqual(first.minute, at(6, 45))
    }

    func test_withABox_packYourBox() {
        let result = kinds(leaving(at: at(7, 15), box: "Chili"), at(6, 50))
        XCTAssertEqual(result.first, .beforeLeaving(box: "Chili", leaveMinute: at(7, 15)))
    }

    func test_afterLeaving_rowIsGone() {
        let result = kinds(leaving(at: at(7, 15), box: "Chili"), at(7, 15))
        XCTAssertFalse(result.contains(.beforeLeaving(box: "Chili", leaveMinute: at(7, 15))))
    }

    func test_lunchEatenBeforeAnAfternoonShift_noEatRow() {
        let result = kinds(leaving(at: at(13, 30), logged: [.lunch]), at(13))
        XCTAssertFalse(result.contains(.beforeLeaving(box: nil, leaveMinute: at(13, 30))))
    }

    func test_lunchEatenWithABox_stillPacksForWork() {
        let result = kinds(leaving(at: at(13, 30), logged: [.lunch], box: "Chili"), at(13))
        XCTAssertTrue(result.contains(.beforeLeaving(box: "Chili", leaveMinute: at(13, 30))))
    }

    func test_nightShift_dinnerEaten_noEatRow() {
        let result = kinds(leaving(at: at(21, 45), logged: [.breakfast, .lunch, .dinner]), at(21, 20))
        XCTAssertFalse(result.contains(.beforeLeaving(box: nil, leaveMinute: at(21, 45))))
    }

    func test_boxPacked_rowIsGoneButLunchStaysOpen() {
        var input = leaving(at: at(7, 15), box: "Chili")
        input.boxPacked = true
        let result = kinds(input, at(6, 50))
        XCTAssertFalse(result.contains(.beforeLeaving(box: "Chili", leaveMinute: at(7, 15))))
        XCTAssertFalse(input.loggedMeals.contains(.lunch))
    }

    func test_breakfastEatenBeforeAMorningShift_noEatRow() {
        let result = kinds(leaving(at: at(7, 15), logged: [.breakfast]), at(6, 50))
        XCTAssertFalse(result.contains(.beforeLeaving(box: nil, leaveMinute: at(7, 15))))
    }

    func test_breakfastEatenWithABox_stillPacks() {
        let result = kinds(leaving(at: at(7, 15), logged: [.breakfast], box: "Chili"), at(6, 50))
        XCTAssertEqual(result.first, .beforeLeaving(box: "Chili", leaveMinute: at(7, 15)))
    }

    func test_noLongShift_noRow() {
        let result = kinds(day(box: "Chili"), at(6, 50))
        XCTAssertFalse(result.contains { kind in
            if case .beforeLeaving = kind { return true }
            return false
        })
    }

    // MARK: - Evening

    func test_dinnerBeforeProtein() {
        let input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, trained: true, protein: 62)
        XCTAssertEqual(kinds(input, at(18, 45)).prefix(2), [
            .meal(.dinner, box: nil, beforeDose: false), .protein(grams: 62),
        ])
    }

    func test_lateEvening_proteinLeftIsDue() {
        let input = day(logged: [.breakfast, .lunch, .dinner], checkedIn: true, weighedIn: true, trained: true, protein: 62)
        let first = NowActionEngine.actions(input, minute: at(20, 30))[0]
        XCTAssertEqual(first.kind, .protein(grams: 62))
        XCTAssertTrue(first.isDue)
    }

    func test_proteinLeft_isSplitOverTheMealsStillOpen() {
        let twoLeft = day(logged: [.breakfast], checkedIn: true, weighedIn: true, trainingDay: false, protein: 81)
        let oneLeft = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, trained: true, protein: 81)

        XCTAssertTrue(kinds(twoLeft, at(12, 15)).contains(.protein(grams: 81, perMeal: 41)))
        XCTAssertTrue(kinds(oneLeft, at(17)).contains(.protein(grams: 81)), "one meal left needs no split")
    }

    func test_usualSnackTime_bringsTheProteinRowForward() {
        var input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, trainingDay: false, protein: 62)
        input.proteinMinute = at(15, 30)

        let first = NowActionEngine.actions(input, minute: at(15, 30))[0]

        XCTAssertEqual(first.kind, .protein(grams: 62))
        XCTAssertTrue(first.isDue)
    }

    func test_smallProteinGap_isLeftOut() {
        let input = day(logged: [.breakfast, .lunch, .dinner], checkedIn: true, weighedIn: true, trained: true, protein: 10)
        XCTAssertTrue(kinds(input, at(21)).isEmpty)
    }

    // MARK: - Protein after a workout

    private func hasProtein(_ input: NowActionEngine.Input, _ minute: Int) -> Bool {
        kinds(input, minute).contains {
            if case .protein = $0 { return true }
            return false
        }
    }

    func test_workoutFinishedAtSeven_proteinRowShowsBeforeNoon() {
        var input = day(checkedIn: true, weighedIn: true, trained: true, protein: 120)
        input.workoutEndedMinute = at(7)

        let first = NowActionEngine.actions(input, minute: at(7, 15))[0]

        XCTAssertEqual(first.kind, .protein(grams: 120, perMeal: 40, afterWorkout: true))
        XCTAssertTrue(first.isDue)
    }

    func test_noWorkout_proteinRowStillWaitsForNoon() {
        let input = day(checkedIn: true, weighedIn: true, trainingDay: false, protein: 120)

        XCTAssertFalse(hasProtein(input, at(7, 15)))
        let afternoon = NowActionEngine.actions(input, minute: at(12, 15)).first { $0.kind == .protein(grams: 120, perMeal: 60) }
        XCTAssertEqual(afternoon?.isDue, false)
    }

    func test_proteinTargetMet_afterWorkout_noRow() {
        var input = day(checkedIn: true, weighedIn: true, trained: true, protein: 0)
        input.workoutEndedMinute = at(7)

        XCTAssertFalse(hasProtein(input, at(7, 15)))
    }

    func test_afterWorkoutSpanEnds_proteinRowFallsBackToItsUsualTime() {
        var input = day(logged: [.breakfast], checkedIn: true, weighedIn: true, trained: true, protein: 80)
        input.workoutEndedMinute = at(7)

        XCTAssertFalse(hasProtein(input, at(10, 30)))
        let afternoon = NowActionEngine.actions(input, minute: at(12, 15)).first { $0.kind == .protein(grams: 80, perMeal: 40) }
        XCTAssertEqual(afternoon?.isDue, false)
    }

    func test_breakfastDueAfterWorkout_breakfastBeforeProtein() {
        var input = day(checkedIn: true, weighedIn: true, trained: true, protein: 120)
        input.workoutEndedMinute = at(8)

        XCTAssertEqual(kinds(input, at(8, 15)).prefix(2), [
            .meal(.breakfast, box: nil, beforeDose: false), .protein(grams: 120, perMeal: 40, afterWorkout: true),
        ])
    }

    func test_belowMinimumAfterWorkout_noEarlyRow() {
        var input = day(checkedIn: true, weighedIn: true, trained: true, protein: NowActionEngine.proteinMinimumG - 1)
        input.workoutEndedMinute = at(7)

        XCTAssertFalse(hasProtein(input, at(7, 15)))
    }

    func test_noProteinTargetAfterWorkout_noRow() {
        var input = day(checkedIn: true, weighedIn: true, trained: true, protein: nil)
        input.workoutEndedMinute = at(7)

        XCTAssertFalse(hasProtein(input, at(7, 15)))
    }

    func test_waterLast() {
        let input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, trained: true, protein: 40, waterDone: false)
        XCTAssertEqual(kinds(input, at(19)), [
            .meal(.dinner, box: nil, beforeDose: false), .protein(grams: 40), .water,
        ])
    }

    func test_eveningDose_shownAsDue() {
        let dose = NowActionEngine.Dose(name: "Magnesium", entryID: UUID(), minute: at(21))
        let input = day(logged: [.breakfast, .lunch, .dinner], checkedIn: true, weighedIn: true, trained: true, doses: [dose])
        XCTAssertEqual(kinds(input, at(20, 45)), [.dose(name: "Magnesium", entryID: dose.entryID)])
    }

    func test_morningDoseOpenAtTwoPM_dinnerLeadsAndDoseWaitsAtTheEnd() {
        let dose = NowActionEngine.Dose(name: "BPC-157", entryID: UUID(), minute: at(8))
        let input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, trainingDay: false, doses: [dose])

        let actions = NowActionEngine.actions(input, minute: at(14))

        XCTAssertEqual(actions.first?.kind, .meal(.dinner, box: nil, beforeDose: false))
        let doseAction = actions.first { $0.kind == .dose(name: "BPC-157", entryID: dose.entryID) }
        XCTAssertEqual(doseAction?.isDue, false)
        XCTAssertNil(doseAction?.minute)
    }

    func test_morningDoseWithinItsWindow_staysDue() {
        let dose = NowActionEngine.Dose(name: "BPC-157", entryID: UUID(), minute: at(8))
        let input = day(logged: [.breakfast], checkedIn: true, weighedIn: true, doses: [dose])

        let first = NowActionEngine.actions(input, minute: at(10, 30))[0]

        XCTAssertEqual(first.kind, .dose(name: "BPC-157", entryID: dose.entryID))
        XCTAssertTrue(first.isDue)
    }

    // MARK: - Shape

    func test_everythingDone_isEmpty() {
        let input = day(logged: [.breakfast, .lunch, .dinner], checkedIn: true, weighedIn: true, trained: true)
        XCTAssertTrue(kinds(input, at(21)).isEmpty)
    }

    func test_neverMoreThanThree() {
        let input = day(protein: 120, waterDone: false)
        XCTAssertEqual(NowActionEngine.actions(input, minute: at(12, 30)).count, NowActionEngine.maxActions)
    }

    func test_dueBeforeLater() {
        let actions = NowActionEngine.actions(day(), minute: at(7, 15))
        let firstLater = actions.firstIndex { !$0.isDue } ?? actions.endIndex
        XCTAssertTrue(actions[firstLater...].allSatisfy { !$0.isDue })
    }

    func test_lateLunchReminder_stillShowsInsideItsGrace() {
        var input = day(logged: [.breakfast], checkedIn: true, weighedIn: true, trainingDay: false)
        input.mealMinutes[.lunch] = at(16)
        XCTAssertEqual(kinds(input, at(15, 45)).first, .meal(.lunch, box: nil, beforeDose: false))
        XCTAssertEqual(kinds(input, at(16, 30)).first, .meal(.lunch, box: nil, beforeDose: false))
        XCTAssertEqual(kinds(input, at(17)).first, .meal(.dinner, box: nil, beforeDose: false))
    }

    func test_lateWeighInReminder_stillShows() {
        var input = day(checkedIn: true)
        input.weighInMinute = at(11, 30)
        XCTAssertEqual(kinds(input, at(11, 15)).first, .weighIn(beforeBreakfast: false))
    }

    func test_uncountedLunch_isNeverAskedFor() {
        var input = day(logged: [.breakfast], checkedIn: true, weighedIn: true, trainingDay: false)
        input.countedMeals = [.breakfast, .dinner]
        XCTAssertEqual(kinds(input, at(12, 15)).first, .meal(.dinner, box: nil, beforeDose: false))
        XCTAssertFalse(kinds(input, at(14)).contains(.eatNow(box: nil)))
    }

    func test_breakfastLogged_weighInIsNotBeforeBreakfast() {
        let input = day(logged: [.breakfast], checkedIn: true)
        XCTAssertEqual(kinds(input, at(7, 20)).first, .weighIn(beforeBreakfast: false))
        XCTAssertNil(NowActionEngine.Kind.weighIn(beforeBreakfast: false).detail)
    }

    func test_uncountedBreakfast_weighInKeepsItsOwnTime() {
        var input = day(checkedIn: true)
        input.countedMeals = [.lunch, .dinner]
        let first = NowActionEngine.actions(input, minute: at(7, 15))[0]
        XCTAssertEqual(first.kind, .weighIn(beforeBreakfast: false))
        XCTAssertEqual(first.minute, at(7, 30))
        XCTAssertFalse(kinds(input, at(8, 30)).contains(.meal(.breakfast, box: nil, beforeDose: false)))
    }

    // MARK: - Evening close

    private var doneDay: NowActionEngine.Input {
        day(logged: [.breakfast, .lunch, .dinner], checkedIn: true, weighedIn: true, trained: true)
    }

    func test_closeDay_showsAsNextFromEight_dueFromNine() {
        var input = doneDay
        input.needsClose = true
        XCTAssertTrue(kinds(input, at(19, 59)).isEmpty)
        let next = NowActionEngine.actions(input, minute: at(20, 15))[0]
        XCTAssertEqual(next.kind, .closeDay)
        XCTAssertFalse(next.isDue)
        XCTAssertEqual(next.minute, at(21))
        XCTAssertTrue(NowActionEngine.actions(input, minute: at(21))[0].isDue)
    }

    func test_closedDay_offersNoClose() {
        XCTAssertFalse(kinds(doneDay, at(21, 30)).contains(.closeDay))
    }

    func test_bedtime_comesDueHalfAnHourBefore() {
        var input = doneDay
        input.bedtimeMinute = at(23)
        XCTAssertTrue(kinds(input, at(21, 29)).isEmpty)
        XCTAssertEqual(NowActionEngine.actions(input, minute: at(21, 30))[0].isDue, false)
        let due = NowActionEngine.actions(input, minute: at(22, 30))[0]
        XCTAssertEqual(due.kind, .bedtime(minute: at(23)))
        XCTAssertTrue(due.isDue)
    }

    func test_bedtimeRow_leavesHalfAnHourAfterBed() {
        var input = doneDay
        input.bedtimeMinute = at(22)
        XCTAssertEqual(kinds(input, at(22, 29)), [.bedtime(minute: at(22))])
        XCTAssertTrue(kinds(input, at(22, 30)).isEmpty)
    }

    func test_lastNightsLateBedtime_showsJustAfterMidnight() {
        var input = doneDay
        input.loggedMeals = []
        input.bedtimeMinute = 30
        XCTAssertEqual(NowActionEngine.actions(input, minute: 10).first?.kind, .bedtime(minute: 30))
        XCTAssertFalse(kinds(input, 60).contains(.bedtime(minute: 30)))
    }

    func test_bedtimeAfterMidnight_stillComesDueBeforeTheDayEnds() {
        var input = doneDay
        input.bedtimeMinute = at(24, 30)
        let late = NowActionEngine.actions(input, minute: at(23, 30))[0]
        XCTAssertEqual(late.kind, .bedtime(minute: at(24, 30)))
        XCTAssertTrue(late.isDue)
        XCTAssertNil(late.minute)
    }

    // MARK: - Planned deload

    func test_deloadAhead_waitsRightBehindTheWorkout() {
        var input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true)
        input.deloadAheadWeek = 6
        XCTAssertEqual(kinds(input, at(16)), [
            .workout(Self.pushA), .deloadAhead(week: 6), .meal(.dinner, box: nil, beforeDose: false),
        ])
    }

    func test_deloadAhead_afterTraining_staysAsNextWithoutATime() {
        var input = doneDay
        input.deloadAheadWeek = 6
        let actions = NowActionEngine.actions(input, minute: at(21, 30))
        XCTAssertEqual(actions.map(\.kind), [.deloadAhead(week: 6)])
        XCTAssertFalse(actions[0].isDue)
        XCTAssertNil(actions[0].minute)
    }

    func test_noDeloadAhead_noRow() {
        let input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true)
        XCTAssertFalse(kinds(input, at(16)).contains(.deloadAhead(week: 6)))
    }

    // MARK: - Milestone review

    func test_milestone_dueFromTheWeighInMinute_behindWeighInAndCheckIn() {
        var input = day()
        input.milestoneDay = 28
        XCTAssertFalse(kinds(input, at(7, 15)).contains(.milestone(day: 28)))
        XCTAssertEqual(kinds(input, at(7, 30)), [
            .weighIn(beforeBreakfast: true), .checkIn, .milestone(day: 28),
        ])
    }

    func test_milestone_onADoneDay_isDueWithoutATime() {
        var input = doneDay
        input.milestoneDay = 28
        let actions = NowActionEngine.actions(input, minute: at(15))
        XCTAssertEqual(actions.map(\.kind), [.milestone(day: 28)])
        XCTAssertTrue(actions[0].isDue)
        XCTAssertNil(actions[0].minute)
    }

    func test_milestone_waitsBehindADueDose() {
        let dose = NowActionEngine.Dose(name: "Elvanse", entryID: UUID(), minute: at(14))
        var input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, trained: true, doses: [dose])
        input.milestoneDay = 28
        XCTAssertEqual(kinds(input, at(14)).prefix(2), [
            .dose(name: "Elvanse", entryID: dose.entryID), .milestone(day: 28),
        ])
    }

    func test_noMilestone_noRow() {
        XCTAssertTrue(kinds(doneDay, at(15)).isEmpty)
    }

    func test_plannedRoutine_isTheWorkoutShown() {
        let planned = NowActionEngine.Routine(id: UUID(), name: "Pull B", isPlanned: true)
        let input = day(logged: [.breakfast, .lunch], checkedIn: true, weighedIn: true, routine: planned)
        XCTAssertEqual(kinds(input, at(16)).first, .workout(planned))
    }

    func test_minuteOfDay_usesTheCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 14, minute: 5)) ?? Date()
        XCTAssertEqual(NowActionEngine.minuteOfDay(date, calendar: calendar), at(14, 5))
    }

    func test_closeDay_afterLateShift_comesOnlyOnceHome() {
        var input = doneDay
        input.needsClose = true
        input.closeFromMinute = at(22, 45)
        XCTAssertFalse(kinds(input, at(21, 30)).contains(.closeDay))
        XCTAssertFalse(kinds(input, at(22, 30)).contains(.closeDay))
        let close = NowActionEngine.actions(input, minute: at(22, 45))[0]
        XCTAssertEqual(close.kind, .closeDay)
        XCTAssertTrue(close.isDue)
    }
}
