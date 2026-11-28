import XCTest
@testable import Peptide

/// The check-in sheet pre-fills only from a recent check-in, so a
/// single Save after a break can't log last month's ratings as today's.
final class OutcomePrefillTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private func october(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: 12)) ?? Date()
    }

    private func entry(on day: Int, energy: Int = 3) -> OutcomeEntry {
        OutcomeEntry(date: october(day), energy: energy, sleepQuality: 3, recovery: 3, mood: 3, focus: 3)
    }

    func test_prefillSource_yesterday_isUsed() {
        let source = OutcomePrefillTests.pick([entry(on: 18, energy: 5)], now: october(19), calendar: calendar)
        XCTAssertEqual(source?.energy, 5)
    }

    func test_prefillSource_twoDaysAgo_isUsed() {
        XCTAssertNotNil(OutcomePrefillTests.pick([entry(on: 17)], now: october(19), calendar: calendar))
    }

    func test_prefillSource_weeksOld_isNil() {
        XCTAssertNil(OutcomePrefillTests.pick([entry(on: 1)], now: october(19), calendar: calendar))
    }

    func test_prefillSource_todaysEntry_isIgnored() {
        XCTAssertNil(OutcomePrefillTests.pick([entry(on: 19)], now: october(19), calendar: calendar))
    }

    func test_prefillSource_severalRecent_picksTheLatest() {
        let source = OutcomePrefillTests.pick([entry(on: 17, energy: 1), entry(on: 18, energy: 4)], now: october(19), calendar: calendar)
        XCTAssertEqual(source?.energy, 4)
    }

    private static func pick(_ history: [OutcomeEntry], now: Date, calendar: Calendar) -> OutcomeEntry? {
        OutcomeEntry.prefillSource(in: history, now: now, calendar: calendar)
    }
}
