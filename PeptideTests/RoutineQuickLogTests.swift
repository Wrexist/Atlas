import XCTest
@testable import Peptide

@MainActor
final class RoutineQuickLogTests: XCTestCase {

    override func setUp() {
        super.setUp()
        SwiftDataRepository.shared.configureForTesting()
    }

    override func tearDown() {
        // Release the store so its debounced save can't land in the next test.
        DataStore.current = nil
        SwiftDataRepository.shared.deleteAll()
        super.tearDown()
    }

    func test_habitInbox_keepsOnePressPerHabitOldestFirstAndEmpties() throws {
        let suite = "RoutineQuickLogTests.habits"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let stretch = UUID(), water = UUID()
        let now = Date()

        PendingHabitDoneStore.enqueue(habitID: stretch, at: now, defaults: defaults)
        PendingHabitDoneStore.enqueue(habitID: water, at: now.addingTimeInterval(-60), defaults: defaults)
        PendingHabitDoneStore.enqueue(habitID: stretch, at: now.addingTimeInterval(30), defaults: defaults)

        XCTAssertEqual(PendingHabitDoneStore.drain(defaults: defaults), [
            PendingHabitDoneStore.Press(habitID: water, pressedAt: now.addingTimeInterval(-60)),
            PendingHabitDoneStore.Press(habitID: stretch, pressedAt: now.addingTimeInterval(30)),
        ])
        XCTAssertEqual(PendingHabitDoneStore.drain(defaults: defaults), [])
    }

    func test_habitCatalog_reportsAChangeOnlyWhenTheListChanged() throws {
        let suite = "RoutineQuickLogTests.catalog"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let items = [HabitControlCatalog.Item(id: UUID(), name: "Stretch", symbol: "figure.flexibility")]

        XCTAssertTrue(HabitControlCatalog.publish(items, defaults: defaults))
        XCTAssertFalse(HabitControlCatalog.publish(items, defaults: defaults))
        XCTAssertEqual(HabitControlCatalog.load(defaults: defaults), items)
    }

    func test_markHabitDone_secondPress_leavesTheHabitDone() async {
        let store = DataStore(seedSampleData: false)
        let stretch = Habit(name: "Stretch", iconSymbol: "figure.flexibility", tintHex: 0x6B8AFF)
        store.addHabit(stretch)

        let first = await RoutineQuickLog.markHabitDone(stretch.id, in: store, at: Date())
        let second = await RoutineQuickLog.markHabitDone(stretch.id, in: store, at: Date())

        XCTAssertEqual(first, .done("Stretch"))
        XCTAssertEqual(second, .alreadyDone("Stretch"))
        XCTAssertEqual(store.habitCount(habitId: stretch.id), 1)
    }

    func test_markHabitDone_countedHabit_addsOneTowardTheGoal() async {
        let store = DataStore(seedSampleData: false)
        let water = Habit(name: "Water", iconSymbol: "drop.fill", tintHex: 0x6B8AFF, targetValue: 4)
        store.addHabit(water)

        let result = await RoutineQuickLog.markHabitDone(water.id, in: store, at: Date())

        XCTAssertEqual(result, .counted("Water", value: 1, target: 4))
    }

    func test_markHabitDone_deletedHabit_isMissing() async {
        let store = DataStore(seedSampleData: false)

        let result = await RoutineQuickLog.markHabitDone(UUID(), in: store, at: Date())

        XCTAssertEqual(result, .missing)
    }
}
