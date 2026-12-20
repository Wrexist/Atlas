import XCTest
@testable import Peptide

final class NowInputEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    /// Today is December 1; last night was November 30.
    private var today: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 1)) ?? Date()
    }

    private var lastNight: Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 30)) ?? Date()
    }

    private func checklist(
        logged: Set<MealCategory> = [],
        trainingDay: Bool = true,
        trained: Bool = false,
        waterFluidOunces: Double = 0,
        weightKg: Double? = nil,
        meals: [MealCategory] = [.breakfast, .lunch, .dinner],
        tracksWater: Bool = true
    ) -> TodayChecklistEngine.State {
        TodayChecklistEngine.State(
            loggedMeals: logged,
            trainedToday: trained,
            isTrainingDay: trainingDay,
            waterFluidOunces: waterFluidOunces,
            weightTodayKg: weightKg,
            currentMeal: .lunch,
            goals: DailyChecklistGoals(waterFluidOunces: 100, meals: meals),
            tracksWater: tracksWater
        )
    }

    private func sources(
        _ checklist: TodayChecklistEngine.State,
        plan: EveningClose? = nil,
        tonight: EveningClose? = nil
    ) -> NowInputEngine.Sources {
        NowInputEngine.Sources(
            checklist: checklist,
            reminders: .defaults(training: nil),
            routine: NowActionEngine.Routine(id: UUID(), name: "Push A"),
            plan: plan,
            tonight: tonight
        )
    }

    private func close(on evening: Date, bedtime: Int, acknowledged: Bool = false) -> EveningClose {
        EveningClose(
            closedOn: evening,
            isRestDay: false,
            bedtimeMinute: bedtime,
            bedtimeAcknowledged: acknowledged
        )
    }

    // MARK: - Reminder times

    func test_reminderTimes_becomeTheDaysPlannedMinutes() {
        var reminders = DailyReminderSettings.defaults(training: nil)
        reminders.slots[.lunch] = DailyReminderSettings.Slot(isEnabled: false, hour: 13, minute: 15)
        reminders.slots[.weighIn] = DailyReminderSettings.Slot(isEnabled: true, hour: 6, minute: 45)
        reminders.slots[.workout] = DailyReminderSettings.Slot(isEnabled: false, hour: 18, minute: 30)
        var input = sources(checklist())
        input.reminders = reminders

        let result = NowInputEngine.input(input)

        XCTAssertEqual(result.mealMinutes[.lunch], 13 * 60 + 15)
        XCTAssertEqual(result.mealMinutes[.breakfast], 8 * 60 + 30)
        XCTAssertEqual(result.weighInMinute, 6 * 60 + 45)
        XCTAssertEqual(result.workoutMinute, 18 * 60 + 30)
    }

    // MARK: - Workout time

    func test_learnedSevenAM_nowUsesSevenNotSeventeen() {
        var input = sources(checklist())
        input.learnedWorkoutMinute = 7 * 60
        XCTAssertEqual(NowInputEngine.input(input).workoutMinute, 7 * 60)
    }

    func test_chosenTimeOfDay_outranksTheLearnedTime() {
        var input = sources(checklist())
        input.learnedWorkoutMinute = 7 * 60
        input.trainingTimeOfDay = .evening
        XCTAssertEqual(NowInputEngine.input(input).workoutMinute, 17 * 60)
        input.trainingTimeOfDay = .anytime
        XCTAssertEqual(NowInputEngine.input(input).workoutMinute, 7 * 60, "anytime leaves it to the learned time")
    }

    func test_ownReminderTime_outranksTimeOfDayAndLearnedTime() {
        var input = sources(checklist())
        input.learnedWorkoutMinute = 7 * 60
        input.trainingTimeOfDay = .evening
        input.reminders.slots[.workout] = DailyReminderSettings.Slot(isEnabled: false, hour: 6, minute: 15)
        input.workoutReminderIsOwn = true
        XCTAssertEqual(NowInputEngine.input(input).workoutMinute, 6 * 60 + 15)
    }

    func test_reminderMovedOrSwitchedOn_isTheUsersOwn() {
        let training = TrainingPreferences(timeOfDay: .morning)
        var reminders = DailyReminderSettings.defaults(training: training)
        XCTAssertFalse(reminders.isOwn(.workout, training: training))
        reminders.slots[.workout]?.isEnabled = true
        XCTAssertTrue(reminders.isOwn(.workout, training: training), "Switched on at the starting time")
        reminders.slots[.workout] = DailyReminderSettings.Slot(isEnabled: false, hour: 18, minute: 30)
        XCTAssertTrue(reminders.isOwn(.workout, training: training), "Moved but left off")
    }

    func test_nothingChosenOrLearned_staysAtSeventeen() {
        XCTAssertEqual(NowInputEngine.input(sources(checklist())).workoutMinute, 17 * 60)
    }

    func test_shiftOverlaps_timeMovedAfterShift() {
        var input = sources(checklist())
        input.learnedWorkoutMinute = 7 * 60
        input.trainingWork = [WorkScheduleEngine.Block(start: 5 * 60, end: 14 * 60, pause: nil)]
        XCTAssertEqual(NowInputEngine.input(input).workoutMinute, 14 * 60 + WorkScheduleEngine.bufferMinutes)
    }

    // MARK: - Checklist

    func test_checklist_passesMealsWeightAndTrainingThrough() {
        let result = NowInputEngine.input(sources(checklist(
            logged: [.breakfast],
            trained: true,
            weightKg: 82.4,
            meals: [.breakfast, .dinner]
        )))

        XCTAssertEqual(result.loggedMeals, [.breakfast])
        XCTAssertEqual(result.countedMeals, [.breakfast, .dinner])
        XCTAssertTrue(result.weighedIn)
        XCTAssertTrue(result.trainedToday)
        XCTAssertTrue(result.isTrainingDay)
    }

    func test_runOrRideToday_leavesTheLiftPromptStanding() {
        var input = sources(checklist())
        input.cardioToday = true
        XCTAssertFalse(NowInputEngine.input(input).trainedToday)
    }

    func test_runOrRideToday_dropsACardioPlan() {
        XCTAssertNil(NowInputEngine.plan(.easyCardio(minutes: 30), cardioToday: true))
    }

    func test_runOrRideToday_keepsALiftPlan() {
        let plan = DayPlanEngine.Plan.lift(.quads, setsLeft: 6)
        XCTAssertEqual(NowInputEngine.plan(plan, cardioToday: true), plan)
    }

    func test_runOrRideToday_keepsACalisthenicsPlan() {
        let plan = DayPlanEngine.Plan.calisthenics(DayPlanEngine.Skill(
            ladder: .pull,
            stepName: "Pull-up",
            prescription: SkillLadderEngine.Prescription(sets: 3, perSet: 8, metric: .reps)
        ))
        XCTAssertEqual(NowInputEngine.plan(plan, cardioToday: true), plan)
    }

    // MARK: - Workout end

    func test_workoutEndedMinute_isTheLatestEndTodaySoFar() {
        func time(_ hour: Int, _ minute: Int = 0, dayOffset: Int = 0) -> Date {
            today.addingTimeInterval(TimeInterval(dayOffset * 86_400 + hour * 3_600 + minute * 60))
        }
        let ends = [time(22, dayOffset: -1), time(7, 5), time(9, 40), time(18)]

        XCTAssertEqual(NowInputEngine.workoutEndedMinute(ends, now: time(12), calendar: calendar), 9 * 60 + 40)
        XCTAssertNil(NowInputEngine.workoutEndedMinute([time(22, dayOffset: -1)], now: time(6), calendar: calendar))
    }

    func test_workoutEndedAfterMidnight_countsForToday() {
        let ended = today.addingTimeInterval(15 * 60)

        XCTAssertEqual(NowInputEngine.workoutEndedMinute([ended], now: today.addingTimeInterval(3_600), calendar: calendar), 15)
    }

    // MARK: - Dive day

    private func workout(_ activity: CardioActivity, endingAt hour: Int, dayOffset: Int = 0) -> ImportedCardioWorkout {
        let day = calendar.date(byAdding: .day, value: dayOffset, to: today) ?? today
        let end = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        return ImportedCardioWorkout(
            id: UUID(),
            activity: activity,
            start: end.addingTimeInterval(-45 * 60),
            end: end,
            duration: 45 * 60,
            distanceMeters: nil,
            activeKilocalories: nil,
            averageHeartRate: nil,
            sourceName: "Depth"
        )
    }

    private func at(_ hour: Int) -> Date {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: today) ?? today
    }

    func test_diveEndedToday_isDivedToday() {
        XCTAssertTrue(NowInputEngine.divedToday([workout(.diving, endingAt: 10)], now: at(14), calendar: calendar))
    }

    func test_swimToday_isNotDivedToday() {
        XCTAssertFalse(NowInputEngine.divedToday([workout(.swimming, endingAt: 10)], now: at(14), calendar: calendar))
    }

    func test_diveYesterday_isNotDivedToday() {
        XCTAssertFalse(NowInputEngine.divedToday([workout(.diving, endingAt: 18, dayOffset: -1)], now: at(14), calendar: calendar))
    }

    func test_diveStillGoing_isNotDivedTodayYet() {
        XCTAssertFalse(NowInputEngine.divedToday([workout(.diving, endingAt: 16)], now: at(14), calendar: calendar))
    }

    func test_divedToday_turnsALiftIntoRestOrWalk() {
        XCTAssertEqual(NowInputEngine.plan(.lift(.quads, setsLeft: 6), cardioToday: false, divedToday: true), .afterDive)
    }

    func test_divedToday_countsEasyCardioAsDone() {
        XCTAssertEqual(NowInputEngine.plan(.easyCardio(minutes: 30), cardioToday: false, divedToday: true), .afterDive)
    }

    func test_divedToday_replacesTheRoutineAndLighterDay() {
        var input = sources(checklist())
        input.lighterDay = .shortSleep
        input.divedToday = true
        let result = NowInputEngine.input(input)
        XCTAssertNil(result.nextRoutine)
        XCTAssertNil(result.lighterDay)
        XCTAssertEqual(result.dayPlan, .afterDive)
    }

    func test_divedOnARestDay_plansNothing() {
        var input = sources(checklist(trainingDay: false))
        input.divedToday = true
        XCTAssertNil(NowInputEngine.input(input).dayPlan)
    }

    func test_noWeightToday_isNotWeighedIn() {
        XCTAssertFalse(NowInputEngine.input(sources(checklist())).weighedIn)
    }

    func test_trainingDay_offersTheRoutine() {
        XCTAssertEqual(NowInputEngine.input(sources(checklist(trainingDay: true))).nextRoutine?.name, "Push A")
    }

    func test_restDay_offersNoRoutine() {
        XCTAssertNil(NowInputEngine.input(sources(checklist(trainingDay: false))).nextRoutine)
    }

    // MARK: - Water

    func test_waterUnderGoal_isOpen() {
        XCTAssertFalse(NowInputEngine.input(sources(checklist(waterFluidOunces: 60))).waterDone)
    }

    func test_waterAtGoal_isDone() {
        XCTAssertTrue(NowInputEngine.input(sources(checklist(waterFluidOunces: 100))).waterDone)
    }

    func test_waterNotTracked_countsAsDone() {
        XCTAssertTrue(NowInputEngine.input(sources(checklist(waterFluidOunces: 0, tracksWater: false))).waterDone)
    }

    // MARK: - Protein

    func test_proteinUnderTarget_givesWhatIsLeft() {
        var input = sources(checklist())
        input.proteinTargetG = 150
        input.proteinEatenG = 90
        XCTAssertEqual(NowInputEngine.input(input).proteinRemainingG, 60)
    }

    func test_proteinPastTarget_clampsToZero() {
        var input = sources(checklist())
        input.proteinTargetG = 150
        input.proteinEatenG = 180
        XCTAssertEqual(NowInputEngine.input(input).proteinRemainingG, 0)
    }

    func test_noProteinTarget_givesNoProteinAction() {
        var input = sources(checklist())
        input.proteinEatenG = 40
        XCTAssertNil(NowInputEngine.input(input).proteinRemainingG)
    }

    // MARK: - Evening close and bedtime

    func test_noCloseTonight_needsClose() {
        XCTAssertTrue(NowInputEngine.input(sources(checklist())).needsClose)
    }

    func test_closeMadeTonight_needsNoClose() {
        let result = NowInputEngine.input(sources(checklist(), tonight: close(on: today, bedtime: 23 * 60)))
        XCTAssertFalse(result.needsClose)
    }

    func test_tonightsBedtime_keepsItsMinute() {
        let result = NowInputEngine.input(sources(checklist(), tonight: close(on: today, bedtime: 23 * 60)))
        XCTAssertEqual(result.bedtimeMinute, 23 * 60)
    }

    func test_tonightsBedtimePastMidnight_staysPastMidnight() {
        let result = NowInputEngine.input(sources(checklist(), tonight: close(on: today, bedtime: 24 * 60 + 30)))
        XCTAssertEqual(result.bedtimeMinute, 24 * 60 + 30)
    }

    func test_lastNightsBedtimePastMidnight_readsOnTodaysClock() {
        let result = NowInputEngine.input(sources(checklist(), plan: close(on: lastNight, bedtime: 24 * 60 + 30)))
        XCTAssertEqual(result.bedtimeMinute, 30)
    }

    func test_lastNightsBedtimeBeforeMidnight_isNotCarriedIntoToday() {
        let result = NowInputEngine.input(sources(checklist(), plan: close(on: lastNight, bedtime: 23 * 60)))
        XCTAssertNil(result.bedtimeMinute)
    }

    func test_acknowledgedBedtime_isGone() {
        let result = NowInputEngine.input(sources(checklist(), tonight: close(on: today, bedtime: 23 * 60, acknowledged: true)))
        XCTAssertNil(result.bedtimeMinute)
    }

    func test_tonightsClose_winsOverLastNightsLateBedtime() {
        let result = NowInputEngine.input(sources(
            checklist(),
            plan: close(on: lastNight, bedtime: 24 * 60 + 30),
            tonight: close(on: today, bedtime: 22 * 60 + 30)
        ))
        XCTAssertEqual(result.bedtimeMinute, 22 * 60 + 30)
    }

    // MARK: - Planned deload heads-up

    /// Monday-first, like the ISO weeks the deload plan counts.
    private var mondayFirst: Calendar {
        var c = calendar
        c.firstWeekday = 2
        return c
    }

    /// December 2 2026 is a Wednesday, December 4 a Friday.
    private func december(_ day: Int) -> Date {
        mondayFirst.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12)) ?? Date()
    }

    private func isLastTrainingDay(
        _ preferences: TrainingPreferences,
        isTrainingDay: Bool = true,
        trainedToday: Bool = false,
        weekTrainedDays: Int = 0,
        on day: Int
    ) -> Bool {
        NowInputEngine.isLastTrainingDay(
            preferences: preferences,
            isTrainingDay: isTrainingDay,
            trainedToday: trainedToday,
            weekTrainedDays: weekTrainedDays,
            now: december(day),
            calendar: mondayFirst
        )
    }

    func test_isLastTrainingDay_lastPreferredDayOfTheWeek_isTrue() {
        let monWedFri = TrainingPreferences(preferredDays: [.monday, .wednesday, .friday])
        XCTAssertTrue(isLastTrainingDay(monWedFri, on: 4))
    }

    func test_isLastTrainingDay_preferredDayLaterThisWeek_isFalse() {
        let monWedFri = TrainingPreferences(preferredDays: [.monday, .wednesday, .friday])
        XCTAssertFalse(isLastTrainingDay(monWedFri, on: 2))
    }

    func test_isLastTrainingDay_restDay_isFalse() {
        let monWedFri = TrainingPreferences(preferredDays: [.monday, .wednesday, .friday])
        XCTAssertFalse(isLastTrainingDay(monWedFri, isTrainingDay: false, on: 4))
    }

    func test_isLastTrainingDay_noPreferredDays_dayThatReachesTheTarget_isTrue() {
        let threeDays = TrainingPreferences(daysPerWeek: 3)
        XCTAssertTrue(isLastTrainingDay(threeDays, weekTrainedDays: 2, on: 2))
        XCTAssertTrue(isLastTrainingDay(threeDays, trainedToday: true, weekTrainedDays: 3, on: 2))
    }

    func test_isLastTrainingDay_noPreferredDays_sessionsStillToGo_isFalse() {
        let threeDays = TrainingPreferences(daysPerWeek: 3)
        XCTAssertFalse(isLastTrainingDay(threeDays, weekTrainedDays: 1, on: 2))
        XCTAssertFalse(isLastTrainingDay(threeDays, trainedToday: true, weekTrainedDays: 2, on: 2))
    }

    func test_deloadAheadWeek_trainingDay_reachesTheInput() {
        var input = sources(checklist())
        input.deloadAheadWeek = 6
        XCTAssertEqual(NowInputEngine.input(input).deloadAheadWeek, 6)
    }

    func test_deloadAheadWeek_restDay_isDropped() {
        var input = sources(checklist(trainingDay: false))
        input.deloadAheadWeek = 6
        XCTAssertNil(NowInputEngine.input(input).deloadAheadWeek)
    }

    // MARK: - Wake

    private func wokeAt(_ minute: Int?) -> NowActionEngine.Input {
        var input = sources(checklist())
        input.wakeMinute = minute
        return NowInputEngine.input(input)
    }

    func test_lateWake_movesWeighInAndBreakfastAfterIt() {
        let result = wokeAt(10 * 60 + 30)
        XCTAssertEqual(result.weighInMinute, 10 * 60 + 40)
        // The plan's hour between weigh-in and breakfast is kept.
        XCTAssertEqual(result.mealMinutes[.breakfast], 11 * 60 + 40)
        XCTAssertEqual(result.mealMinutes[.lunch], 12 * 60 + 30)
        XCTAssertEqual(result.clockMorning, NowActionEngine.Morning(weighIn: 7 * 60 + 30, breakfast: 8 * 60 + 30))
    }

    func test_earlyWake_keepsTheClock() {
        let result = wokeAt(6 * 60 + 15)
        XCTAssertEqual(result.weighInMinute, 7 * 60 + 30)
        XCTAssertEqual(result.mealMinutes[.breakfast], 8 * 60 + 30)
        XCTAssertNil(result.clockMorning)
    }

    func test_noWake_keepsTheClock() {
        let result = wokeAt(nil)
        XCTAssertEqual(result.weighInMinute, 7 * 60 + 30)
        XCTAssertEqual(result.mealMinutes[.breakfast], 8 * 60 + 30)
    }

    func test_wakeAfterLunchTime_keepsTheClock() {
        let result = wokeAt(14 * 60)
        XCTAssertEqual(result.weighInMinute, 7 * 60 + 30)
        XCTAssertEqual(result.mealMinutes[.breakfast], 8 * 60 + 30)
    }

    func test_lateWake_breakfastPlannedBeforeWeighIn_getsTheDefaultGap() {
        let result = NowInputEngine.morningMinutes(weighIn: 9 * 60, breakfast: 8 * 60, lunch: 13 * 60, wake: 10 * 60)
        XCTAssertEqual(result.weighIn, 10 * 60 + 10)
        XCTAssertEqual(result.breakfast, 10 * 60 + 10 + NowInputEngine.defaultBreakfastGap)
    }

    func test_lateWake_longPlannedGap_isCapped() {
        let result = NowInputEngine.morningMinutes(weighIn: 7 * 60, breakfast: 10 * 60, lunch: 13 * 60, wake: 9 * 60)
        XCTAssertEqual(result.weighIn, 9 * 60 + 10)
        XCTAssertEqual(result.breakfast, 9 * 60 + 10 + NowInputEngine.longestBreakfastGap)
    }

    func test_wakeJustBeforeLunch_breakfastStaysBeforeLunch() {
        let result = NowInputEngine.morningMinutes(weighIn: 7 * 60 + 30, breakfast: 8 * 60 + 30, lunch: 12 * 60 + 30, wake: 11 * 60 + 50)
        XCTAssertEqual(result.weighIn, 12 * 60)
        XCTAssertEqual(result.breakfast, 12 * 60, "Breakfast never comes after lunch")
    }

    func test_wakeMinutesBeforeLunch_keepsTheClock() {
        let result = NowInputEngine.morningMinutes(weighIn: 7 * 60 + 30, breakfast: 8 * 60 + 30, lunch: 12 * 60, wake: 11 * 60 + 55)
        XCTAssertEqual(result.weighIn, 7 * 60 + 30)
        XCTAssertEqual(result.breakfast, 8 * 60 + 30)
    }

    func test_nightEndingToday_isLastNightAsReadinessReadsIt() {
        func segment(endingOn day: Date, hour: Int, hours: Double) -> SleepScoreEngine.Segment {
            let end = calendar.date(byAdding: .hour, value: hour, to: day) ?? day
            return SleepScoreEngine.Segment(stage: .core, start: end.addingTimeInterval(-hours * 3600), end: end, source: "watch")
        }
        let segments = [segment(endingOn: lastNight, hour: 7, hours: 8), segment(endingOn: today, hour: 7, hours: 7), segment(endingOn: today, hour: 14, hours: 1)]
        let now = calendar.date(byAdding: .hour, value: 15, to: today) ?? today
        let night = NowInputEngine.night(endingOn: today, segments: segments, now: now, calendar: calendar)
        XCTAssertEqual(night, SleepScoreEngine.lastNight(from: segments, now: now))
        XCTAssertEqual(night?.end, calendar.date(byAdding: .hour, value: 7, to: today), "the nap after waking is not the night")
        XCTAssertNil(NowInputEngine.night(endingOn: today, segments: Array(segments.prefix(1)), now: now, calendar: calendar))
    }

    // MARK: - Lighter day

    func test_lighterDay_reachesTheInput() {
        var input = sources(checklist())
        input.lighterDay = .lateShift
        XCTAssertEqual(NowInputEngine.input(input).lighterDay, .lateShift)
    }

    // MARK: - Goals

    private func goalSources(trainingDay: Bool = true, trained: Bool = false) -> NowInputEngine.Sources {
        var reminders = DailyReminderSettings.defaults(training: nil)
        reminders.slots[.workout] = DailyReminderSettings.Slot(isEnabled: true, hour: 18, minute: 0)
        var input = sources(checklist(trainingDay: trainingDay, trained: trained))
        input.reminders = reminders
        input.workoutReminderIsOwn = true
        input.openGoals = [PersonalGoal(title: "Spanish", target: 70, cadence: .weekly, step: 15, sessionMinutes: 15)]
        input.goalGaps = [GoalEngine.FreeWindow(start: 15 * 60, end: 22 * 60)]
        return input
    }

    func test_goalGaps_leaveOutTheWorkoutStillAhead() {
        let result = NowInputEngine.input(goalSources())

        XCTAssertEqual(result.goalWindows, [900..<1080, 1170..<1320])
        XCTAssertEqual(result.openGoals.map(\.name), ["Spanish"])
    }

    func test_goalGaps_keepTheWholeDayOnceTrained() {
        XCTAssertEqual(NowInputEngine.input(goalSources(trained: true)).goalWindows, [900..<1320])
    }

    func test_goals_onARestDay_areNotOffered() {
        var input = goalSources()
        input.lighterDay = .illnessRest([])

        let result = NowInputEngine.input(input)

        XCTAssertTrue(result.openGoals.isEmpty)
        XCTAssertTrue(result.goalWindows.isEmpty)
    }

    func test_goals_onALightDay_keepOnlyShortSittings() {
        var input = goalSources()
        input.lighterDay = .lateShift
        input.openGoals.append(PersonalGoal(title: "Project", target: 600, cadence: .weekly, step: 60, sessionMinutes: 60))

        XCTAssertEqual(NowInputEngine.input(input).openGoals.map(\.name), ["Spanish"])
    }

    // MARK: - Long shift

    private func shift(_ start: Int, _ end: Int) -> WorkSchedule.Shift {
        WorkSchedule.Shift(start: start, end: end, breakStart: nil, breakMinutes: 0)
    }

    func test_eightHourShift_leavesAtStartLessCommute() {
        XCTAssertEqual(NowInputEngine.longShiftLeaveMinute(shift(7 * 60, 15 * 60), commute: 30), 6 * 60 + 30)
    }

    func test_shortShift_noLeaveMinute() {
        XCTAssertNil(NowInputEngine.longShiftLeaveMinute(shift(8 * 60, 15 * 60), commute: 30))
    }

    func test_nightShift_countsPastMidnight() {
        XCTAssertEqual(NowInputEngine.longShiftLeaveMinute(shift(22 * 60, 6 * 60), commute: 15), 21 * 60 + 45)
    }

    func test_dayOff_noLeaveMinute() {
        XCTAssertNil(NowInputEngine.longShiftLeaveMinute(nil, commute: 30))
    }

    func test_longShift_reachesTheInput() {
        var input = sources(checklist())
        input.todayShift = shift(7 * 60, 16 * 60)
        input.commuteMinutes = 20
        XCTAssertEqual(NowInputEngine.input(input).longShiftLeaveMinute, 6 * 60 + 40)
    }

    // MARK: - Evening close after a late shift

    func test_closeDayMinute_noWorkOrDayShift_staysAtNine() {
        XCTAssertEqual(NowInputEngine.closeDayMinute(after: []), NowActionEngine.closeDayMinute)
        let day = WorkScheduleEngine.Block(start: 7 * 60 + 30, end: 17 * 60 + 30, pause: nil)
        XCTAssertEqual(NowInputEngine.closeDayMinute(after: [day]), NowActionEngine.closeDayMinute)
    }

    func test_closeDayMinute_homeAt2215_isHalfAnHourLater() {
        let evening = WorkScheduleEngine.Block(start: 13 * 60 + 45, end: 22 * 60 + 15, pause: nil)
        XCTAssertEqual(NowInputEngine.closeDayMinute(after: [evening]), 22 * 60 + 45)
    }

    func test_closeDayMinute_shiftPastMidnight_isNotOfferedThisEvening() {
        let evening = WorkScheduleEngine.Block(start: 16 * 60, end: 24 * 60 + 45, pause: nil)
        XCTAssertGreaterThanOrEqual(NowInputEngine.closeDayMinute(after: [evening]), 24 * 60)
    }
}
