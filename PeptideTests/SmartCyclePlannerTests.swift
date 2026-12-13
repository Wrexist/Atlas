import XCTest
@testable import Peptide

final class SmartCyclePlannerTests: XCTestCase {

    // MARK: - Wrapping-up

    func test_wrappingUp_surfacesInLastFiveDays() {
        let proto = makeProtocol(daysAgo: 8 * 7 - 3, weeks: 8) // ~3 days remaining
        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: [])
        XCTAssertTrue(result.contains { if case .cycleWrappingUp = $0.kind { return true } else { return false } })
    }

    func test_wrappingUp_doesNotFireMidCycle() {
        let proto = makeProtocol(daysAgo: 14, weeks: 8) // 6 weeks remaining
        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: [])
        XCTAssertFalse(result.contains { if case .cycleWrappingUp = $0.kind { return true } else { return false } })
    }

    // MARK: - Idle / pause

    func test_idle_recommendsPauseAfterSevenDryDays() {
        let proto = makeProtocol(daysAgo: 30, weeks: 12)
        // No completed entries in the last 7 days.
        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: [])
        XCTAssertTrue(result.contains { if case .considerPausing = $0.kind { return true } else { return false } })
    }

    func test_idle_doesNotFireWhenRecentEntriesExist() {
        let proto = makeProtocol(daysAgo: 30, weeks: 12)
        let entries = [
            entry(for: proto, daysAgo: 1, completed: true),
            entry(for: proto, daysAgo: 3, completed: true),
        ]
        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: entries)
        XCTAssertFalse(result.contains { if case .considerPausing = $0.kind { return true } else { return false } })
    }

    func test_idle_weeklyProtocolLoggedEveryWeek_doesNotSuggestPausing() {
        // Due once a week on today's weekday, logged every time. It's past
        // 08:00 and today's dose isn't logged yet, while last week's 08:00
        // dose sits just over 7 days back.
        let weekday = calendar.component(.weekday, from: now)
        let isoDay = weekday == 1 ? 7 : weekday - 1
        let weekly = ProtocolSchedule(daysOfWeek: [isoDay], timesPerDay: 1, preferredTimes: ["8:00 AM"])
        let proto = makeProtocol(daysAgo: 28, weeks: 12, schedule: weekly, today: now, calendar: calendar)
        let entries = [28, 21, 14, 7].map {
            entry(for: proto, daysAgo: $0, completed: true, hour: 8, today: now, calendar: calendar)
        }

        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: entries, today: now, calendar: calendar)

        XCTAssertFalse(result.contains { if case .considerPausing = $0.kind { return true } else { return false } })
    }

    func test_idle_tenDayIntervalBetweenDoses_doesNotSuggestPausing() {
        let interval = ProtocolSchedule(daysOfWeek: [], timesPerDay: 1, preferredTimes: ["8:00 AM"], intervalDays: 10)
        let proto = makeProtocol(daysAgo: 28, weeks: 12, schedule: interval, today: now, calendar: calendar)
        // Due 28, 18 and 8 days ago; each logged.
        let entries = [28, 18, 8].map {
            entry(for: proto, daysAgo: $0, completed: true, hour: 8, today: now, calendar: calendar)
        }

        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: entries, today: now, calendar: calendar)

        XCTAssertFalse(result.contains { if case .considerPausing = $0.kind { return true } else { return false } })
    }

    // MARK: - Wrapping-up boundaries

    // `cycleEndDay` is measured in the device calendar, so these use it too.
    func test_wrappingUp_onTheCycleEndDay_isNotSuggested() {
        let proto = makeProtocol(daysAgo: 8 * 7, weeks: 8)
        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: [])
        XCTAssertFalse(result.contains { if case .cycleWrappingUp = $0.kind { return true } else { return false } })
    }

    func test_wrappingUp_dayBeforeTheEnd_saysTomorrow() {
        let proto = makeProtocol(daysAgo: 8 * 7 - 1, weeks: 8)
        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: [])
        XCTAssertTrue(result.contains { $0.kind == .cycleWrappingUp(daysRemaining: 1) })
    }

    func test_idle_washoutWeekTwo_doesNotSuggestPausing() {
        // 4 on / 4 off, started 6 weeks ago: day 15 of the wash-out, with
        // the last dose logged at the end of the on-phase.
        let proto = makeProtocol(daysAgo: 42, weeks: 4, washoutWeeks: 4)
        let entries = [entry(for: proto, daysAgo: 15, completed: true)]
        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: entries)
        XCTAssertFalse(result.contains { if case .considerPausing = $0.kind { return true } else { return false } })
    }

    func test_wrappingUp_washoutProtocol_announcesTheWashoutInLaterCycles() {
        // 4 on / 2 off, started 67 days ago: cycle 2, 3 days before its wash-out.
        let proto = makeProtocol(daysAgo: 6 * 7 + 4 * 7 - 3, weeks: 4, washoutWeeks: 2)
        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: [])
        XCTAssertTrue(result.contains { if case .washoutStarting = $0.kind { return true } else { return false } })
        XCTAssertFalse(result.contains { if case .cycleWrappingUp = $0.kind { return true } else { return false } })
    }

    // MARK: - Decaying compliance

    func test_decayingCompliance_recommendsShorterCycle() {
        // 50 days into a 56-day cycle, so the cycle's midpoint (day 28,
        // i.e. 22 days ago) is safely in the past.
        //
        // This used to start the protocol 28 days ago and was asserting
        // something the engine cannot produce: the engine splits on the
        // *cycle's* midpoint, and for an 8-week cycle begun 28 days ago
        // that midpoint is today — every entry landed in the first half,
        // the second half was empty, and the `secondHalf.count >= 10`
        // guard correctly returned nil. The rule needs a cycle that has
        // actually entered its second half, not one standing on the line.
        let proto = makeProtocol(daysAgo: 50, weeks: 8)
        // First half (days 40-49 ago): 10 entries, all completed.
        // Second half (days 12-21 ago): 10 entries, only 4 completed.
        var entries: [ProtocolEntry] = []
        for i in 0..<10 {
            entries.append(entry(for: proto, daysAgo: 49 - i, completed: true))
        }
        for i in 0..<10 {
            entries.append(entry(for: proto, daysAgo: 21 - i, completed: i < 4))
        }
        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: entries)
        XCTAssertTrue(result.contains {
            if case .shortenNextCycle(let cur, let suggested) = $0.kind {
                return cur == 8 && suggested == 6
            }
            return false
        })
    }

    // MARK: - Off-cycle ready

    func test_offCycle_surfacesOncePastRestWindow() {
        // 8-week cycle that ended 5 weeks ago — well past the 4-week
        // (50%) recommended rest window.
        let proto = makeProtocol(
            daysAgo: 8 * 7 + 5 * 7,
            weeks: 8,
            status: .completed
        )
        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: [])
        XCTAssertTrue(result.contains { if case .offCycleReady = $0.kind { return true } else { return false } })
    }

    func test_offCycle_completed120DaysPastEnd_isNotSuggested() {
        let proto = makeProtocol(daysAgo: 8 * 7 + 120, weeks: 8, status: .completed)
        let result = SmartCyclePlanner.suggestions(protocols: [proto], entries: [])
        XCTAssertFalse(result.contains { if case .offCycleReady = $0.kind { return true } else { return false } })
    }

    func test_offCycle_onlyTheMostRecentCompletedProtocolIsSuggested() {
        let older = makeProtocol(daysAgo: 8 * 7 + 40, weeks: 8, status: .completed)
        let newer = makeProtocol(daysAgo: 8 * 7 + 35, weeks: 8, status: .completed)
        let result = SmartCyclePlanner.suggestions(protocols: [older, newer], entries: [])
        let offCycle = result.filter { if case .offCycleReady = $0.kind { return true } else { return false } }
        XCTAssertEqual(offCycle.map(\.protocolID), [newer.id])
    }

    func test_shiftDoseTime_todaysLaterDoseNotYetDue_isNotAMiss() {
        // The planner keys slots in the device's zone, so the fixture does too.
        let local = Calendar.current
        let noon = local.date(from: DateComponents(year: 2026, month: 1, day: 14, hour: 12))!
        let twiceDaily = ProtocolSchedule(
            daysOfWeek: [1, 2, 3, 4, 5, 6, 7], timesPerDay: 2, preferredTimes: ["8:00 AM", "8:00 PM"]
        )
        let proto = makeProtocol(daysAgo: 30, weeks: 12, schedule: twiceDaily, today: noon, calendar: local)
        let mornings = (0...5).map { entry(for: proto, daysAgo: $0, completed: true, hour: 8, today: noon, calendar: local) }
        let evenings = (1...5).map {
            entry(for: proto, daysAgo: $0, completed: $0 != 3, hour: 20, today: noon, calendar: local)
        }
        let tonight = entry(for: proto, daysAgo: 0, completed: false, hour: 20, today: noon, calendar: local)

        let result = SmartCyclePlanner.suggestions(
            protocols: [proto], entries: mornings + evenings + [tonight], today: noon, calendar: local
        )

        XCTAssertFalse(result.contains { if case .shiftDoseTime = $0.kind { return true } else { return false } },
                       "Evening adherence is 4 of 5 once tonight's pending dose is left out")
    }

    func test_suggestionID_isStableAcrossRecomputes() {
        let proto = makeProtocol(daysAgo: 30, weeks: 12)
        let first = SmartCyclePlanner.suggestions(protocols: [proto], entries: [])
        let second = SmartCyclePlanner.suggestions(protocols: [proto], entries: [])
        XCTAssertEqual(first.map(\.id), second.map(\.id))
    }

    // MARK: - Confidence ordering

    func test_suggestions_areOrderedByConfidence() {
        // Two protocols: one wrapping up tomorrow (high), one idle 8d (medium)
        let highSignal = makeProtocol(daysAgo: 8 * 7 - 1, weeks: 8)
        let mediumSignal = makeProtocol(daysAgo: 30, weeks: 12)
        let result = SmartCyclePlanner.suggestions(
            protocols: [mediumSignal, highSignal],
            entries: []
        )
        guard result.count >= 2 else {
            return XCTFail("expected at least two suggestions")
        }
        XCTAssertGreaterThanOrEqual(result[0].confidence.rawValue, result[1].confidence.rawValue)
    }

    // MARK: - Helpers

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return c
    }

    /// Wednesday 14 Jan 2026, 12:00 Stockholm time.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 14, hour: 12))!
    }

    private func makeProtocol(
        daysAgo: Int,
        weeks: Int,
        washoutWeeks: Int = 0,
        status: ProtocolStatus = .active,
        schedule: ProtocolSchedule = ProtocolSchedule(
            daysOfWeek: [1, 2, 3, 4, 5, 6, 7],
            timesPerDay: 1,
            preferredTimes: ["8:00 AM"]
        ),
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> PeptideProtocol {
        let start = calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today
        return PeptideProtocol(
            id: UUID(),
            name: "Test \(weeks)w",
            peptides: [MockPeptides.bpc157],
            schedule: schedule,
            cycleLengthWeeks: weeks,
            washoutWeeks: washoutWeeks,
            startDate: start,
            status: status,
            notes: ""
        )
    }

    private func entry(
        for proto: PeptideProtocol,
        daysAgo: Int,
        completed: Bool,
        hour: Int? = nil,
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> ProtocolEntry {
        let reference = hour.flatMap { calendar.date(bySettingHour: $0, minute: 0, second: 0, of: today) } ?? today
        let date = calendar.date(byAdding: .day, value: -daysAgo, to: reference) ?? reference
        let peptide = Peptide(
            name: "Test",
            abbreviation: "TST",
            category: .recovery,
            description: "",
            benefits: [],
            dosageRange: "",
            frequency: "",
            halfLife: "",
            adminRoute: "",
            researchLinks: [],
            imageSystemName: "flask.fill"
        )
        return ProtocolEntry(
            id: UUID(),
            protocolId: proto.id,
            peptide: peptide,
            date: date,
            dose: "1 mg",
            notes: "",
            completed: completed
        )
    }
}
