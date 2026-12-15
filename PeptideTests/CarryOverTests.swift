import XCTest
@testable import Peptide

/// "Empty your head": the evening close's one line, as the next morning's
/// first Now row, kept on the phone and off the widget.
final class CarryOverTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }()

    private var defaults: UserDefaults!
    private var suiteName = ""

    override func setUp() {
        super.setUp()
        suiteName = "CarryOverTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func dec(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func at(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

    private func morning(note: String? = "Call the dentist") -> NowActionEngine.Input {
        var input = NowActionEngine.Input(
            checkedIn: true,
            weighedIn: true,
            loggedMeals: [.breakfast, .lunch, .dinner],
            mealMinutes: [.breakfast: at(8, 30), .lunch: at(12, 30), .dinner: at(19)],
            weighInMinute: at(7, 30),
            waterDone: true
        )
        input.carryOver = note
        return input
    }

    // MARK: - Store

    func test_noteWrittenInTheEvening_showsNextMorningOnly() {
        CarryOverNote.save("Call the dentist", writtenAt: dec(14, 21, 30), calendar: calendar, defaults: defaults)
        XCTAssertNil(CarryOverNote.text(on: dec(14, 22), calendar: calendar, defaults: defaults))
        XCTAssertEqual(CarryOverNote.text(on: dec(15, 7), calendar: calendar, defaults: defaults), "Call the dentist")
        XCTAssertNil(CarryOverNote.text(on: dec(16, 7), calendar: calendar, defaults: defaults))
    }

    func test_undoAfterTick_bringsTheNoteBackForThatMorning() {
        CarryOverNote.save("Call the dentist", writtenAt: dec(14, 21, 30), calendar: calendar, defaults: defaults)
        CarryOverNote.markDone(defaults: defaults)
        XCTAssertNil(CarryOverNote.text(on: dec(15, 7), calendar: calendar, defaults: defaults))
        CarryOverNote.restore("Call the dentist", on: dec(15, 7), calendar: calendar, defaults: defaults)
        XCTAssertEqual(CarryOverNote.text(on: dec(15, 9), calendar: calendar, defaults: defaults), "Call the dentist")
        XCTAssertNil(CarryOverNote.text(on: dec(16, 7), calendar: calendar, defaults: defaults))
    }

    func test_noteWrittenAfterMidnight_showsTheSameMorning() {
        CarryOverNote.save("Book a haircut", writtenAt: dec(15, 0, 30), calendar: calendar, defaults: defaults)
        XCTAssertEqual(CarryOverNote.text(on: dec(15, 7), calendar: calendar, defaults: defaults), "Book a haircut")
    }

    func test_blankNote_removesTheStoredOne() {
        CarryOverNote.save("Call the dentist", writtenAt: dec(14, 21), calendar: calendar, defaults: defaults)
        CarryOverNote.save("  \n ", writtenAt: dec(14, 21, 5), calendar: calendar, defaults: defaults)
        XCTAssertNil(CarryOverNote.text(on: dec(15, 7), calendar: calendar, defaults: defaults))
    }

    func test_noteText_isTrimmed() {
        CarryOverNote.save("  Call the dentist\n", writtenAt: dec(14, 21), calendar: calendar, defaults: defaults)
        XCTAssertEqual(CarryOverNote.text(on: dec(15, 7), calendar: calendar, defaults: defaults), "Call the dentist")
    }

    func test_markDone_clearsTheNote() {
        CarryOverNote.save("Call the dentist", writtenAt: dec(14, 21), calendar: calendar, defaults: defaults)
        CarryOverNote.markDone(defaults: defaults)
        XCTAssertNil(CarryOverNote.text(on: dec(15, 7), calendar: calendar, defaults: defaults))
    }

    func test_switchOff_hidesAWrittenNote() {
        CarryOverNote.save("Call the dentist", writtenAt: dec(14, 21), calendar: calendar, defaults: defaults)
        defaults.set(false, forKey: CarryOverNote.enabledKey)
        XCTAssertNil(CarryOverNote.text(on: dec(15, 7), calendar: calendar, defaults: defaults))
    }

    func test_reopenedClose_prefillsTonightsNote() {
        CarryOverNote.save("Call the dentist", writtenAt: dec(14, 21), calendar: calendar, defaults: defaults)
        XCTAssertEqual(CarryOverNote.written(at: dec(14, 22), calendar: calendar, defaults: defaults), "Call the dentist")
        XCTAssertNil(CarryOverNote.written(at: dec(15, 21), calendar: calendar, defaults: defaults))
    }

    // MARK: - Now row

    func test_morningWithNote_noteIsTheFirstRow() {
        let first = NowActionEngine.actions(morning(), minute: at(7)).first
        XCTAssertEqual(first?.kind, .carryOver("Call the dentist"))
        XCTAssertEqual(first?.isDue, true)
    }

    func test_noteAheadOfADueDose_staysFirst() {
        var input = morning()
        input.openDoses = [NowActionEngine.Dose(name: "Vyvanse", entryID: UUID(), minute: at(7))]
        XCTAssertEqual(NowActionEngine.actions(input, minute: at(7)).first?.kind, .carryOver("Call the dentist"))
    }

    func test_beforeSixAndAtNoon_noteIsNotShown() {
        let kinds = { (minute: Int) in NowActionEngine.actions(self.morning(), minute: minute).map(\.kind) }
        XCTAssertFalse(kinds(at(5)).contains(.carryOver("Call the dentist")))
        XCTAssertTrue(kinds(at(11, 59)).contains(.carryOver("Call the dentist")))
        XCTAssertFalse(kinds(at(12)).contains(.carryOver("Call the dentist")))
    }

    func test_earlyWeighIn_showsNoteFromItsLeadTime() {
        var input = morning()
        input.weighInMinute = at(5)
        XCTAssertEqual(NowActionEngine.actions(input, minute: at(4, 30)).first?.kind, .carryOver("Call the dentist"))
    }

    func test_noNote_noRow() {
        XCTAssertTrue(NowActionEngine.actions(morning(note: nil), minute: at(7)).isEmpty)
    }

    // MARK: - Widget

    func test_widgetSnapshot_neverShowsTheNote() {
        let snapshot = NowWidgetPublisher.snapshot(for: morning(), on: dec(15, 7), calendar: calendar)
        XCTAssertFalse(snapshot.items.contains { $0.title == "Call the dentist" })
    }
}
