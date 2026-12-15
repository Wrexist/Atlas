import XCTest
@testable import Peptide

final class TodayChecklistEngineTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    /// Monday 2026-10-19 at the given hour.
    private func monday(_ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: hour)) ?? Date()
    }

    private func meal(_ category: MealCategory, at date: Date) -> MealEntry {
        MealEntry(date: date, category: category, name: "x", calories: 100, proteinG: 1, carbsG: 1, fatG: 1, source: .manual)
    }

    private func state(
        profile: UserProfile = .fresh,
        waterOz: Int = 0,
        trainedToday: Bool = false,
        weekTrainedDays: Int = 0,
        steps: Double? = nil,
        plannedRestDay: Bool? = nil,
        hour: Int = 12
    ) -> TodayChecklistEngine.State {
        TodayChecklistEngine.state(
            profile: profile,
            consumption: {
                var day = DailyConsumption.empty(on: monday(12))
                day.waterOz = waterOz
                return day
            }(),
            trainedToday: trainedToday,
            weekTrainedDays: weekTrainedDays,
            steps: steps,
            plannedRestDay: plannedRestDay,
            now: monday(hour),
            calendar: calendar
        )
    }

    /// A user with a water goal, so the water row shows.
    private var trackingWater: UserProfile {
        var profile = UserProfile.fresh
        profile.checklistGoals = .default
        return profile
    }

    func test_freshProfile_nothingDone_breakfastNext() {
        let s = state(hour: 8)
        XCTAssertEqual(s.completedCount, 0)
        XCTAssertEqual(s.nextMeal, .breakfast)
        XCTAssertTrue(s.isTrainingDay, "No preferred days and the weekly target not met is a training day")
    }

    func test_meals_doneOnlyWhenAllThreeMainMealsLoggedToday() {
        var profile = UserProfile.fresh
        let yesterday = calendar.date(byAdding: .day, value: -1, to: monday(19)) ?? Date()
        profile.mealHistory = [
            meal(.breakfast, at: monday(8)),
            meal(.lunch, at: monday(12)),
            meal(.dinner, at: yesterday),
            meal(.snack, at: monday(10)),
        ]
        XCTAssertFalse(state(profile: profile).isDone(.meals))
        XCTAssertEqual(state(profile: profile).nextMeal, .dinner)

        profile.mealHistory.append(meal(.dinner, at: monday(11)))
        XCTAssertTrue(state(profile: profile).isDone(.meals))
    }

    func test_missedBreakfastAtNoon_lunchIsNext() {
        XCTAssertEqual(state(hour: 12).nextMeal, .lunch)
    }

    func test_missedBreakfastInTheEvening_noNextMealButNotDone() {
        var profile = UserProfile.fresh
        profile.mealHistory = [
            meal(.lunch, at: monday(12)),
            meal(.dinner, at: monday(19)),
        ]
        let s = state(profile: profile, hour: 21)
        XCTAssertNil(s.nextMeal)
        XCTAssertFalse(s.isDone(.meals))
        XCTAssertEqual(s.loggedMainMealCount, 2)
    }

    func test_restDay_countsAsDone() {
        var profile = UserProfile.fresh
        // 2026-10-19 is a Monday; train Tuesdays only.
        profile.trainingPreferences = TrainingPreferences(preferredDays: [.tuesday])
        let s = state(profile: profile)
        XCTAssertFalse(s.isTrainingDay)
        XCTAssertTrue(s.isDone(.training))
    }

    private func pausedProfile() -> UserProfile {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(preferredDays: [.monday])
        profile.routinePause = PauseEngine.start(.sick, days: 2, now: monday(8), previous: nil, calendar: calendar)
        return profile
    }

    func test_pausedDay_isRestEvenWhenTrainWasPicked() {
        let s = state(profile: pausedProfile(), plannedRestDay: false)
        XCTAssertFalse(s.isTrainingDay)
        XCTAssertTrue(s.isDone(.training))
    }

    func test_pausedDay_sessionLoggedAnyway_staysATrainingDay() {
        XCTAssertTrue(state(profile: pausedProfile(), trainedToday: true).isTrainingDay)
    }

    func test_pauseEndedEarlyToday_isATrainingDayAgain() {
        var profile = pausedProfile()
        profile.routinePause = profile.routinePause.map { PauseEngine.end($0, now: monday(10), calendar: calendar) }
        XCTAssertTrue(state(profile: profile).isTrainingDay)
    }

    func test_restDayPlannedOnATrainingWeekday_isRestDay() {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(preferredDays: [.monday])
        let s = state(profile: profile, plannedRestDay: true)
        XCTAssertFalse(s.isTrainingDay)
        XCTAssertTrue(s.isDone(.training))
    }

    func test_trainingPlannedOnARestWeekday_isTrainingDay() {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(preferredDays: [.tuesday])
        let s = state(profile: profile, plannedRestDay: false)
        XCTAssertTrue(s.isTrainingDay)
        XCTAssertFalse(s.isDone(.training))
    }

    func test_trainingDay_needsAWorkout() {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(preferredDays: [.monday])
        XCTAssertFalse(state(profile: profile).isDone(.training))
        XCTAssertTrue(state(profile: profile, trainedToday: true).isDone(.training))
    }

    func test_emptyPreferredDays_weeklyTargetMet_isNotTrainingDay() {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(daysPerWeek: 3, preferredDays: [])
        let s = state(profile: profile, weekTrainedDays: 3)
        XCTAssertFalse(s.isTrainingDay)
        XCTAssertTrue(s.isDone(.training))
    }

    func test_emptyPreferredDays_weeklyTargetNotMet_isTrainingDay() {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(daysPerWeek: 3, preferredDays: [])
        let s = state(profile: profile, weekTrainedDays: 2)
        XCTAssertTrue(s.isTrainingDay)
        XCTAssertFalse(s.isDone(.training))
    }

    func test_zeroDaysPerWeek_usesTheDefaultGoalLikeTodayAndTrain() {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(daysPerWeek: 0, preferredDays: [])
        XCTAssertTrue(state(profile: profile, weekTrainedDays: 2).isTrainingDay)
    }

    func test_emptyPreferredDays_targetMetByTodaysSession_staysTrainingDay() {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(daysPerWeek: 3, preferredDays: [])
        let s = state(profile: profile, trainedToday: true, weekTrainedDays: 3)
        XCTAssertTrue(s.isTrainingDay)
        XCTAssertTrue(s.isDone(.training))
    }

    func test_pickedWeekday_ignoresWeeklyCount() {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(daysPerWeek: 1, preferredDays: [.monday])
        XCTAssertTrue(state(profile: profile, weekTrainedDays: 5).isTrainingDay)
    }

    func test_water_doneAtTarget() {
        let target = Int(UserProfile.fresh.checklistGoalsOrDefault.waterFluidOunces.rounded(.up))
        XCTAssertFalse(state(waterOz: target - 1).isDone(.water))
        XCTAssertTrue(state(waterOz: target).isDone(.water))
    }

    func test_water_customGoal_doneAtTheUsersTarget() {
        var profile = UserProfile.fresh
        profile.checklistGoals = DailyChecklistGoals(waterFluidOunces: 68, meals: [.breakfast, .lunch, .dinner])
        XCTAssertFalse(state(profile: profile, waterOz: 67).isDone(.water))
        XCTAssertTrue(state(profile: profile, waterOz: 68).isDone(.water))
        XCTAssertEqual(state(profile: profile, waterOz: 34).waterProgress, 0.5, accuracy: 0.001)
    }

    func test_meals_twoMealsADay_doneWhenBothLogged() {
        var profile = UserProfile.fresh
        profile.checklistGoals = DailyChecklistGoals(waterFluidOunces: 100, meals: [.lunch, .dinner])
        profile.mealHistory = [meal(.lunch, at: monday(12)), meal(.dinner, at: monday(18))]
        let s = state(profile: profile, hour: 19)
        XCTAssertTrue(s.isDone(.meals))
        XCTAssertEqual(s.mainMealCount, 2)
    }

    func test_nextMeal_skipsMealsTheUserDoesNotCount() {
        var profile = UserProfile.fresh
        profile.checklistGoals = DailyChecklistGoals(waterFluidOunces: 100, meals: [.lunch, .dinner])
        XCTAssertEqual(state(profile: profile, hour: 8).nextMeal, .lunch)
    }

    func test_tracksWater_noGoalAndNoWaterThisWeek_isFalse() {
        var profile = UserProfile.fresh
        var old = DailyConsumption.empty(on: calendar.date(byAdding: .day, value: -9, to: monday(12)) ?? Date(), calendar: calendar)
        old.waterOz = 40
        profile.dailyConsumption = ["old": old]
        XCTAssertFalse(TodayChecklistEngine.tracksWater(profile: profile, now: monday(12), calendar: calendar))
    }

    func test_tracksWater_waterLoggedThreeDaysAgo_isTrue() {
        var profile = UserProfile.fresh
        var recent = DailyConsumption.empty(on: calendar.date(byAdding: .day, value: -3, to: monday(12)) ?? Date(), calendar: calendar)
        recent.waterOz = 16
        profile.dailyConsumption = ["recent": recent]
        XCTAssertTrue(TodayChecklistEngine.tracksWater(profile: profile, now: monday(12), calendar: calendar))
    }

    func test_tracksWater_customGoalSet_isTrue() {
        var profile = UserProfile.fresh
        profile.checklistGoals = .default
        XCTAssertTrue(TodayChecklistEngine.tracksWater(profile: profile, now: monday(12), calendar: calendar))
    }

    func test_checklistGoalsOrDefault_metricWithoutGoals_isThreeLitres() {
        var profile = UserProfile.fresh
        profile.bodyMetrics.unit = .metric
        XCTAssertEqual(profile.checklistGoalsOrDefault.waterFluidOunces * 29.5735, 3_000, accuracy: 0.01)
    }

    func test_checklistGoalsOrDefault_imperialWithoutGoals_isHundredOunces() {
        var profile = UserProfile.fresh
        profile.bodyMetrics.unit = .imperial
        XCTAssertEqual(profile.checklistGoalsOrDefault.waterFluidOunces, 100)
    }

    func test_checklistGoals_emptyMealsDecode_fallsBackToDefault() throws {
        let data = Data(#"{"waterFluidOunces": 50, "meals": []}"#.utf8)
        let goals = try JSONDecoder().decode(DailyChecklistGoals.self, from: data)
        XCTAssertEqual(goals.waterFluidOunces, 50)
        XCTAssertEqual(goals.meals, DailyChecklistGoals.default.meals)
    }

    func test_weight_usesTodaysLatestEntry() {
        var profile = UserProfile.fresh
        let yesterday = calendar.date(byAdding: .day, value: -1, to: monday(8)) ?? Date()
        profile.weightHistory = [
            WeightEntry(date: yesterday, kg: 80),
            WeightEntry(date: monday(7), kg: 82),
            WeightEntry(date: monday(9), kg: 81.5),
        ]
        XCTAssertEqual(state(profile: profile).weightTodayKg, 81.5)
    }

    func test_steps_withoutHealthData_rowDroppedAndNotCounted() {
        let s = state(profile: trackingWater)
        XCTAssertNil(s.steps)
        XCTAssertFalse(s.items.contains(.steps))
        XCTAssertEqual(s.items.count, TodayChecklistEngine.Item.allCases.count - 1)
    }

    func test_coveredElsewhere_rowsDroppedAndNotCounted() {
        var s = state(profile: trackingWater, trainedToday: false, steps: 2_000)
        s.coveredElsewhere = [.training, .steps]
        XCTAssertEqual(s.items, [.meals, .water, .weight])
        XCTAssertEqual(s.completedCount, 0, "An open training row on another card must not hold the checklist back")
    }

    func test_steps_belowGoal_notDone() {
        let s = state(steps: 6_240)
        XCTAssertTrue(s.items.contains(.steps))
        XCTAssertFalse(s.isDone(.steps))
        XCTAssertEqual(s.stepProgress, 0.78, accuracy: 0.0001)
    }

    func test_steps_atDefaultGoal_done() {
        let s = state(steps: Double(StepGoalEngine.defaultGoal))
        XCTAssertTrue(s.isDone(.steps))
        XCTAssertEqual(s.completedCount, 1)
    }

    func test_steps_usesProfileGoal() {
        var profile = UserProfile.fresh
        var prefs = TrainingPreferences()
        prefs.dailyStepGoal = 5_000
        profile.trainingPreferences = prefs
        let s = state(profile: profile, steps: 5_500)
        XCTAssertEqual(s.stepGoal, 5_000)
        XCTAssertTrue(s.isDone(.steps))
    }

    func test_steps_zeroToday_rowShownNotDone() {
        let s = state(steps: 0)
        XCTAssertTrue(s.items.contains(.steps))
        XCTAssertFalse(s.isDone(.steps))
    }

    func test_notTrackingWater_dropsWaterRow_andDayCanComplete() {
        var profile = UserProfile.fresh
        profile.mealHistory = [MealCategory.breakfast, .lunch, .dinner].map { meal($0, at: monday(9)) }
        profile.weightHistory = [WeightEntry(date: monday(9), kg: 80)]
        let s = state(profile: profile, trainedToday: true)
        XCTAssertFalse(s.tracksWater)
        XCTAssertFalse(s.items.contains(.water))
        XCTAssertEqual(s.completedCount, s.items.count)
    }

    func test_glass_matchesSmallestQuickAdd() {
        XCTAssertEqual(TodayChecklistEngine.glassFluidOunces(for: .imperial), 8)
        XCTAssertEqual(TodayChecklistEngine.glassFluidOunces(for: .metric) * 29.5735, 250, accuracy: 0.01)
    }

    // MARK: - Order

    private func plan(weighIn: Int, workout: Int, logged: Set<MealCategory> = []) -> NowActionEngine.Input {
        NowActionEngine.Input(
            loggedMeals: logged,
            mealMinutes: [.breakfast: 8 * 60 + 30, .lunch: 12 * 60 + 30, .dinner: 19 * 60],
            weighInMinute: weighIn,
            workoutMinute: workout
        )
    }

    func test_noUsualMinutes_keepsTheFixedOrder() {
        XCTAssertEqual(state(profile: trackingWater, steps: 1000).items, [.meals, .training, .steps, .water, .weight])
    }

    func test_morningWorkout_rowsFollowTheDay() {
        var checklist = state(profile: trackingWater, steps: 1000)
        checklist.usualMinutes = TodayChecklistEngine.usualMinutes(plan(weighIn: 7 * 60, workout: 6 * 60), minute: 5 * 60)
        XCTAssertEqual(checklist.items, [.training, .weight, .meals, .steps, .water])
    }

    func test_mealsRow_movesToTheNextOpenMeal() {
        let minutes = TodayChecklistEngine.usualMinutes(plan(weighIn: 7 * 60, workout: 10 * 60, logged: [.breakfast]), minute: 9 * 60)
        XCTAssertEqual(minutes[.meals], 12 * 60 + 30)
        XCTAssertEqual(TodayChecklistEngine.ordered([.meals, .training, .weight], by: minutes), [.weight, .training, .meals])
    }

    func test_skippedBreakfast_mealsRowMovesToLunchOnceItsWindowCloses() {
        let minutes = TodayChecklistEngine.usualMinutes(plan(weighIn: 7 * 60, workout: 17 * 60), minute: 12 * 60)
        XCTAssertEqual(minutes[.meals], 12 * 60 + 30)
        XCTAssertEqual(TodayChecklistEngine.usualMinutes(plan(weighIn: 7 * 60, workout: 17 * 60), minute: 9 * 60)[.meals], 8 * 60 + 30)
    }

    func test_allMealsLogged_mealsRowKeepsTheFirstMealsTime() {
        let minutes = TodayChecklistEngine.usualMinutes(plan(weighIn: 7 * 60, workout: 17 * 60, logged: [.breakfast, .lunch, .dinner]), minute: 20 * 60)
        XCTAssertEqual(minutes[.meals], 8 * 60 + 30)
    }

    func test_doneRows_stayInTheirPlace() {
        var checklist = state(trainedToday: true)
        checklist.usualMinutes = TodayChecklistEngine.usualMinutes(plan(weighIn: 7 * 60, workout: 6 * 60), minute: 5 * 60)
        XCTAssertTrue(checklist.isDone(.training))
        XCTAssertEqual(checklist.items.first, .training)
    }
}
