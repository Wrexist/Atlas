import XCTest
@testable import Peptide

/// Pins `PeptideProtocol.adherence(entries:days:now:calendar:)`: entries
/// only exist for days the app was opened, so the due count has to come
/// from the schedule or skipped days silently read as 100%.
final class ProtocolAdherenceTests: XCTestCase {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// Wednesday 14 Jan 2026, 20:00 UTC.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 14, hour: 20))!
    }

    private func makeProtocol(startDaysAgo: Int, cycleLengthWeeks: Int = 8, washoutWeeks: Int = 0) -> PeptideProtocol {
        PeptideProtocol(
            id: UUID(),
            name: "Test",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: [1, 2, 3, 4, 5, 6, 7], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: cycleLengthWeeks,
            washoutWeeks: washoutWeeks,
            startDate: calendar.date(byAdding: .day, value: -startDaysAgo, to: now)!,
            status: .active,
            notes: ""
        )
    }

    private func entry(for proto: PeptideProtocol, daysAgo: Int, hour: Int = 8, completed: Bool) -> ProtocolEntry {
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now))!
        return ProtocolEntry(
            id: UUID(),
            protocolId: proto.id,
            peptide: MockPeptides.bpc157,
            date: day.addingTimeInterval(TimeInterval(hour * 3600)),
            dose: "250mcg",
            notes: "",
            completed: completed
        )
    }

    func test_adherence_daysTheAppWasNotOpened_countAsMissed() {
        let proto = makeProtocol(startDaysAgo: 4)
        let entries = [
            entry(for: proto, daysAgo: 4, completed: true),
            entry(for: proto, daysAgo: 2, completed: true),
            entry(for: proto, daysAgo: 0, completed: true)
        ]

        let ratio = proto.adherence(entries: entries, days: 14, now: now, calendar: calendar)

        XCTAssertEqual(ratio ?? -1, 3.0 / 5.0, accuracy: 0.0001)
    }

    func test_stackStats_otherProtocolsAndMissedDays_areScopedToTheStack() {
        let proto = makeProtocol(startDaysAgo: 4)
        let finished = makeProtocol(startDaysAgo: 40)
        let entries = [
            entry(for: proto, daysAgo: 4, completed: true),
            entry(for: proto, daysAgo: 2, completed: true),
            entry(for: proto, daysAgo: 0, completed: true),
            entry(for: finished, daysAgo: 30, completed: true)
        ]

        let stats = CycleCardModel.stackStats(protocols: [proto], entries: entries, now: now, calendar: calendar)

        XCTAssertEqual(stats.dosesLogged, 3, "Doses from protocols outside the stack must not count")
        XCTAssertEqual(stats.adherencePercent, 60, "Unlogged scheduled days count as missed")
    }

    func test_adherence_todaysDoseNotYetDue_isNotAMiss() {
        let proto = makeProtocol(startDaysAgo: 0)
        let entries = [entry(for: proto, daysAgo: 0, hour: 21, completed: false)]

        XCTAssertNil(proto.adherence(entries: entries, days: 14, now: now, calendar: calendar))
    }

    func test_adherence_window_ignoresDaysBeforeItStarts() {
        let proto = makeProtocol(startDaysAgo: 30)
        let entries = (0..<14).map { entry(for: proto, daysAgo: $0, completed: true) }

        let ratio = proto.adherence(entries: entries, days: 14, now: now, calendar: calendar)

        XCTAssertEqual(ratio ?? -1, 1.0, accuracy: 0.0001)
    }

    func test_adherence_unopenedWashoutDays_areNotMissed() {
        let proto = makeProtocol(startDaysAgo: 13, cycleLengthWeeks: 1, washoutWeeks: 1)
        let entries = (7...13).map { entry(for: proto, daysAgo: $0, completed: true) }

        let ratio = proto.adherence(entries: entries, days: 14, now: now, calendar: calendar)

        XCTAssertEqual(ratio ?? -1, 1.0, accuracy: 0.0001)
    }

    func test_adherence_daysPausedBeforeResuming_areNotMissed() {
        var proto = makeProtocol(startDaysAgo: 10)
        let pauseStart = calendar.date(byAdding: .day, value: -7, to: now)!
        let resume = calendar.date(byAdding: .day, value: -1, to: now)!
        proto.pausedIntervals = [DateInterval(start: pauseStart, end: resume)]
        let entries = [10, 9, 8, 0].map { entry(for: proto, daysAgo: $0, completed: true) }

        let ratio = proto.adherence(entries: entries, days: 14, now: now, calendar: calendar)

        XCTAssertEqual(ratio ?? -1, 1.0, accuracy: 0.0001)
    }

    func test_adherence_pausedSinceMissedDays_keepsMissesFromWhileActive() {
        var proto = makeProtocol(startDaysAgo: 6)
        proto.status = .paused
        proto.recordStatusChange(from: .active, at: calendar.date(byAdding: .day, value: -2, to: now)!)
        let entries = [6, 5].map { entry(for: proto, daysAgo: $0, completed: true) }

        let ratio = proto.adherence(entries: entries, days: 14, now: now, calendar: calendar)

        XCTAssertEqual(ratio ?? -1, 2.0 / 4.0, accuracy: 0.0001,
                       "Days 4 and 3 ago were due while active and must stay missed after pausing")
    }

    func test_adherence_completedProtocol_countsMissesUpToItsLastEntry() {
        var proto = makeProtocol(startDaysAgo: 10)
        proto.status = .completed
        let entries = [10, 8, 6].map { entry(for: proto, daysAgo: $0, completed: true) }

        let ratio = proto.adherence(entries: entries, days: 14, now: now, calendar: calendar)

        XCTAssertEqual(ratio ?? -1, 3.0 / 5.0, accuracy: 0.0001,
                       "Unopened days before completion are misses; days after it are not due")
    }

    func test_recordStatusChange_pauseThenResume_recordsOnePause() {
        var proto = makeProtocol(startDaysAgo: 10)
        let pausedAt = calendar.date(byAdding: .day, value: -5, to: now)!

        proto.status = .paused
        proto.recordStatusChange(from: .active, at: pausedAt)
        XCTAssertEqual(proto.pausedSince, pausedAt)
        XCTAssertTrue(proto.wasPaused(on: now, calendar: calendar))

        proto.status = .active
        proto.recordStatusChange(from: .paused, at: now)

        XCTAssertNil(proto.pausedSince)
        XCTAssertEqual(proto.pausedIntervals, [DateInterval(start: pausedAt, end: now)])
        XCTAssertTrue(proto.wasPaused(on: calendar.date(byAdding: .day, value: -3, to: now)!, calendar: calendar))
        XCTAssertFalse(proto.wasPaused(on: calendar.date(byAdding: .day, value: -6, to: now)!, calendar: calendar))
    }

    func test_stampLegacyPause_pausedBeforePauseHistory_datesItFromTheDayAfterTheLastDose() {
        var proto = makeProtocol(startDaysAgo: 10)
        proto.status = .paused
        let entries = [
            entry(for: proto, daysAgo: 10, completed: true),
            entry(for: proto, daysAgo: 9, completed: true),
            entry(for: proto, daysAgo: 8, completed: true)
        ]

        XCTAssertTrue(proto.stampLegacyPause(entries: entries, fallbackStart: .distantPast, now: now, calendar: calendar))
        proto.status = .active
        proto.recordStatusChange(from: .paused, at: now)

        let dayAfterLastDose = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: now))!
        XCTAssertEqual(proto.pausedIntervals.first?.start, dayAfterLastDose)
        XCTAssertFalse(proto.wasPaused(on: calendar.date(byAdding: .day, value: -8, to: now)!, calendar: calendar))
        XCTAssertEqual(proto.adherence(entries: entries, days: 14, now: now, calendar: calendar) ?? -1, 1.0, accuracy: 0.0001)
    }

    func test_stampLegacyPause_noDoseLogged_datesItFromTheStart() {
        var proto = makeProtocol(startDaysAgo: 10)
        proto.status = .paused

        XCTAssertTrue(proto.stampLegacyPause(entries: [], fallbackStart: .distantPast, now: now, calendar: calendar))

        XCTAssertEqual(proto.pausedSince, proto.startDate)
    }

    func test_stampLegacyPause_pauseAlreadyRecorded_changesNothing() {
        var proto = makeProtocol(startDaysAgo: 10)
        let pausedAt = calendar.date(byAdding: .day, value: -3, to: now)!
        proto.status = .paused
        proto.recordStatusChange(from: .active, at: pausedAt)

        XCTAssertFalse(proto.stampLegacyPause(entries: [], fallbackStart: .distantPast, now: now, calendar: calendar))
        XCTAssertEqual(proto.pausedSince, pausedAt)
    }

    func test_pauseHistory_survivesCodableRoundTrip() throws {
        var proto = makeProtocol(startDaysAgo: 10)
        let pauseStart = calendar.date(byAdding: .day, value: -7, to: now)!
        proto.pausedIntervals = [DateInterval(start: pauseStart, end: now)]

        let decoded = try JSONDecoder().decode(PeptideProtocol.self, from: JSONEncoder().encode(proto))

        XCTAssertEqual(decoded.pausedIntervals, proto.pausedIntervals)
        XCTAssertNil(decoded.pausedSince)
    }

    func test_currentCycleLastDay_eightWeekCycle_isTheDayBeforeEndDate() {
        let local = Calendar.current
        let proto = PeptideProtocol(
            id: UUID(),
            name: "Test",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: [1, 2, 3, 4, 5, 6, 7], timesPerDay: 1, preferredTimes: ["8:00 AM"]),
            cycleLengthWeeks: 8,
            startDate: local.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 9))!,
            status: .active,
            notes: ""
        )

        XCTAssertEqual(proto.currentCycleLastDay, local.date(from: DateComponents(year: 2026, month: 2, day: 25))!)
    }
}
