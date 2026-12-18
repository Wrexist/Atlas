import XCTest
@testable import Peptide

@MainActor
final class WeeklyIntentionStoreTests: XCTestCase {

    private var fileURL: URL!
    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }
    /// Wednesday 2026-12-16 18:00 in Stockholm, ISO week 51.
    private var wednesday: Date {
        stockholm.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 18))!
    }

    override func setUp() {
        super.setUp()
        fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("plans-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: fileURL)
        super.tearDown()
    }

    private func plan(_ count: Int, weeksBack: Int = 0) -> WeeklyIntention {
        let day = stockholm.date(byAdding: .day, value: -7 * weeksBack, to: wednesday)!
        return WeeklyIntention(
            weekKey: WeeklyIntentionEngine.weekKey(for: day, calendar: stockholm),
            weekStart: WeeklyIntentionEngine.week(containing: day, calendar: stockholm)!.lowerBound,
            wish: WeeklyIntention.Wish(kind: .sessions, count: count),
            obstacle: .phoneScrolling,
            planIndex: 1,
            setAt: day
        )
    }

    func test_set_afterRelaunch_readsTheWeeksPlanBack() {
        WeeklyIntentionStore(fileURL: fileURL).set(plan(4))

        let reread = WeeklyIntentionStore(fileURL: fileURL).intention(forWeekOf: wednesday, calendar: stockholm)

        XCTAssertEqual(reread, plan(4).withID(reread?.id))
        XCTAssertEqual(reread?.wish.count, 4)
        XCTAssertEqual(reread?.obstacle, .phoneScrolling)
        XCTAssertEqual(reread?.planIndex, 1)
    }

    func test_set_sameWeekTwice_keepsOnlyTheNewerPlan() {
        let store = WeeklyIntentionStore(fileURL: fileURL)
        store.set(plan(4))
        store.set(plan(3))

        XCTAssertEqual(WeeklyIntentionStore(fileURL: fileURL).intentions.map(\.wish.count), [3])
    }

    func test_set_pastTheKeptWeeks_dropsTheOldest() {
        let store = WeeklyIntentionStore(fileURL: fileURL)
        for weeksBack in (0...WeeklyIntentionStore.keptWeeks).reversed() {
            store.set(plan(3, weeksBack: weeksBack))
        }

        XCTAssertEqual(store.intentions.count, WeeklyIntentionStore.keptWeeks)
        XCTAssertEqual(store.intentions.first?.weekKey, "2026-W51")
    }

    func test_deleteAll_leavesNothingToReload() {
        let store = WeeklyIntentionStore(fileURL: fileURL)
        store.set(plan(4))

        store.deleteAll()

        XCTAssertTrue(WeeklyIntentionStore(fileURL: fileURL).intentions.isEmpty)
    }

    func test_restore_merge_keepsThisDevicesWeekAndAddsTheBackupsOthers() {
        let store = WeeklyIntentionStore(fileURL: fileURL)
        store.set(plan(4))

        store.restore(DeviceLocalBackup.merged(store.intentions, [plan(2), plan(3, weeksBack: 1)], replacing: false, by: \.weekKey))

        XCTAssertEqual(WeeklyIntentionStore(fileURL: fileURL).intentions.map(\.wish.count), [4, 3])
    }

    func test_restore_pastTheKeptWeeks_dropsTheOldest() {
        let store = WeeklyIntentionStore(fileURL: fileURL)

        store.restore((0...WeeklyIntentionStore.keptWeeks).map { plan(3, weeksBack: $0) })

        XCTAssertEqual(WeeklyIntentionStore(fileURL: fileURL).intentions.count, WeeklyIntentionStore.keptWeeks)
        XCTAssertEqual(store.intentions.first?.weekKey, "2026-W51")
    }

    func test_setOutcome_afterRelaunch_readsTheAnswerBack() {
        let store = WeeklyIntentionStore(fileURL: fileURL)
        store.set(plan(4, weeksBack: 1))
        store.set(plan(3))

        store.setOutcome(.partly, forWeekKey: "2026-W50")

        let reread = WeeklyIntentionStore(fileURL: fileURL).intentions
        XCTAssertEqual(reread.map(\.outcome), [nil, .partly])
    }

    func test_load_planSavedBeforeOutcomes_decodesWithoutOne() throws {
        let saved = """
        [{"id":"6F1C2A2E-6E2B-4C55-9C1B-3E0B6D9F4A10","weekKey":"2026-W51","weekStart":787014000,\
        "wish":{"kind":"sessions","count":4},"obstacle":"phoneScrolling","planIndex":1,"setAt":787100000}]
        """
        try Data(saved.utf8).write(to: fileURL)

        let reread = WeeklyIntentionStore(fileURL: fileURL).intentions

        XCTAssertEqual(reread.map(\.weekKey), ["2026-W51"])
        XCTAssertNil(reread.first?.outcome)
    }

    func test_load_outcomeFromANewerBuild_keepsThePlanUnanswered() throws {
        let saved = """
        [{"id":"6F1C2A2E-6E2B-4C55-9C1B-3E0B6D9F4A10","weekKey":"2026-W51","weekStart":787014000,\
        "wish":{"kind":"sessions","count":4},"obstacle":"phoneScrolling","planIndex":1,"setAt":787100000,\
        "outcome":"mostly"}]
        """
        try Data(saved.utf8).write(to: fileURL)

        let reread = WeeklyIntentionStore(fileURL: fileURL).intentions

        XCTAssertEqual(reread.map(\.weekKey), ["2026-W51"])
        XCTAssertNil(reread.first?.outcome)
    }
}

private extension WeeklyIntention {
    /// The same plan under another id, to compare a reread record.
    func withID(_ id: UUID?) -> WeeklyIntention {
        WeeklyIntention(
            id: id ?? self.id, weekKey: weekKey, weekStart: weekStart, wish: wish,
            obstacle: obstacle, planIndex: planIndex, setAt: setAt, outcome: outcome
        )
    }
}
