import XCTest
@testable import Peptide

/// The minimum day's own part: the medicine or one habit, counted from
/// the day it was picked so days already judged stay as they were.
final class MinimumDayOwnPartTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }()

    private func date(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
    }

    private func key(_ day: Int) -> String { DayKey.compact(date(day), calendar: calendar) }

    private func input(ownDone: Bool?) -> MinimumDayEngine.DayInput {
        .init(mealsLogged: 1, proteinG: 0, proteinTargetG: nil, steps: nil, checkedIn: false, ownPartDone: ownDone)
    }

    private let habit = UUID()

    private func minimum(own since: Int?) -> MinimumDay {
        MinimumDay(parts: [.logFood], metDayKeys: [], ownPart: since.map { .init(habitID: habit, since: key($0)) })
    }

    // MARK: - Met

    func test_ownPartNotDone_dayIsNotMet() {
        XCTAssertFalse(MinimumDayEngine.isMet(input(ownDone: false), minimum: minimum(own: 10), dayKey: key(14)))
    }

    func test_ownPartDone_dayIsMet() {
        XCTAssertTrue(MinimumDayEngine.isMet(input(ownDone: true), minimum: minimum(own: 10), dayKey: key(14)))
    }

    func test_dayBeforeOwnPartWasPicked_isJudgedWithoutIt() {
        XCTAssertTrue(MinimumDayEngine.isMet(input(ownDone: false), minimum: minimum(own: 14), dayKey: key(13)))
    }

    func test_ownPartUnmeasured_neitherCountsForNorAgainst() {
        XCTAssertTrue(MinimumDayEngine.isMet(input(ownDone: nil), minimum: minimum(own: 10), dayKey: key(14)))
    }

    func test_ownPartAlone_canMeetTheDay() {
        let own = MinimumDay(parts: [], metDayKeys: [], ownPart: .init(habitID: nil, since: key(10)))
        XCTAssertTrue(MinimumDayEngine.isMet(input(ownDone: true), minimum: own, dayKey: key(14)))
        XCTAssertFalse(MinimumDayEngine.isMet(input(ownDone: nil), minimum: own, dayKey: key(14)))
    }

    func test_minimumWithoutOwnPart_matchesTheFixedParts() {
        let plain = minimum(own: nil)
        XCTAssertEqual(
            MinimumDayEngine.isMet(input(ownDone: false), minimum: plain, dayKey: key(14)),
            MinimumDayEngine.isMet(input(ownDone: false), parts: plain.parts)
        )
    }

    // MARK: - Picking

    func test_pickingTheSameChoiceAgain_keepsItsStart() {
        let current = MinimumDay.OwnPart(habitID: habit, since: key(3))
        let kept = MinimumDayEngine.ownPart(for: .habit(habit), current: current, on: date(14), calendar: calendar)
        XCTAssertEqual(kept?.since, key(3))
    }

    func test_pickingAnotherChoice_startsToday() {
        let current = MinimumDay.OwnPart(habitID: habit, since: key(3))
        let doses = MinimumDayEngine.ownPart(for: .doses, current: current, on: date(14), calendar: calendar)
        XCTAssertEqual(doses, MinimumDay.OwnPart(habitID: nil, since: key(14)))
    }

    func test_pickingNone_removesTheOwnPart() {
        let current = MinimumDay.OwnPart(habitID: nil, since: key(3))
        XCTAssertNil(MinimumDayEngine.ownPart(for: .off, current: current, on: date(14), calendar: calendar))
    }

    // MARK: - Done

    func test_medicine_oneDoseTakenIsEnough() {
        let doses = MinimumDay.OwnPart(habitID: nil, since: key(1))
        XCTAssertEqual(MinimumDayEngine.ownPartDone(doses, dosesPlanned: 2, dosesTaken: 1, habitDue: false, habitDone: false), true)
        XCTAssertEqual(MinimumDayEngine.ownPartDone(doses, dosesPlanned: 2, dosesTaken: 0, habitDue: false, habitDone: false), false)
        XCTAssertNil(MinimumDayEngine.ownPartDone(doses, dosesPlanned: 0, dosesTaken: 0, habitDue: false, habitDone: false))
    }

    func test_habitNotDue_isUnmeasuredUnlessDoneAnyway() {
        let own = MinimumDay.OwnPart(habitID: habit, since: key(1))
        XCTAssertNil(MinimumDayEngine.ownPartDone(own, dosesPlanned: 0, dosesTaken: 0, habitDue: false, habitDone: false))
        XCTAssertEqual(MinimumDayEngine.ownPartDone(own, dosesPlanned: 0, dosesTaken: 0, habitDue: false, habitDone: true), true)
        XCTAssertEqual(MinimumDayEngine.ownPartDone(own, dosesPlanned: 0, dosesTaken: 0, habitDue: true, habitDone: false), false)
    }

    // MARK: - Coding

    func test_decode_minimumSavedBeforeOwnParts_hasNone() throws {
        let json = Data(#"{"parts":["logFood"],"metDayKeys":["20261201"]}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(MinimumDay.self, from: json).ownPart)
    }

    func test_encodeThenDecode_roundTripsTheOwnPart() throws {
        let minimum = minimum(own: 10)
        XCTAssertEqual(try JSONDecoder().decode(MinimumDay.self, from: JSONEncoder().encode(minimum)), minimum)
    }

    func test_decode_unreadableOwnPart_keepsTheRest() throws {
        let json = Data(#"{"parts":["walk"],"metDayKeys":[],"ownPart":{"kind":"later"}}"#.utf8)
        let decoded = try JSONDecoder().decode(MinimumDay.self, from: json)
        XCTAssertEqual(decoded.parts, [.walk])
        XCTAssertNil(decoded.ownPart)
    }
}
