import XCTest
@testable import Peptide

@MainActor
final class LifestyleDataStoreTests: XCTestCase {

    /// Point the shared repository at a fresh in-memory store before
    /// each test.
    ///
    /// This file was the only `DataStore` suite without a setUp, and the
    /// old comment on `makeStore` explained why it thought it could skip
    /// one: every assertion reads the in-memory `profile` snapshot, so a
    /// real persistence service "doesn't matter". That holds for the
    /// weight and habit cases, which assert on deltas. It does not hold
    /// for `workoutSummary`, which asserts absolute counts for a day —
    /// `DataStore.init` loads whatever the on-disk store already holds,
    /// so workouts left by an earlier test counted toward today's total
    /// and the day-isolation test failed on every run.
    override func setUp() {
        super.setUp()
        SwiftDataRepository.shared.configureForTesting()
    }

    override func tearDown() {
        // Drop the store before wiping the container.
        //
        // `DataStore.init` registers `Self.current = self`, so every
        // `makeStore()` installs a process-wide strong reference that
        // outlives the test method — and with it any 350 ms debounced
        // save that `logWeight` / `logMeal` / `logWater` / `deleteWeight`
        // left pending. That task resolves `repo` to the shared
        // repository, whose container the next `setUp` replaces, so a
        // save queued here could wake inside the *next* test and write
        // this test's profile into its supposedly fresh store: the same
        // cross-test leak the setUp above exists to close, one layer
        // down. Clearing the reference releases the store, and the
        // task's `[weak self]` then makes it a no-op.
        //
        // `handleIdentityChange` cancels the same task for the same
        // reason when the iCloud container swaps underneath it.
        DataStore.current = nil
        SwiftDataRepository.shared.deleteAll()
        super.tearDown()
    }

    private func makeStore() -> DataStore {
        DataStore(seedSampleData: false)
    }

    // MARK: - Weight history

    func test_logWeight_appendsEntry() {
        let store = makeStore()
        let initialCount = store.profile.weightHistory.count
        store.logWeight(kg: 80.5)
        XCTAssertEqual(store.profile.weightHistory.count, initialCount + 1)
        XCTAssertEqual(store.profile.weightHistory.last?.kg, 80.5)
    }

    /// Logging twice on the same calendar day should leave a single entry —
    /// the sparkline shows one point per day, so duplicates would crowd the
    /// trend without conveying real change.
    func test_logWeight_sameDay_replacesExistingEntry() {
        let store = makeStore()
        let today = Date()
        store.logWeight(kg: 80.0, date: today)
        store.logWeight(kg: 80.5, date: today)
        let sameDayEntries = store.profile.weightHistory.filter {
            Calendar.current.isDate($0.date, inSameDayAs: today)
        }
        XCTAssertEqual(sameDayEntries.count, 1)
        XCTAssertEqual(sameDayEntries.first?.kg, 80.5)
    }

    /// Profile showed the stored onboarding weight while Biology showed
    /// the latest weigh-in, so the same person read 172.8 and 172.7 lb.
    func test_currentBodyMetrics_recentWeighIn_replacesStoredWeight() {
        let store = makeStore()
        var metrics = store.profile.bodyMetrics
        metrics.weightKg = 78.4
        store.updateBodyMetrics(metrics)
        store.logWeight(kg: 78.3)
        XCTAssertEqual(store.currentBodyMetrics.weightKg, 78.3)
    }

    func test_saveEditedBodyMetrics_changedWeight_logsWeighIn() {
        let store = makeStore()
        store.logWeight(kg: 78.3)
        var edited = store.currentBodyMetrics
        edited.weightKg = 77
        store.saveEditedBodyMetrics(edited)
        XCTAssertEqual(store.currentBodyMetrics.weightKg, 77)
        XCTAssertEqual(store.profile.weightHistory.last?.kg, 77)
    }

    func test_saveEditedBodyMetrics_unchangedWeight_addsNoWeighIn() {
        let store = makeStore()
        store.logWeight(kg: 78.3, date: Date().addingTimeInterval(-86_400))
        let count = store.profile.weightHistory.count
        var edited = store.currentBodyMetrics
        edited.heightCm = 182
        store.saveEditedBodyMetrics(edited)
        XCTAssertEqual(store.profile.weightHistory.count, count)
        XCTAssertEqual(store.profile.bodyMetrics.heightCm, 182)
    }

    func test_logWeight_keepsArraySorted() {
        let store = makeStore()
        let now = Date()
        let twoDaysAgo = Calendar.current.date(byAdding: .day, value: -2, to: now)!
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!

        store.logWeight(kg: 80.0, date: yesterday)
        store.logWeight(kg: 80.5, date: now)
        store.logWeight(kg: 79.5, date: twoDaysAgo)

        let dates = store.profile.weightHistory.map(\.date)
        XCTAssertEqual(dates, dates.sorted())
    }

    func test_deleteWeight_removesEntryById() {
        let store = makeStore()
        store.logWeight(kg: 80.0)
        guard let entry = store.profile.weightHistory.last else {
            return XCTFail("expected at least one entry after logWeight")
        }
        store.deleteWeight(id: entry.id)
        XCTAssertFalse(store.profile.weightHistory.contains(where: { $0.id == entry.id }))
    }

    func test_deleteWeighIns_removesEveryEntryThatDayAndKeepsOtherDays() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        // 2025-10-09 12:00 UTC, and the same day from a second device.
        let noon = Date(timeIntervalSince1970: 1_760_011_200)
        let store = makeStore()
        store.profile.weightHistory = [
            WeightEntry(date: noon.addingTimeInterval(-86_400), kg: 80.1),
            WeightEntry(date: noon, kg: 8.04),
            WeightEntry(date: noon.addingTimeInterval(600), kg: 80.4)
        ]

        store.deleteWeighIns(onDayOf: noon, calendar: utc)

        XCTAssertEqual(store.profile.weightHistory.map(\.kg), [80.1])
    }

    // MARK: - Consumption

    func test_consumption_unloggedDay_returnsEmptyBucket() {
        let store = makeStore()
        let bucket = store.consumption(for: Date())
        XCTAssertEqual(bucket.caloriesKcal, 0)
        XCTAssertEqual(bucket.proteinG, 0)
        XCTAssertEqual(bucket.waterOz, 0)
    }

    func test_logMealEntry_accumulatesIntoTodaysBucket() {
        let store = makeStore()
        store.logMealEntry(MealEntry(date: Date(), category: .lunch, name: "Bowl",
                                     calories: 500, proteinG: 30, carbsG: 50, fatG: 20, source: .manual))
        store.logMealEntry(MealEntry(date: Date(), category: .dinner, name: "Steak",
                                     calories: 700, proteinG: 50, carbsG: 60, fatG: 25, source: .manual))
        let bucket = store.consumption(for: Date())
        XCTAssertEqual(bucket.caloriesKcal, 1200)
        XCTAssertEqual(bucket.proteinG, 80)
        XCTAssertEqual(bucket.carbsG, 110)
        XCTAssertEqual(bucket.fatG, 45)
    }

    func test_logWater_accumulatesIntoTodaysBucket() {
        let store = makeStore()
        store.logWater(fluidOunces: 8)
        store.logWater(fluidOunces: 17)
        XCTAssertEqual(store.consumption(for: Date()).waterOz, 25)
    }

    /// Through a night shift the live total runs on from yesterday, and
    /// drops back to the calendar day an hour after the shift. Built on
    /// `Calendar.current` because `DataStore` buckets meals by it.
    func test_liveConsumption_duringNightShift_runsOnFromYesterday() {
        let calendar = Calendar.current
        func at(_ day: Int, _ hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour)) ?? Date()
        }
        let store = makeStore()
        let night = WorkSchedule.Shift(start: 22 * 60, end: 7 * 60, breakStart: nil, breakMinutes: 0)
        var schedule = WorkSchedule.starter()
        schedule.isEnabled = true
        schedule.weekly = Dictionary(uniqueKeysWithValues: (1...7).map { ($0, night) })
        store.profile.workSchedule = schedule
        store.logMealEntry(MealEntry(date: at(19, 20), category: .dinner, name: "Stew",
                                     calories: 800, proteinG: 40, carbsG: 70, fatG: 30, source: .manual))
        store.logMealEntry(MealEntry(date: at(20, 1), category: .snack, name: "Yoghurt",
                                     calories: 200, proteinG: 20, carbsG: 15, fatG: 5, source: .manual))

        let duringShift = store.liveConsumption(now: at(20, 2))
        XCTAssertEqual(duringShift.caloriesKcal, 1000)
        XCTAssertEqual(duringShift.proteinG, 60)

        let afterShift = store.liveConsumption(now: at(20, 12))
        XCTAssertEqual(afterShift.caloriesKcal, 200)
        XCTAssertEqual(afterShift.proteinG, 20)
    }

    // MARK: - Workouts

    /// Plan C: workouts moved from `profile.workoutHistory` (legacy
    /// array on the profile blob) to `StoredWorkoutSession` (SwiftData
    /// rows). The DataStore APIs (logWorkout / deleteWorkout /
    /// workoutSummary) preserve their original signatures — they're
    /// now thin shims over `SwiftDataRepository`. Assertions here
    /// read through `workoutSummary` rather than the deprecated
    /// profile array.
    func test_logWorkout_increasesSummaryCount() {
        let store = makeStore()
        let now = Date()
        XCTAssertEqual(store.workoutSummary().count, 0)

        store.logWorkout(WorkoutEntry(date: now, name: "Push",   sets: 4, reps: 8, durationMinutes: 45))
        store.logWorkout(WorkoutEntry(date: now, name: "Cardio", sets: 0, reps: 0, durationMinutes: 30))

        let summary = store.workoutSummary()
        XCTAssertEqual(summary.count, 2)
        XCTAssertEqual(summary.minutes, 75, "Today's total minutes should sum both sessions")
    }

    func test_deleteWorkout_removesById() {
        let store = makeStore()
        let entry = WorkoutEntry(date: Date(), name: "Push", sets: 4, reps: 8, durationMinutes: 45)
        store.logWorkout(entry)
        XCTAssertEqual(store.workoutSummary().count, 1)

        store.deleteWorkout(id: entry.id)
        XCTAssertEqual(store.workoutSummary().count, 0,
                       "Deletion should drop the row from the WorkoutSession store too")
    }

    /// workoutSummary(for:) only counts sessions on the requested
    /// calendar day — sessions on adjacent days must not bleed in.
    func test_workoutSummary_isolatedToTheRequestedDay() {
        let store = makeStore()
        let now = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        store.logWorkout(WorkoutEntry(date: now,       name: "Push",  sets: 4, reps: 8, durationMinutes: 30))
        store.logWorkout(WorkoutEntry(date: now,       name: "Cardio", sets: 0, reps: 0, durationMinutes: 20))
        store.logWorkout(WorkoutEntry(date: yesterday, name: "Pull",  sets: 4, reps: 8, durationMinutes: 50))

        let today = store.workoutSummary()
        XCTAssertEqual(today.count, 2)
        XCTAssertEqual(today.minutes, 50)

        let prior = store.workoutSummary(for: yesterday)
        XCTAssertEqual(prior.count, 1)
        XCTAssertEqual(prior.minutes, 50)
    }

    // MARK: - Habits

    /// Deleting a habit must take its logged history with it — the
    /// dialog says it can't be undone, so nothing may linger in sync.
    func test_deleteHabit_removesHabitAndItsEntries() {
        let store = makeStore()
        let kept = Habit(name: "Read", iconSymbol: "book.fill", tintHex: 0x6B8AFF)
        let deleted = Habit(name: "Stretch", iconSymbol: "figure.flexibility", tintHex: 0x6B8AFF)
        store.addHabit(kept)
        store.addHabit(deleted)
        store.toggleHabitEntry(habitId: kept.id)
        store.toggleHabitEntry(habitId: deleted.id)

        store.deleteHabit(id: deleted.id)

        XCTAssertFalse(store.profile.habits.contains { $0.id == deleted.id })
        XCTAssertFalse(store.profile.habitEntries.contains { $0.habitId == deleted.id })
        XCTAssertTrue(store.profile.habits.contains { $0.id == kept.id })
        XCTAssertTrue(store.profile.habitEntries.contains { $0.habitId == kept.id })
    }

    /// An over-tap on a countable habit steps back one, and the last
    /// step down clears the day.
    func test_removeOneHabitCount_countableHabit_stepsDownByOne() {
        let store = makeStore()
        let water = Habit(name: "Water", iconSymbol: "drop.fill", tintHex: 0x6B8AFF, targetValue: 4)
        store.addHabit(water)
        for _ in 0..<3 { store.toggleHabitEntry(habitId: water.id) }

        store.removeOneHabitCount(habitId: water.id)
        XCTAssertEqual(store.profile.habitEntries.first { $0.habitId == water.id }?.value, 2)

        store.removeOneHabitCount(habitId: water.id)
        store.removeOneHabitCount(habitId: water.id)
        XCTAssertFalse(store.profile.habitEntries.contains { $0.habitId == water.id })
    }

    func test_toggleHabitEntry_sameDayDuplicateFromSync_unticksBoth() {
        let store = makeStore()
        let stretch = Habit(name: "Stretch", iconSymbol: "figure.flexibility", tintHex: 0x6B8AFF)
        store.addHabit(stretch)
        store.profile.habitEntries += [
            HabitEntry(habitId: stretch.id, date: Date()),
            HabitEntry(habitId: stretch.id, date: Date()),
        ]

        store.toggleHabitEntry(habitId: stretch.id)

        XCTAssertFalse(store.profile.habitEntries.contains { $0.habitId == stretch.id })
    }

    /// A backfilled tap on a day logged under a higher goal adds one
    /// toward that goal instead of reading as finished and wiping the day.
    func test_toggleHabitEntry_pastDayLoggedUnderHigherTarget_addsOneInsteadOfResetting() {
        let store = makeStore()
        let water = Habit(name: "Water", iconSymbol: "drop.fill", tintHex: 0x6B8AFF, targetValue: 10)
        store.addHabit(water)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        store.setHabitEntry(habitId: water.id, date: yesterday, value: 9)
        var lowered = water
        lowered.targetValue = 8
        store.updateHabit(lowered)

        store.toggleHabitEntry(habitId: water.id, on: yesterday)

        let entry = store.profile.habitEntries.first {
            $0.habitId == water.id && Calendar.current.isDate($0.date, inSameDayAs: yesterday)
        }
        XCTAssertEqual(entry?.value, 10)
        XCTAssertEqual(entry?.target, 10)
    }

    /// The time a habit is done is kept, so reminders can learn it; a
    /// day ticked afterwards has no time to keep.
    func test_toggleHabitEntry_keepsWhenTodaysHabitWasDone() {
        let store = makeStore()
        let stretch = Habit(name: "Stretch", iconSymbol: "figure.flexibility", tintHex: 0x6B8AFF)
        let water = Habit(name: "Water", iconSymbol: "drop.fill", tintHex: 0x6B8AFF, targetValue: 2)
        store.addHabit(stretch)
        store.addHabit(water)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()

        store.toggleHabitEntry(habitId: stretch.id)
        store.toggleHabitEntry(habitId: stretch.id, on: yesterday)
        store.toggleHabitEntry(habitId: water.id)
        let halfway = store.profile.habitEntries.first { $0.habitId == water.id }?.loggedAt
        store.toggleHabitEntry(habitId: water.id)

        let stretches = store.profile.habitEntries.filter { $0.habitId == stretch.id }
        XCTAssertNotNil(stretches.first { Calendar.current.isDateInToday($0.date) }?.loggedAt)
        XCTAssertNil(stretches.first { Calendar.current.isDate($0.date, inSameDayAs: yesterday) }?.loggedAt)
        XCTAssertNil(halfway, "a count isn't done until it reaches the target")
        XCTAssertNotNil(store.profile.habitEntries.first { $0.habitId == water.id }?.loggedAt)
    }

    /// Removing one from a finished count drops its done time; setting it
    /// back to the target today keeps one again.
    func test_setHabitEntry_belowTarget_clearsDoneTime() {
        let store = makeStore()
        let water = Habit(name: "Water", iconSymbol: "drop.fill", tintHex: 0x6B8AFF, targetValue: 2)
        store.addHabit(water)
        store.toggleHabitEntry(habitId: water.id)
        store.toggleHabitEntry(habitId: water.id)

        store.setHabitEntry(habitId: water.id, date: Date(), value: 1)
        XCTAssertNil(store.profile.habitEntries.first { $0.habitId == water.id }?.loggedAt)

        store.setHabitEntry(habitId: water.id, date: Date(), value: 2)
        XCTAssertNotNil(store.profile.habitEntries.first { $0.habitId == water.id }?.loggedAt)
    }

    /// One stray tap on a finished "8/8" used to wipe the day to zero.
    func test_toggleHabitEntry_countAtTarget_keepsTheCount() {
        let store = makeStore()
        let water = Habit(name: "Water", iconSymbol: "drop.fill", tintHex: 0x6B8AFF, targetValue: 2)
        store.addHabit(water)
        for _ in 0..<3 { store.toggleHabitEntry(habitId: water.id) }

        XCTAssertEqual(store.habitCount(habitId: water.id), 2)
    }

    /// The tap's Undo puts the count back to what it was before.
    func test_habitTapUndo_restoresThePreviousCount() throws {
        let store = makeStore()
        let water = Habit(name: "Water", iconSymbol: "drop.fill", tintHex: 0x6B8AFF, targetValue: 8)
        store.addHabit(water)
        store.setHabitEntry(habitId: water.id, date: Date(), value: 3)

        let tap = try XCTUnwrap(HabitTapUndo.record(water, on: Date(), in: store) {
            store.toggleHabitEntry(habitId: water.id)
        })
        XCTAssertEqual(tap.previous, 3)
        XCTAssertEqual(tap.current, 4)

        store.setHabitEntry(habitId: water.id, date: tap.day, value: tap.previous)
        XCTAssertEqual(store.habitCount(habitId: water.id), 3)
    }

    /// Undoing a reset brings back the count and the goal the day was
    /// logged under, not the habit's newer goal.
    func test_habitResetUndo_pastDayUnderOlderGoal_restoresCountAndGoal() throws {
        let store = makeStore()
        let water = Habit(name: "Water", iconSymbol: "drop.fill", tintHex: 0x6B8AFF, targetValue: 10)
        store.addHabit(water)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        store.setHabitEntry(habitId: water.id, date: yesterday, value: 7)
        var lowered = water
        lowered.targetValue = 8
        store.updateHabit(lowered)

        let reset = try XCTUnwrap(HabitTapUndo.record(lowered, on: yesterday, in: store) {
            store.setHabitEntry(habitId: water.id, date: yesterday, value: 0)
        })
        XCTAssertEqual(reset.current, 0)
        XCTAssertEqual(reset.target, 10)
        store.setHabitEntry(habitId: water.id, date: reset.day, value: reset.previous, target: reset.target)

        let entry = store.profile.habitEntries.first {
            $0.habitId == water.id && Calendar.current.isDate($0.date, inSameDayAs: yesterday)
        }
        XCTAssertEqual(entry?.value, 7)
        XCTAssertEqual(entry?.target, 10)
    }

    func test_removeOneHabitCount_sameDayDuplicateFromSync_stepsDownFromTheShownCount() {
        let store = makeStore()
        let water = Habit(name: "Water", iconSymbol: "drop.fill", tintHex: 0x6B8AFF, targetValue: 8)
        store.addHabit(water)
        store.profile.habitEntries += [
            HabitEntry(habitId: water.id, date: Date(), value: 3),
            HabitEntry(habitId: water.id, date: Date(), value: 5),
        ]

        store.removeOneHabitCount(habitId: water.id)

        XCTAssertEqual(store.profile.habitEntries.filter { $0.habitId == water.id }.map(\.value), [4])
    }

    /// Starting a workout must not tick Today's "Workout logged" row
    /// before the session is finished.
    func test_workoutSummary_activeSession_isNotCounted() {
        let store = makeStore()
        SwiftDataRepository.shared.upsertWorkoutSession(WorkoutSession(name: "Push", startedAt: Date()))

        let summary = store.workoutSummary()
        XCTAssertEqual(summary.count, 0)
        XCTAssertEqual(summary.minutes, 0)
    }

    /// The weekly check-in reads these dates, so a started-but-unfinished
    /// workout must not count as a training day until it's finished.
    func test_recentWorkoutDates_activeSession_isNotCounted() {
        let store = makeStore()
        let startedAt = Date().addingTimeInterval(-60)
        SwiftDataRepository.shared.upsertWorkoutSession(WorkoutSession(name: "Push", startedAt: startedAt))
        XCTAssertTrue(store.recentWorkoutDates().isEmpty)

        store.logWorkout(WorkoutEntry(date: startedAt, name: "Pull", sets: 4, reps: 8, durationMinutes: 30))
        XCTAssertEqual(store.recentWorkoutDates().count, 1)
    }
}
