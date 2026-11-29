import XCTest
@testable import Peptide

/// The diary deletes at once and offers Undo, so Undo has to bring the
/// meal back whole: same id, same day totals.
@MainActor
final class MealDiaryUndoTests: XCTestCase {

    private func makeDataStore() -> DataStore {
        SwiftDataRepository.shared.configureForTesting()
        return DataStore(seedSampleData: false)
    }

    private func lunch(at date: Date = Date()) -> MealEntry {
        MealEntry(date: date, category: .lunch, name: "Chicken and rice", calories: 640,
                  proteinG: 48, carbsG: 70, fatG: 14, source: .manual)
    }

    func test_deleteThenRestore_bringsBackTheEntryAndTotals() throws {
        let store = makeDataStore()
        let entry = lunch()
        store.logMealEntry(entry)
        let before = store.consumption(for: entry.date)

        let deleted = try XCTUnwrap(store.unlogMealEntry(id: entry.id))
        XCTAssertEqual(store.consumption(for: entry.date).caloriesKcal, before.caloriesKcal - entry.calories)

        store.restoreMeal(deleted)

        XCTAssertEqual(store.mealEntries(for: entry.date).map(\.id), [entry.id])
        XCTAssertEqual(store.consumption(for: entry.date).caloriesKcal, before.caloriesKcal)
        XCTAssertEqual(store.consumption(for: entry.date).proteinG, before.proteinG)
    }

    func test_restoreTwice_logsTheMealOnce() throws {
        let store = makeDataStore()
        let entry = lunch()
        store.logMealEntry(entry)
        let deleted = try XCTUnwrap(store.unlogMealEntry(id: entry.id))

        store.restoreMeal(deleted)
        store.restoreMeal(deleted)

        XCTAssertEqual(store.mealEntries(for: entry.date).count, 1)
    }

    func test_deleteUnknownID_returnsNil() {
        let store = makeDataStore()
        XCTAssertNil(store.unlogMealEntry(id: UUID()))
    }
}
