import XCTest
@testable import Peptide

@MainActor
final class WinsJournalStoreTests: XCTestCase {

    private var fileURL: URL!
    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }
    /// 2026-12-16 18:00 in Stockholm.
    private var evening: Date {
        stockholm.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 18))!
    }

    override func setUp() {
        super.setUp()
        fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("wins-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: fileURL)
        super.tearDown()
    }

    func test_addWin_afterRelaunch_keepsTheOrderAdded() {
        let store = WinsJournalStore(fileURL: fileURL)
        store.addWin("Took a walk", on: evening, calendar: stockholm)
        store.addWin("  Cooked at home ", on: evening.addingTimeInterval(60), calendar: stockholm)

        let day = WinsJournalStore(fileURL: fileURL).day(on: evening, calendar: stockholm)

        XCTAssertEqual(day?.added.map(\.text), ["Took a walk", "Cooked at home"])
    }

    func test_addWin_blankText_writesNothing() {
        let store = WinsJournalStore(fileURL: fileURL)
        store.addWin("   ", on: evening, calendar: stockholm)

        XCTAssertTrue(store.days.isEmpty)
    }

    func test_removeWin_lastOne_leavesNoDay() throws {
        let store = WinsJournalStore(fileURL: fileURL)
        store.addWin("Stretched", on: evening, calendar: stockholm)
        let id = try XCTUnwrap(store.day(on: evening, calendar: stockholm)?.added.first?.id)

        store.removeWin(id: id, on: evening, calendar: stockholm)

        XCTAssertTrue(WinsJournalStore(fileURL: fileURL).days.isEmpty)
    }

    func test_setSavor_secondPick_replacesTheFirst() {
        let store = WinsJournalStore(fileURL: fileURL)
        store.setSavor(.pump, on: evening, calendar: stockholm)
        store.setSavor(.focus, on: evening, calendar: stockholm)

        XCTAssertEqual(WinsJournalStore(fileURL: fileURL).day(on: evening, calendar: stockholm)?.savors, [.focus])
    }

    func test_setSavor_nil_leavesNoDay() {
        let store = WinsJournalStore(fileURL: fileURL)
        store.setSavor(.energy, on: evening, calendar: stockholm)
        store.setSavor(nil, on: evening, calendar: stockholm)

        XCTAssertTrue(store.days.isEmpty)
    }

    func test_close_withGoodThing_keepsItAndTheTime() {
        let store = WinsJournalStore(fileURL: fileURL)
        store.close(oneGoodThing: " Dinner with Sara ", at: evening, calendar: stockholm)

        let day = WinsJournalStore(fileURL: fileURL).day(on: evening, calendar: stockholm)
        XCTAssertEqual(day?.oneGoodThing, "Dinner with Sara")
        XCTAssertEqual(day?.closedAt, evening)
    }

    func test_close_notAsked_keepsAnEarlierGoodThing() {
        let store = WinsJournalStore(fileURL: fileURL)
        store.close(oneGoodThing: "Sunny walk", at: evening, calendar: stockholm)
        store.close(oneGoodThing: nil, at: evening.addingTimeInterval(600), calendar: stockholm)

        XCTAssertEqual(store.day(on: evening, calendar: stockholm)?.oneGoodThing, "Sunny walk")
    }

    func test_restore_persistsNewestFirst() {
        let older = WinsDay(day: stockholm.startOfDay(for: evening).addingTimeInterval(-86_400), calendar: stockholm)
        var newer = WinsDay(day: stockholm.startOfDay(for: evening), calendar: stockholm)
        newer.oneGoodThing = "Long run"

        WinsJournalStore(fileURL: fileURL).restore([older, newer])

        XCTAssertEqual(WinsJournalStore(fileURL: fileURL).days.map(\.id), [newer.id, older.id])
    }

    func test_deleteAll_erasesTheFile() {
        let store = WinsJournalStore(fileURL: fileURL)
        store.addWin("Got outside", on: evening, calendar: stockholm)

        store.deleteAll()

        XCTAssertTrue(store.days.isEmpty)
        XCTAssertTrue(WinsJournalStore(fileURL: fileURL).days.isEmpty)
    }
}
