import XCTest
@testable import Peptide

final class WidgetRelevanceEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private func dec(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    /// 1 December: breakfast 07:30 logged, lunch 12:00 and dinner 18:00
    /// open, workout planned for 17:00.
    private var plan: WidgetDayPlan {
        WidgetDayPlan(
            day: dec(1, 0),
            meals: [
                .init(minute: 7 * 60 + 30, logged: true),
                .init(minute: 12 * 60, logged: false),
                .init(minute: 18 * 60, logged: false),
            ],
            workoutMinute: 17 * 60
        )
    }

    // MARK: - Now

    func test_nowItemJustDue_isRelevantForRestOfWindow() {
        let relevance = WidgetRelevanceEngine.now(isDue: true, isDone: false, startsAt: dec(1, 12), at: dec(1, 12, 15))
        XCTAssertEqual(relevance.score, WidgetRelevanceEngine.score)
        XCTAssertEqual(relevance.duration, 30 * 60)
    }

    func test_nowItemDueForHours_isNotRelevant() {
        let relevance = WidgetRelevanceEngine.now(isDue: true, isDone: false, startsAt: dec(1, 8), at: dec(1, 11))
        XCTAssertEqual(relevance, .none)
    }

    func test_nowItemShownAhead_isNotRelevant() {
        let relevance = WidgetRelevanceEngine.now(isDue: false, isDone: false, startsAt: dec(1, 12), at: dec(1, 12))
        XCTAssertEqual(relevance, .none)
    }

    func test_nowNothingLeft_isNotRelevant() {
        let relevance = WidgetRelevanceEngine.now(isDue: true, isDone: true, startsAt: dec(1, 21), at: dec(1, 21))
        XCTAssertEqual(relevance, .none)
    }

    // MARK: - Training

    func test_trainingHourBeforePlannedWorkout_isRelevantUntilHalfHourPastStart() {
        let relevance = WidgetRelevanceEngine.training(plan, workoutActive: false, at: dec(1, 16, 10), calendar: calendar)
        XCTAssertEqual(relevance.score, WidgetRelevanceEngine.score)
        XCTAssertEqual(relevance.duration, 80 * 60)
    }

    func test_trainingMorningOfTrainingDay_isNotRelevant() {
        XCTAssertEqual(WidgetRelevanceEngine.training(plan, workoutActive: false, at: dec(1, 9), calendar: calendar), .none)
    }

    func test_trainingWellPastPlannedStart_isNotRelevant() {
        XCTAssertEqual(WidgetRelevanceEngine.training(plan, workoutActive: false, at: dec(1, 17, 30), calendar: calendar), .none)
    }

    func test_trainingRestDay_isNotRelevant() {
        let rest = WidgetDayPlan(day: dec(1, 0), meals: [], workoutMinute: nil)
        XCTAssertEqual(WidgetRelevanceEngine.training(rest, workoutActive: false, at: dec(1, 16, 30), calendar: calendar), .none)
    }

    func test_trainingPlanFromYesterday_isNotRelevantToday() {
        XCTAssertEqual(WidgetRelevanceEngine.training(plan, workoutActive: false, at: dec(2, 16, 30), calendar: calendar), .none)
    }

    func test_trainingWorkoutRunning_isRelevantWithoutPlan() {
        let relevance = WidgetRelevanceEngine.training(nil, workoutActive: true, at: dec(1, 9), calendar: calendar)
        XCTAssertEqual(relevance.score, WidgetRelevanceEngine.score)
        XCTAssertGreaterThan(relevance.duration, 0)
    }

    func test_trainingStarts_givesWindowOpeningOnce() {
        XCTAssertEqual(WidgetRelevanceEngine.trainingStarts(plan, after: dec(1, 9), calendar: calendar), [dec(1, 16)])
        XCTAssertEqual(WidgetRelevanceEngine.trainingStarts(plan, after: dec(1, 16, 30), calendar: calendar), [])
    }

    // MARK: - Nutrition

    func test_nutritionBeforeOpenLunch_isRelevantUntilHourPast() {
        let relevance = WidgetRelevanceEngine.nutrition(plan, at: dec(1, 11, 45), calendar: calendar)
        XCTAssertEqual(relevance.score, WidgetRelevanceEngine.score)
        XCTAssertEqual(relevance.duration, 75 * 60)
    }

    func test_nutritionAtLoggedBreakfast_isNotRelevant() {
        XCTAssertEqual(WidgetRelevanceEngine.nutrition(plan, at: dec(1, 7, 30), calendar: calendar), .none)
    }

    func test_nutritionBetweenMeals_isNotRelevant() {
        XCTAssertEqual(WidgetRelevanceEngine.nutrition(plan, at: dec(1, 15), calendar: calendar), .none)
    }

    func test_nutritionNextDay_usesUsualTimesWithNothingLogged() {
        let relevance = WidgetRelevanceEngine.nutrition(plan, at: dec(2, 7, 30), calendar: calendar)
        XCTAssertEqual(relevance.score, WidgetRelevanceEngine.score)
        XCTAssertEqual(relevance.duration, 60 * 60)
    }

    func test_nutritionFastedLunch_isSkippedTodayAndOpensTomorrow() {
        let fasted = WidgetDayPlan(day: dec(1, 0), meals: [.init(minute: 12 * 60, logged: false, fasted: true)], workoutMinute: nil)
        XCTAssertEqual(WidgetRelevanceEngine.nutrition(fasted, at: dec(1, 12), calendar: calendar), .none)
        XCTAssertNotEqual(WidgetRelevanceEngine.nutrition(fasted, at: dec(2, 12), calendar: calendar), .none)
    }

    func test_nutritionWithoutPlan_isNotRelevant() {
        XCTAssertEqual(WidgetRelevanceEngine.nutrition(nil, at: dec(1, 12), calendar: calendar), .none)
    }

    func test_nutritionStarts_fromAfternoon_holdsDinnerAndTomorrowsMealsWithinADay() {
        let starts = WidgetRelevanceEngine.nutritionStarts(plan, after: dec(1, 13), calendar: calendar)
        XCTAssertEqual(starts, [dec(1, 17, 30), dec(2, 7), dec(2, 11, 30)])
    }

    func test_nutritionOnDaylightSavingDay_keepsWallClockTime() {
        let march = calendar.date(from: DateComponents(year: 2027, month: 3, day: 28)) ?? Date()
        let lunch = WidgetDayPlan(day: march, meals: [.init(minute: 12 * 60, logged: false)], workoutMinute: nil)
        let opens = calendar.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 11, minute: 30)) ?? Date()
        XCTAssertEqual(WidgetRelevanceEngine.nutritionStarts(lunch, after: march, calendar: calendar), [opens])
    }

    // MARK: - Morning

    func test_morningSoonAfterWaking_isRelevantForThreeHoursFromWaking() {
        let relevance = WidgetRelevanceEngine.morning(sleepEnd: dec(1, 6, 30), at: dec(1, 7, 30))
        XCTAssertEqual(relevance.score, WidgetRelevanceEngine.score)
        XCTAssertEqual(relevance.duration, 2 * 3600)
    }

    func test_morningLateInDay_isNotRelevant() {
        XCTAssertEqual(WidgetRelevanceEngine.morning(sleepEnd: dec(1, 6, 30), at: dec(1, 14)), .none)
    }

    func test_morningWithoutSleep_isNotRelevant() {
        XCTAssertEqual(WidgetRelevanceEngine.morning(sleepEnd: nil, at: dec(1, 7)), .none)
    }

    // MARK: - Day plan

    func test_dayPlan_keepsCountedMealsAndMarksOnesInsideFast() {
        let input = NowActionEngine.Input(
            loggedMeals: [.breakfast],
            countedMeals: [.breakfast, .lunch, .dinner],
            mealMinutes: [.breakfast: 7 * 60, .lunch: 12 * 60, .dinner: 18 * 60],
            isTrainingDay: true,
            workoutMinute: 17 * 60,
            fastWindow: (11 * 60)..<(13 * 60)
        )
        let plan = WidgetSnapshotBuilder.dayPlan(from: input, on: dec(1, 9), calendar: calendar)
        XCTAssertEqual(plan.day, dec(1, 0))
        XCTAssertEqual(plan.meals, [
            .init(minute: 7 * 60, logged: true),
            .init(minute: 12 * 60, logged: false, fasted: true),
            .init(minute: 18 * 60, logged: false),
        ])
        XCTAssertEqual(plan.workoutMinute, 17 * 60)
    }

    func test_dayPlan_trainedToday_hasNoWorkout() {
        let input = NowActionEngine.Input(isTrainingDay: true, trainedToday: true)
        XCTAssertNil(WidgetSnapshotBuilder.dayPlan(from: input, on: dec(1, 9), calendar: calendar).workoutMinute)
    }

    func test_widgetDataWithoutDayPlan_decodesAsNil() throws {
        let data = WidgetData(nextPeptideName: "", nextDose: "", nextDoseTime: nil, completedToday: 0, totalToday: 0, lastUpdated: dec(1, 9))
        let encoder = JSONEncoder()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(data)) as? [String: Any])
        json["dayPlan"] = nil
        let decoded = try JSONDecoder().decode(WidgetData.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.dayPlan)
    }
}
