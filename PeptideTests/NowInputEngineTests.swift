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
}
