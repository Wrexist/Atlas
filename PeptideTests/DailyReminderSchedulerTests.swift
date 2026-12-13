import XCTest
@testable import Peptide

/// Pins which history each reminder kind checks before it is skipped. A
/// wrong mapping (lunch checked against breakfast) nags a user who already
/// logged, or stays silent when the reminder is due.
@MainActor
final class DailyReminderSchedulerTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    /// Monday 2026-10-19 at the given hour.
    private func monday(_ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: hour)) ?? Date()
    }

    private func sunday(_ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: hour)) ?? Date()
    }

    private func meal(_ category: MealCategory, at date: Date) -> MealEntry {
        MealEntry(date: date, category: category, name: "Meal", calories: 400,
                  proteinG: 30, carbsG: 40, fatG: 10, source: .custom)
    }

    private func isDone(
        _ kind: DailyReminderKind,
        profile: UserProfile = .fresh,
        trainedDays: [Date] = []
    ) -> Bool {
        DailyReminderScheduler.isAlreadyDone(
            kind, day: monday(0), profile: profile, trainedDays: trainedDays, calendar: calendar
        )
    }

    func test_isWorkoutUnderway_sessionRunningToday_coversOnlyTodaysWorkoutReminder() {
        let now = Date()
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now

        XCTAssertTrue(DailyReminderScheduler.isWorkoutUnderway(.workout, on: now, running: true, calendar: calendar))
        XCTAssertFalse(DailyReminderScheduler.isWorkoutUnderway(.workout, on: tomorrow, running: true, calendar: calendar))
        XCTAssertFalse(DailyReminderScheduler.isWorkoutUnderway(.lunch, on: now, running: true, calendar: calendar))
        XCTAssertFalse(DailyReminderScheduler.isWorkoutUnderway(.workout, on: now, running: false, calendar: calendar))
    }

    func test_remindedAt_putOffRingingAfterMidnight_isTheOriginalDay() {
        let original = calendar.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: 23, minute: 15)) ?? Date()
        let putOffRing = original.addingTimeInterval(LaterReminderEngine.hour)
        let info: [AnyHashable: Any] = [DailyReminderScheduler.remindedAtKey: original.timeIntervalSince1970]

        let day = DailyReminderScheduler.remindedAt(in: info, deliveredAt: putOffRing)

        XCTAssertTrue(calendar.isDate(day, inSameDayAs: monday(12)))
        XCTAssertFalse(calendar.isDate(putOffRing, inSameDayAs: monday(12)))
    }

    func test_remindedAt_plainReminder_isItsDelivery() {
        XCTAssertEqual(DailyReminderScheduler.remindedAt(in: [:], deliveredAt: monday(8)), monday(8))
    }

    func test_isAlreadyDone_weighInLoggedThatDay_isDone() {
        var profile = UserProfile.fresh
        profile.weightHistory = [WeightEntry(date: monday(7), kg: 80)]
        XCTAssertTrue(isDone(.weighIn, profile: profile))
    }

    func test_isAlreadyDone_weighInLoggedYesterday_isNotDone() {
        var profile = UserProfile.fresh
        profile.weightHistory = [WeightEntry(date: sunday(7), kg: 80)]
        XCTAssertFalse(isDone(.weighIn, profile: profile))
    }

    func test_isAlreadyDone_workoutOnATrainedDay_isDone() {
        XCTAssertTrue(isDone(.workout, trainedDays: [monday(18)]))
    }

    func test_isAlreadyDone_workoutOnAPlannedRestDay_isDone() {
        let done = DailyReminderScheduler.isAlreadyDone(
            .workout, day: monday(0), profile: .fresh, trainedDays: [], plannedRest: true, calendar: calendar
        )
        XCTAssertTrue(done)
    }

    func test_isAlreadyDone_workoutTrainedYesterdayOnly_isNotDone() {
        XCTAssertFalse(isDone(.workout, trainedDays: [sunday(18)]))
    }

    func test_isAlreadyDone_eachMealLoggedInItsCategory_isDone() {
        let pairs: [(DailyReminderKind, MealCategory)] = [(.breakfast, .breakfast), (.lunch, .lunch), (.dinner, .dinner)]
        for (kind, category) in pairs {
            var profile = UserProfile.fresh
            profile.mealHistory = [meal(category, at: monday(12))]
            XCTAssertTrue(isDone(kind, profile: profile), "\(kind)")
        }
    }

    func test_isAlreadyDone_mealInAnotherCategorySameDay_isNotDone() {
        var profile = UserProfile.fresh
        profile.mealHistory = [meal(.breakfast, at: monday(8)), meal(.snack, at: monday(15))]
        XCTAssertFalse(isDone(.lunch, profile: profile))
        XCTAssertFalse(isDone(.dinner, profile: profile))
    }

    func test_isAlreadyDone_sameCategoryLoggedYesterday_isNotDone() {
        var profile = UserProfile.fresh
        profile.mealHistory = [meal(.lunch, at: sunday(12))]
        XCTAssertFalse(isDone(.lunch, profile: profile))
    }

    func test_isAlreadyDone_mealDoesNotCountAsWeighInOrWorkout() {
        var profile = UserProfile.fresh
        profile.mealHistory = [meal(.lunch, at: monday(12))]
        XCTAssertFalse(isDone(.weighIn, profile: profile))
        XCTAssertFalse(isDone(.workout, profile: profile))
    }

    func test_kindForRequestID_dailyReminderID_returnsItsKind() {
        for kind in DailyReminderKind.allCases {
            let id = DailyReminderEngine.identifier(kind: kind, triggerKey: "repeat-12-30")
            XCTAssertEqual(DailyReminderScheduler.kind(forRequestID: id), kind)
        }
    }

    func test_kindForRequestID_supplementOrOtherNamespace_returnsNil() {
        let supplement = "\(NotificationService.dailyIDPrefix)supplement-\(UUID().uuidString)-key"
        XCTAssertNil(DailyReminderScheduler.kind(forRequestID: supplement))
        XCTAssertNil(DailyReminderScheduler.kind(forRequestID: "\(NotificationService.habitIDPrefix)lunch-key"))
    }

    func test_isAlreadyDoneForRequest_lunchLoggedInAppAfterPlanning_suppressesOnlyLunch() {
        SwiftDataRepository.shared.configureForTesting()
        defer { SwiftDataRepository.shared.deleteAll() }
        let store = DataStore(seedSampleData: false)
        let now = Date()
        store.logMealEntry(meal(.lunch, at: now))

        let lunchID = DailyReminderEngine.identifier(kind: .lunch, triggerKey: "repeat")
        let dinnerID = DailyReminderEngine.identifier(kind: .dinner, triggerKey: "repeat")

        XCTAssertTrue(DailyReminderScheduler.isAlreadyDone(requestID: lunchID, on: now, dataStore: store))
        XCTAssertFalse(DailyReminderScheduler.isAlreadyDone(requestID: dinnerID, on: now, dataStore: store))
    }

    // MARK: - Weekly training target

    /// Thursday 2026-10-22 at 08:00; the gregorian week runs Sunday 18th
    /// to Sunday 25th.
    private var thursday: Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 22, hour: 8)) ?? Date()
    }

    private func workoutPlan(profile: UserProfile, trainedThisWeek: Int) -> [DailyReminderEngine.Planned] {
        var settings = DailyReminderSettings.defaults(training: nil)
        settings.slots[.workout]?.isEnabled = true
        let week = calendar.dateInterval(of: .weekOfYear, for: thursday)
        let thisWeek = week.map { (week: $0, count: trainedThisWeek) }
        return DailyReminderEngine.plan(
            settings: settings, trainingWeekdays: [], now: thursday, calendar: calendar
        ) { kind, day in
            DailyReminderScheduler.isAlreadyDone(
                kind, day: day, profile: profile, trainedDays: [], thisWeek: thisWeek, calendar: calendar
            )
        }
    }

    private func day(_ day: Int, hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour)) ?? Date()
    }

    func test_emptyPreferredDays_weeklyTargetMet_skipsWorkoutReminder() {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(daysPerWeek: 3)

        let fired = workoutPlan(profile: profile, trainedThisWeek: 3)
            .map(\.trigger).fireDates(after: thursday, days: 7, calendar: calendar)

        XCTAssertEqual(fired, [25, 26, 27, 28].map { day($0, hour: 17) })
    }

    func test_emptyPreferredDays_weeklyTargetNotMet_remindsEveryDay() {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(daysPerWeek: 3)

        let fired = workoutPlan(profile: profile, trainedThisWeek: 2)
            .map(\.trigger).fireDates(after: thursday, days: 7, calendar: calendar)

        XCTAssertEqual(fired, (22...28).map { day($0, hour: 17) })
    }

    // MARK: - Fasting

    func test_isInsideFast_mealReminderDuringOpenFast_isSkipped() {
        let fast = FastSession(startedAt: sunday(20), targetHours: 16, plan: .sixteen)
        XCTAssertTrue(DailyReminderScheduler.isInsideFast(.breakfast, at: monday(8), fast: fast))
        XCTAssertFalse(DailyReminderScheduler.isInsideFast(.lunch, at: monday(13), fast: fast))
    }

    func test_isInsideFast_endedFastOrNonMeal_isNotSkipped() {
        var fast = FastSession(startedAt: sunday(20), targetHours: 16, plan: .sixteen)
        XCTAssertFalse(DailyReminderScheduler.isInsideFast(.weighIn, at: monday(8), fast: fast))
        fast.endedAt = monday(7)
        XCTAssertFalse(DailyReminderScheduler.isInsideFast(.breakfast, at: monday(8), fast: fast))
    }

    func test_weeklyTargetMet_trainPickedInEveningClose_stillReminds() {
        var profile = UserProfile.fresh
        profile.trainingPreferences = TrainingPreferences(daysPerWeek: 3)
        let week = calendar.dateInterval(of: .weekOfYear, for: thursday)
        let done = DailyReminderScheduler.isAlreadyDone(
            .workout, day: thursday, profile: profile, trainedDays: [],
            thisWeek: week.map { (week: $0, count: 3) }, plannedRest: false, calendar: calendar
        )
        XCTAssertFalse(done)
    }
}
