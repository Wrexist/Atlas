import XCTest
@testable import Peptide

/// The minimum day as the store keeps it, and the monthly freeze spent
/// without a prompt.
@MainActor
final class MinimumDayStoreTests: XCTestCase {

    private let calendar = Calendar.current

    override func setUp() async throws {
        try await super.setUp()
        SwiftDataRepository.shared.configureForTesting()
    }

    /// `DataStore.current` keeps the last store alive, so its debounced
    /// save could land in the next test.
    override func tearDown() async throws {
        DataStore.current = nil
        SwiftDataRepository.shared.deleteAll()
        try await super.tearDown()
    }

    private func noon(daysAgo: Int, from now: Date) -> Date {
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now))!
        return day.addingTimeInterval(12 * 3600)
    }

    private func logLunch(_ store: DataStore, daysAgo: Int, now: Date, proteinG: Int = 40) {
        store.logMealEntry(
            MealEntry(date: noon(daysAgo: daysAgo, from: now), category: .lunch, name: "Lunch",
                      calories: 500, proteinG: proteinG, carbsG: 50, fatG: 15, source: .custom)
        )
    }

    // MARK: - Recording

    func test_recordMinimumDays_metToday_recordsOnce() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        store.setMinimumDayParts([.logFood, .protein])
        store.profile.nutritionTargets = NutritionTargets(calories: 2000, proteinG: 30, carbsG: 200, fatG: 60, fiberG: 25)
        logLunch(store, daysAgo: 0, now: now)

        XCTAssertTrue(store.recordMinimumDays(now: now, stepsOn: { _ in nil }))
        XCTAssertFalse(store.recordMinimumDays(now: now, stepsOn: { _ in nil }))
        XCTAssertEqual(store.minimumDay.metDayKeys, [DayKey.compact(now, calendar: calendar)])
    }

    func test_recordMinimumDays_proteinShort_recordsNothing() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        store.setMinimumDayParts([.logFood, .protein])
        store.profile.nutritionTargets = NutritionTargets(calories: 2000, proteinG: 150, carbsG: 200, fatG: 60, fiberG: 25)
        logLunch(store, daysAgo: 0, now: now)

        XCTAssertFalse(store.recordMinimumDays(now: now, stepsOn: { _ in nil }))
        XCTAssertEqual(store.minimumDaySummary(todaySteps: nil, now: now).status, .start)
    }

    func test_habitPickedToday_judgesYesterdayWithoutIt_andTodayWithIt() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        let habit = Habit(name: "Meds walk", iconSymbol: "checkmark", tintHex: 0x00FF00)
        store.addHabit(habit)
        store.setMinimumDayParts([.logFood])
        store.setMinimumDayOwnPart(.habit(habit.id), now: now)
        logLunch(store, daysAgo: 1, now: now)
        logLunch(store, daysAgo: 0, now: now)

        store.recordMinimumDays(now: now, stepsOn: { _ in nil })
        XCTAssertEqual(store.minimumDay.metDayKeys, [DayKey.compact(noon(daysAgo: 1, from: now), calendar: calendar)])

        store.toggleHabitEntry(habitId: habit.id, on: now)
        store.recordMinimumDays(now: now, stepsOn: { _ in nil })
        XCTAssertTrue(store.minimumDay.metDayKeys.contains(DayKey.compact(now, calendar: calendar)))
    }

    func test_setMinimumDayParts_stricterChoice_keepsRecordedDays() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        store.setMinimumDayParts([.logFood])
        logLunch(store, daysAgo: 1, now: now)
        store.recordMinimumDays(now: now, stepsOn: { _ in nil })

        store.setMinimumDayParts([.checkIn])
        store.recordMinimumDays(now: now, stepsOn: { _ in nil })

        XCTAssertEqual(store.minimumDay.parts, [.checkIn])
        XCTAssertEqual(store.minimumDay.metDayKeys.count, 1)
    }

    func test_minimumDaySummary_walkBelowSteps_isNotMet() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        store.setMinimumDayParts([.logFood, .walk])
        logLunch(store, daysAgo: 0, now: now)

        XCTAssertNotEqual(store.minimumDaySummary(todaySteps: 300, now: now).status, .doneToday)
        XCTAssertEqual(store.minimumDaySummary(todaySteps: 1_200, now: now).status, .doneToday)
    }

    // MARK: - Default parts (E063)

    func test_defaultMinimum_foodAndCheckIn_metWithProteinShortOfTarget() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        store.profile.nutritionTargets = NutritionTargets(calories: 2000, proteinG: 160, carbsG: 200, fatG: 60, fiberG: 25)
        logLunch(store, daysAgo: 0, now: now, proteinG: 60)
        XCTAssertNotEqual(store.minimumDaySummary(todaySteps: nil, now: now).status, .doneToday,
                          "Food alone isn't the default minimum")

        store.logOutcome(OutcomeEntry(date: now, energy: 2, sleepQuality: 2, recovery: 2, mood: 2, focus: 2))

        XCTAssertEqual(store.minimumDay.parts, [.logFood, .checkIn])
        XCTAssertEqual(store.minimumDaySummary(todaySteps: nil, now: now).status, .doneToday)
    }

    func test_savedMinimum_keepsItsPartsUnderTheNewDefault() {
        let store = DataStore(seedSampleData: false)
        store.profile.minimumDay = MinimumDay(parts: [.logFood, .protein], metDayKeys: ["20261130"])

        XCTAssertEqual(store.minimumDay.parts, [.logFood, .protein])
        XCTAssertEqual(store.minimumDay.metDayKeys, ["20261130"])
    }

    // MARK: - Automatic forgiveness

    func test_forgive_mealStreakBrokenByYesterday_spendsFreezeOnYesterday() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        logLunch(store, daysAgo: 2, now: now)
        logLunch(store, daysAgo: 3, now: now)
        XCTAssertEqual(LifestyleDataLogic.mealLoggingStreak(in: store.profile, asOf: now), 0)

        store.forgiveMissedDayIfNeeded(now: now)

        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        XCTAssertTrue(store.profile.streakFreezeDays.contains(DayKey.compact(yesterday, calendar: calendar)))
        XCTAssertEqual(LifestyleDataLogic.mealLoggingStreak(in: store.profile, asOf: now), 3)
    }

    func test_forgive_yesterdaysMealsArriveLater_handsTheFreezeBack() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        logLunch(store, daysAgo: 2, now: now)
        logLunch(store, daysAgo: 3, now: now)
        store.forgiveMissedDayIfNeeded(now: now)
        XCTAssertEqual(store.profile.streakFreezeDays.count, 1)

        logLunch(store, daysAgo: 1, now: now)
        store.forgiveMissedDayIfNeeded(now: now)

        XCTAssertTrue(store.profile.streakFreezeDays.isEmpty)
        XCTAssertEqual(LifestyleDataLogic.mealLoggingStreak(in: store.profile, asOf: now), 3)
    }

    func test_forgive_supplementStreakBrokenByYesterday_spendsFreezeOnYesterday() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        let taken = [2, 3].map {
            SupplementEngine.dayKey(for: calendar.date(byAdding: .day, value: -$0, to: now)!, calendar: calendar)
        }
        store.profile.supplements = [Supplement(name: "Creatine", dose: "5 g", takenDays: taken.sorted())]

        store.forgiveMissedDayIfNeeded(now: now)

        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        XCTAssertTrue(store.profile.streakFreezeDays.contains(DayKey.compact(yesterday, calendar: calendar)))
        XCTAssertEqual(
            SupplementEngine.streak(
                store.profile.supplements[0], now: now, frozenDayKeys: store.profile.streakFreezeDays, calendar: calendar
            ),
            3
        )
    }

    func test_forgive_singleLoggedMealDayBeforeYesterday_spendsNothing() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        logLunch(store, daysAgo: 2, now: now)

        store.forgiveMissedDayIfNeeded(now: now, fasts: [])

        XCTAssertTrue(store.profile.streakFreezeDays.isEmpty, "One logged day isn't worth the month's freeze")
    }

    func test_forgive_fastingStreakBrokenByYesterday_spendsFreezeOnYesterday() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        let fasts = [2, 3].map { daysAgo -> FastSession in
            let end = noon(daysAgo: daysAgo, from: now)
            return FastSession(startedAt: end.addingTimeInterval(-17 * 3600), endedAt: end, targetHours: 16, plan: .sixteen)
        }

        store.forgiveMissedDayIfNeeded(now: now, fasts: fasts)

        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        XCTAssertTrue(store.profile.streakFreezeDays.contains(DayKey.compact(yesterday, calendar: calendar)))
        XCTAssertEqual(
            FastingEngine.currentStreak(fasts, asOf: now, frozenDayKeys: store.profile.streakFreezeDays, calendar: calendar),
            3
        )
    }

    func test_forgive_runTwice_spendsOnce() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        logLunch(store, daysAgo: 2, now: now)
        logLunch(store, daysAgo: 3, now: now)

        store.forgiveMissedDayIfNeeded(now: now)
        store.forgiveMissedDayIfNeeded(now: now)

        XCTAssertEqual(store.profile.streakFreezeDays.count, 1)
    }

    func test_forgive_twoMissedDays_spendsNothing() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        logLunch(store, daysAgo: 3, now: now)
        logLunch(store, daysAgo: 4, now: now)

        store.forgiveMissedDayIfNeeded(now: now, fasts: [])

        XCTAssertTrue(store.profile.streakFreezeDays.isEmpty)
    }

    func test_forgive_nothingToSave_spendsNothing() {
        let store = DataStore(seedSampleData: false)
        let now = Date()
        logLunch(store, daysAgo: 1, now: now)

        store.forgiveMissedDayIfNeeded(now: now, fasts: [])

        XCTAssertTrue(store.profile.streakFreezeDays.isEmpty)
    }

    // MARK: - Sync

    func test_storedProfile_roundTrip_keepsMinimumDay() throws {
        var profile = UserProfile.fresh
        profile.minimumDay = MinimumDay(parts: [.walk, .checkIn], metDayKeys: ["20261201", "20261202"])

        let roundTripped = try StoredProfile.make(from: profile).toUserProfile()

        XCTAssertEqual(roundTripped.minimumDay, profile.minimumDay)
    }

    func test_rebasing_dayRecordedHere_keepsPartsChosenElsewhere_andBothDays() {
        var baseline = UserProfile.fresh
        baseline.minimumDay = MinimumDay(parts: [.logFood, .protein], metDayKeys: ["20261130"])
        var local = baseline
        local.minimumDay?.metDayKeys.insert("20261201")
        var remote = baseline
        remote.minimumDay = MinimumDay(parts: [.walk], metDayKeys: ["20261130", "20261129"])

        let merged = ProfileMergeEngine.rebasing(local: local, baseline: baseline, remote: remote)

        XCTAssertEqual(merged.minimumDay?.parts, [.walk])
        XCTAssertEqual(merged.minimumDay?.metDayKeys, ["20261129", "20261130", "20261201"])
    }

    func test_rebasing_firstRecordHere_doesNotOverrideRemoteChoice() {
        let baseline = UserProfile.fresh
        var local = baseline
        local.minimumDay = MinimumDay(parts: MinimumDay.default.parts, metDayKeys: ["20261201"])
        var remote = baseline
        remote.minimumDay = MinimumDay(parts: [.checkIn], metDayKeys: [])

        let merged = ProfileMergeEngine.rebasing(local: local, baseline: baseline, remote: remote)

        XCTAssertEqual(merged.minimumDay?.parts, [.checkIn])
        XCTAssertEqual(merged.minimumDay?.metDayKeys, ["20261201"])
    }

    func test_reconcile_unionsMetDays_keepsPrimaryParts() {
        var primary = UserProfile.fresh
        primary.minimumDay = MinimumDay(parts: [.walk], metDayKeys: ["20261201"])
        var other = UserProfile.fresh
        other.minimumDay = MinimumDay(parts: [.logFood], metDayKeys: ["20261130"])

        let merged = ProfileMergeEngine.reconcile(primary, with: other)

        XCTAssertEqual(merged.minimumDay?.parts, [.walk])
        XCTAssertEqual(merged.minimumDay?.metDayKeys, ["20261130", "20261201"])
    }
}
