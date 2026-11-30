import XCTest
@testable import Peptide

/// Pins the cycle / week math added in audit Library P2.14 — once a
/// user rolls into a second cycle (8-on-4-off, repeated), the bare
/// `weekNumber` is meaningless on its own and the UI needs
/// `cycleNumber` to label "Cycle 2 · Week 3".
@MainActor
final class PeptideProtocolCycleTests: XCTestCase {

    private func makeProtocol(
        startDate: Date,
        cycleLengthWeeks: Int = 8,
        washoutWeeks: Int = 4
    ) -> PeptideProtocol {
        PeptideProtocol(
            id: UUID(),
            name: "Test",
            peptides: [],
            schedule: ProtocolSchedule(daysOfWeek: [1, 2, 3, 4, 5], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: cycleLengthWeeks,
            washoutWeeks: washoutWeeks,
            startDate: startDate,
            status: .active,
            notes: ""
        )
    }

    private func date(weeksAgo weeks: Int) -> Date {
        Calendar.current.date(byAdding: .weekOfYear, value: -weeks, to: Date()) ?? Date()
    }

    // MARK: - Dose

    func test_dose_setOnProtocol_winsOverLegacyCustomScheduleDose() {
        let peptideID = UUID()
        let legacy = ProtocolSchedule(daysOfWeek: [1], timesPerDay: 1, preferredTimes: ["8:00 AM"], customDose: "250 mcg")
        let proto = makeProtocol(startDate: Date(timeIntervalSince1970: 0))
            .with(peptideSchedules: [peptideID: legacy], peptideDoses: [peptideID: "300 mcg"])

        XCTAssertEqual(proto.dose(for: peptideID), "300 mcg")
        XCTAssertEqual(proto.with(peptideDoses: [:]).dose(for: peptideID), "250 mcg")
        XCTAssertEqual(proto.dose(for: UUID()), "")
    }

    func test_peptideDoses_surviveCodableRoundTrip() throws {
        let peptideID = UUID()
        let proto = makeProtocol(startDate: Date(timeIntervalSince1970: 0)).with(peptideDoses: [peptideID: "2 mg"])

        let decoded = try JSONDecoder().decode(PeptideProtocol.self, from: JSONEncoder().encode(proto))

        XCTAssertEqual(decoded.peptideDoses, [peptideID: "2 mg"])
    }

    // MARK: - Equality

    func test_equality_sameIdWithEditedCycleLength_isNotEqual() {
        let original = makeProtocol(startDate: Date(timeIntervalSince1970: 0), cycleLengthWeeks: 8)
        var edited = original
        edited.cycleLengthWeeks = 12

        XCTAssertNotEqual(original, edited)
        XCTAssertEqual(original, original)
    }

    // MARK: - daysRemaining

    func test_daysRemaining_startedToday_countsWholeCalendarDays() {
        let proto = makeProtocol(startDate: Date(), cycleLengthWeeks: 1, washoutWeeks: 0)
        XCTAssertEqual(proto.daysRemaining, 7)
    }

    func test_daysRemaining_secondWashoutCycle_countsToCurrentCycleEnd() {
        // 13 weeks into 8-on / 4-off: cycle 2 began a week ago.
        let proto = makeProtocol(startDate: date(weeksAgo: 13))
        XCTAssertEqual(proto.daysRemaining, 49)
        XCTAssertEqual(proto.cycleProgress, 1.0 / 8.0, accuracy: 0.01)
    }

    // MARK: - cycleNumber

    func test_cycleNumber_isOne_atStart() {
        let proto = makeProtocol(startDate: Date())
        XCTAssertEqual(proto.cycleNumber, 1)
    }

    func test_cycleNumber_isOne_throughFirstFullCycleAndWashout() {
        // 8-week cycle + 4-week washout = 12 calendar weeks per cycle.
        // Week 6 should still be cycle 1, week 11 still cycle 1.
        XCTAssertEqual(makeProtocol(startDate: date(weeksAgo: 6)).cycleNumber, 1)
        XCTAssertEqual(makeProtocol(startDate: date(weeksAgo: 11)).cycleNumber, 1)
    }

    func test_cycleNumber_advancesToTwo_atStartOfSecondCycle() {
        // After 12 full weeks we roll into cycle 2 week 1.
        let proto = makeProtocol(startDate: date(weeksAgo: 12))
        XCTAssertEqual(proto.cycleNumber, 2)
    }

    func test_secondCycle_startsTheDayTheWashoutEnds() {
        // 8 weeks on + 4 weeks off end today, so today is C2 · W1 and
        // the new on-phase measures a full 8 weeks from today.
        let proto = makeProtocol(startDate: date(weeksAgo: 12))
        XCTAssertEqual(proto.cycleNumber, 2)
        XCTAssertEqual(proto.weekNumber, 1)
        XCTAssertEqual(proto.currentCycleStartDay, Calendar.current.startOfDay(for: Date()))
        XCTAssertEqual(proto.daysRemaining, 56)
    }

    func test_singleCycleOnItsLastDay_staysCycleOneFinalWeek() {
        // A protocol without a wash-out runs one cycle and ends. On day
        // 56 of an 8-week cycle it must not read "C2 · W1".
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 9))!
        let proto = makeProtocol(startDate: start, cycleLengthWeeks: 8, washoutWeeks: 0)
        let now = calendar.date(byAdding: .day, value: 56, to: start)!

        XCTAssertEqual(proto.weekNumber(now: now, calendar: calendar), 8)
        XCTAssertEqual(proto.cycleNumber(now: now, calendar: calendar), 1)
    }

    func test_singleCyclePastItsEnd_staysCycleOneFinalWeek() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 9))!
        let proto = makeProtocol(startDate: start, cycleLengthWeeks: 8, washoutWeeks: 0)
        let now = calendar.date(byAdding: .day, value: 63, to: start)!

        XCTAssertEqual(proto.weekNumber(now: now, calendar: calendar), 8)
        XCTAssertEqual(proto.cycleNumber(now: now, calendar: calendar), 1)
    }

    func test_cycleNumber_defaultsToOne_forZeroCycleLength() {
        // Defensive — a malformed protocol with no defined cycle
        // shouldn't divide by zero or report a nonsense number.
        let proto = makeProtocol(startDate: date(weeksAgo: 50), cycleLengthWeeks: 0, washoutWeeks: 0)
        XCTAssertEqual(proto.cycleNumber, 1)
    }

    // MARK: - weekNumber wrap

    func test_weekNumber_wrapsIntoCurrentCycle() {
        // 13 weeks in = cycle 2, week 1.
        let proto = makeProtocol(startDate: date(weeksAgo: 13))
        XCTAssertEqual(proto.cycleNumber, 2)
        XCTAssertEqual(proto.weekNumber, 2,
                       "13 calendar weeks elapsed → week 2 of the second cycle (1-indexed)")
    }

    func test_weekNumber_capsAtCycleLength_withinFirstCycle() {
        let proto = makeProtocol(startDate: date(weeksAgo: 6))
        XCTAssertLessThanOrEqual(proto.weekNumber, proto.cycleLengthWeeks)
    }
}
