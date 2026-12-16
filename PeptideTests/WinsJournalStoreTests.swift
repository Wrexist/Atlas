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

    func test_setOneGoodThing_keepsItTrimmed() {
        let store = WinsJournalStore(fileURL: fileURL)
        store.setOneGoodThing(" Dinner with Sara ", on: evening, calendar: stockholm)

        let day = WinsJournalStore(fileURL: fileURL).day(on: evening, calendar: stockholm)
        XCTAssertEqual(day?.oneGoodThing, "Dinner with Sara")
    }

    func test_setOneGoodThing_blank_leavesNoDay() {
        let store = WinsJournalStore(fileURL: fileURL)
        store.setOneGoodThing("Sunny walk", on: evening, calendar: stockholm)
        store.setOneGoodThing("  ", on: evening, calendar: stockholm)

        XCTAssertTrue(WinsJournalStore(fileURL: fileURL).days.isEmpty)
    }

    /// The sheet saves to the day it was opened for, even past midnight.
    func test_setOneGoodThing_onAnEarlierDay_writesThatDay() {
        let store = WinsJournalStore(fileURL: fileURL)
        let afterMidnight = evening.addingTimeInterval(7 * 3600)
        store.setOneGoodThing("Long run", on: evening, calendar: stockholm)

        XCTAssertEqual(store.day(on: evening, calendar: stockholm)?.oneGoodThing, "Long run")
        XCTAssertNil(store.day(on: afterMidnight, calendar: stockholm))
    }

    func test_restore_persistsNewestFirst() {
        var older = WinsDay(day: stockholm.startOfDay(for: evening).addingTimeInterval(-86_400), calendar: stockholm)
        older.savors = [.pump]
        var newer = WinsDay(day: stockholm.startOfDay(for: evening), calendar: stockholm)
        newer.oneGoodThing = "Long run"

        WinsJournalStore(fileURL: fileURL).restore([older, newer])

        XCTAssertEqual(WinsJournalStore(fileURL: fileURL).days.map(\.id), [newer.id, older.id])
    }

    func test_restore_emptyDay_isDropped() {
        let empty = WinsDay(day: stockholm.startOfDay(for: evening), calendar: stockholm)

        WinsJournalStore(fileURL: fileURL).restore([empty])

        XCTAssertTrue(WinsJournalStore(fileURL: fileURL).days.isEmpty)
    }

    /// An older build's day, with `closedAt` and without the newer keys.
    func test_decode_missingAndUnknownKeys_stillReads() throws {
        let json = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","day":0,"oneGoodThing":"Sunny walk","closedAt":60}]"#

        let day = try XCTUnwrap(JSONDecoder().decode([WinsDay].self, from: Data(json.utf8)).first)

        XCTAssertEqual(day.oneGoodThing, "Sunny walk")
        XCTAssertTrue(day.added.isEmpty)
        XCTAssertTrue(day.savors.isEmpty)
        XCTAssertEqual(day.dayKey, HealthJournalEntry.dayKey(for: Date(timeIntervalSinceReferenceDate: 0), calendar: .current))
    }

    func test_decode_dayResultMissing_readsWithoutResult() throws {
        let json = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","day":0,"dayKey":"2001-01-01","oneGoodThing":"Sunny walk"}]"#

        let day = try XCTUnwrap(JSONDecoder().decode([WinsDay].self, from: Data(json.utf8)).first)

        XCTAssertNil(day.dayResult)
        XCTAssertEqual(day.oneGoodThing, "Sunny walk")
    }

    func test_decode_unreadableDayResult_keepsTheRestOfTheDay() throws {
        let json = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","day":0,"oneGoodThing":"Sunny walk","dayResult":{"score":70,"band":"legendary","credits":[]}}]"#

        let day = try XCTUnwrap(JSONDecoder().decode([WinsDay].self, from: Data(json.utf8)).first)

        XCTAssertNil(day.dayResult)
        XCTAssertEqual(day.oneGoodThing, "Sunny walk")
    }

    func test_setDayResult_afterRelaunch_keepsScoreAndCredits() {
        let result = DayResult(
            score: 72,
            band: .strong,
            credits: [DayScoreEngine.PartCredit(part: .protein, credit: 0.9)],
            closedAt: evening
        )
        WinsJournalStore(fileURL: fileURL).setDayResult(result, on: evening, calendar: stockholm)

        let day = WinsJournalStore(fileURL: fileURL).day(on: evening, calendar: stockholm)

        XCTAssertEqual(day?.dayResult, result)
    }

    func test_results_dayNotClosed_isNilInItsPlace() {
        let store = WinsJournalStore(fileURL: fileURL)
        let twoDaysAgo = stockholm.date(byAdding: .day, value: -2, to: evening)!
        let result = DayResult(score: 55, band: .good, credits: [], closedAt: twoDaysAgo)
        store.setDayResult(result, on: twoDaysAgo, calendar: stockholm)

        XCTAssertEqual(store.results(before: evening, count: 3, calendar: stockholm), [nil, result, nil])
        XCTAssertEqual(store.scores(before: evening, calendar: stockholm), [55])
    }

    func test_setComeback_secondClose_keepsTheFirstAward() {
        WinsJournalStore(fileURL: fileURL).setComeback(points: 10, on: evening, calendar: stockholm)
        WinsJournalStore(fileURL: fileURL).setComeback(points: 20, on: evening, calendar: stockholm)

        XCTAssertEqual(WinsJournalStore(fileURL: fileURL).day(on: evening, calendar: stockholm)?.comebackPoints, 10)
    }

    func test_lastClosedDay_skipsTodayAndUnclosedDays() {
        let store = WinsJournalStore(fileURL: fileURL)
        let threeDaysAgo = stockholm.date(byAdding: .day, value: -3, to: evening)!
        let yesterday = stockholm.date(byAdding: .day, value: -1, to: evening)!
        store.setDayResult(DayResult(score: 60, band: .good, credits: [], closedAt: threeDaysAgo), on: threeDaysAgo, calendar: stockholm)
        store.addWin("Walked", on: yesterday, calendar: stockholm)
        store.setDayResult(DayResult(score: 70, band: .strong, credits: [], closedAt: evening), on: evening, calendar: stockholm)

        let last = store.lastClosedDay(before: evening, calendar: stockholm)

        XCTAssertEqual(last, stockholm.startOfDay(for: threeDaysAgo))
    }

    func test_lastClosedDay_neverClosed_isNil() {
        XCTAssertNil(WinsJournalStore(fileURL: fileURL).lastClosedDay(before: evening, calendar: stockholm))
    }

    func test_deleteAll_erasesTheFile() {
        let store = WinsJournalStore(fileURL: fileURL)
        store.addWin("Got outside", on: evening, calendar: stockholm)

        store.deleteAll()

        XCTAssertTrue(store.days.isEmpty)
        XCTAssertTrue(WinsJournalStore(fileURL: fileURL).days.isEmpty)
    }
}
