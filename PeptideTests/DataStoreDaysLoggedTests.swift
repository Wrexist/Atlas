import XCTest
@testable import Peptide

/// Profile's "Days logged": any log counts, each day once.
@MainActor
final class DataStoreDaysLoggedTests: XCTestCase {

    private func makeDataStore() -> DataStore {
        SwiftDataRepository.shared.configureForTesting()
        return DataStore(seedSampleData: false)
    }

    /// Far enough back that seeded or default data can't share the day.
    private func longAgo(_ days: Int, hour: Int = 12) -> Date {
        let day = Calendar.current.date(byAdding: .day, value: -400 - days, to: Date())!
        return Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
    }

    private func meal(at date: Date) -> MealEntry {
        MealEntry(date: date, category: .lunch, name: "Chicken and rice", calories: 640,
                  proteinG: 48, carbsG: 70, fatG: 14, source: .manual)
    }

    func test_mealAndWeighInOnOneDay_countOnce() {
        let store = makeDataStore()
        let before = store.daysLogged
        store.logMealEntry(meal(at: longAgo(0, hour: 8)))
        store.logWeight(kg: 82, date: longAgo(0, hour: 20))
        XCTAssertEqual(store.daysLogged, before + 1)
    }

    func test_weighInAndHabitOnSeparateDays_countEach() {
        let store = makeDataStore()
        let before = store.daysLogged
        let habit = Habit(name: "Read", iconSymbol: "book.fill", tintHex: 0x6B8AFF)
        store.addHabit(habit)
        store.logWeight(kg: 82, date: longAgo(1))
        store.setHabitEntry(habitId: habit.id, date: Calendar.current.startOfDay(for: longAgo(2)), value: 1)
        XCTAssertEqual(store.daysLogged, before + 2)
    }

    func test_habitAtZero_doesNotCount() {
        let store = makeDataStore()
        let before = store.daysLogged
        let habit = Habit(name: "Read", iconSymbol: "book.fill", tintHex: 0x6B8AFF)
        store.addHabit(habit)
        store.setHabitEntry(habitId: habit.id, date: Calendar.current.startOfDay(for: longAgo(3)), value: 0)
        XCTAssertEqual(store.daysLogged, before)
    }

    func test_checkInAndSupplementOnSeparateDays_countEach() {
        let store = makeDataStore()
        let before = store.daysLogged
        let supplement = Supplement(name: "Creatine")
        store.saveSupplement(supplement)
        store.toggleSupplement(id: supplement.id, on: longAgo(4))
        store.logOutcome(OutcomeEntry(date: longAgo(5), energy: 3, sleepQuality: 3, recovery: 3, mood: 3, focus: 3))
        XCTAssertEqual(store.daysLogged, before + 2)
    }

    // MARK: - Welcome back

    private func daysAgo(_ days: Int, hour: Int = 12) -> Date {
        let day = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        return Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
    }

    func test_welcomeBack_waterOnlyDays_areNotOffered() {
        let store = makeDataStore()
        store.logMealEntry(meal(at: daysAgo(4)))
        store.logWater(fluidOunces: 8, date: daysAgo(1))
        XCTAssertTrue(store.welcomeBackDays().isEmpty)
    }

    func test_welcomeBack_supplementOnlyDays_areNotOffered() {
        let store = makeDataStore()
        let supplement = Supplement(name: "Creatine")
        store.saveSupplement(supplement)
        store.logMealEntry(meal(at: daysAgo(4)))
        store.toggleSupplement(id: supplement.id, on: daysAgo(1))
        XCTAssertTrue(store.welcomeBackDays().isEmpty)
    }
}
