import XCTest
@testable import Peptide

/// Pins when a reminder counts as let pass, and that nothing but a
/// meal, weigh-in or workout reminder is ever judged.
@MainActor
final class IgnoredReminderEngineTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    /// 2026-11-`day` at `hour`:`minute`, Stockholm.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 11) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute)) ?? Date()
    }

    private let sevenAM = DailyReminderSettings.Slot(isEnabled: true, hour: 7, minute: 0)

    /// A 07:00 weigh-in ring on each of `days` in November.
    private func log(days: ClosedRange<Int>, planned: Int = 7 * 60) -> IgnoredReminderEngine.Log {
        IgnoredReminderEngine.Log(rings: days.map { .init(kind: .weighIn, date: date($0, 7), planned: planned) })
    }

    private func suggestion(
        _ log: IgnoredReminderEngine.Log,
        logs: [Date],
        slot: DailyReminderSettings.Slot? = nil,
        now: Date? = nil
    ) -> IgnoredReminderEngine.Suggestion? {
        IgnoredReminderEngine.suggestion(
            for: .weighIn, slot: slot ?? sevenAM, log: log, logs: logs,
            now: now ?? date(8, 6), calendar: calendar
        )
    }

    // MARK: - Threshold

    func test_sevenIgnored_steadyLaterWeighIn_suggestsMovingThere() {
        let weighIns = (1...7).map { date($0, 8, 45) }
        let result = suggestion(log(days: 1...7), logs: weighIns)
        XCTAssertEqual(result, IgnoredReminderEngine.Suggestion(kind: .weighIn, planned: 420, moveTo: 525))
    }

    func test_sixOfSevenIgnored_oneOpened_stillSuggests() {
        var rings = log(days: 1...7)
        rings.opened = [.init(kind: .weighIn, date: date(4, 7))]
        XCTAssertNotNil(suggestion(rings, logs: []))
    }

    func test_fiveOfSevenIgnored_twoLoggedInWindow_noSuggestion() {
        XCTAssertNil(suggestion(log(days: 1...7), logs: [date(2, 7, 30), date(5, 6, 40)]))
    }

    func test_weighInWithinNinetyMinutes_countsAsAnswered() {
        let weighIns = (1...7).map { date($0, 8, 20) }
        XCTAssertNil(suggestion(log(days: 1...7), logs: weighIns))
    }

    func test_openedOtherKind_doesNotAnswerWeighIn() {
        var rings = log(days: 1...7)
        rings.opened = (1...7).map { .init(kind: .breakfast, date: date($0, 7)) }
        XCTAssertNotNil(suggestion(rings, logs: []))
    }

    // MARK: - Which rings count

    func test_ringsOnPausedDays_areLeftOut() {
        let paused: Set<String> = [DayKey.compact(date(2, 12), calendar: calendar)]
        let result = IgnoredReminderEngine.suggestion(
            for: .weighIn, slot: sevenAM, log: log(days: 1...7), logs: [],
            pausedDayKeys: paused, now: date(8, 6), calendar: calendar
        )
        XCTAssertNil(result, "Six rings left, one short of judging")
    }

    func test_reminderOnlyFiveDaysOld_noSuggestion() {
        XCTAssertNil(suggestion(log(days: 3...7), logs: []))
    }

    func test_ringsAtAnEarlierSetTime_notCounted() {
        var rings = log(days: 1...3, planned: 6 * 60 + 30)
        rings.rings += log(days: 4...7).rings
        XCTAssertNil(suggestion(rings, logs: []))
    }

    func test_dayAlreadyDoneBeforeTheRing_isLeftOut() {
        XCTAssertNil(suggestion(log(days: 1...7), logs: [date(3, 5)]))
    }

    func test_reminderSwitchedOff_noSuggestion() {
        let off = DailyReminderSettings.Slot(isEnabled: false, hour: 7, minute: 0)
        XCTAssertNil(suggestion(log(days: 1...7), logs: [], slot: off))
    }

    func test_ringsOlderThanTheWindow_noSuggestion() {
        XCTAssertNil(suggestion(log(days: 1...7), logs: [], now: date(31, 6, month: 12)))
    }

    func test_weeklyWorkoutIgnoredSevenWeeks_suggests() {
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: 7 * $0, to: date(1, 17)) }
        let weekly = IgnoredReminderEngine.Log(rings: days.map { .init(kind: .workout, date: $0, planned: 17 * 60) })
        let now = calendar.date(byAdding: .day, value: 1, to: days[6]) ?? Date()
        let slot = DailyReminderSettings.Slot(isEnabled: true, hour: 17, minute: 0)
        XCTAssertEqual(
            IgnoredReminderEngine.suggestion(for: .workout, slot: slot, log: weekly, logs: [], now: now, calendar: calendar)?.kind,
            .workout
        )
    }

    // MARK: - Moving

    func test_unsteadyLaterTimes_offersOnlyOffAndKeep() {
        let weighIns = [date(1, 9), date(2, 13), date(3, 17), date(4, 21), date(5, 10)]
        let result = suggestion(log(days: 1...7), logs: weighIns)
        XCTAssertNotNil(result)
        XCTAssertNil(result?.moveTo)
    }

    func test_fewerThanFourLaterLogs_offersNoMove() {
        let result = suggestion(log(days: 1...7), logs: [date(1, 9), date(2, 9), date(3, 9)])
        XCTAssertNotNil(result)
        XCTAssertNil(result?.moveTo)
    }

    func test_logJustAfterMidnight_answersLastNightNotToday() {
        let ring = IgnoredReminderEngine.Ring(kind: .dinner, date: date(2, 23, 30), planned: 1410)
        let yesterday = IgnoredReminderEngine.Ring(kind: .dinner, date: date(1, 23, 30), planned: 1410)
        let afterMidnight = date(2, 0, 30)
        XCTAssertTrue(IgnoredReminderEngine.isAnswered(yesterday, opened: [], logs: [afterMidnight]))
        XCTAssertFalse(IgnoredReminderEngine.wasDoneBefore(ring, logs: [afterMidnight], calendar: calendar))
        XCTAssertTrue(IgnoredReminderEngine.wasDoneBefore(ring, logs: [date(2, 18)], calendar: calendar))
    }

    func test_moving_setsTimeAndKeepsItOn() {
        let settings = DailyReminderSettings.defaults(training: nil)
        let moved = IgnoredReminderEngine.moving(settings, kind: .weighIn, to: 8 * 60 + 30)
        XCTAssertEqual(moved.slot(.weighIn), .init(isEnabled: true, hour: 8, minute: 30))
        XCTAssertEqual(moved.slot(.lunch), settings.slot(.lunch))
    }

    func test_turningOff_keepsTime() {
        let settings = IgnoredReminderEngine.moving(.defaults(training: nil), kind: .lunch, to: 12 * 60)
        let off = IgnoredReminderEngine.turningOff(settings, kind: .lunch)
        XCTAssertEqual(off.slot(.lunch), .init(isEnabled: false, hour: 12, minute: 0))
    }

    // MARK: - Keep

    func test_keep_holdsSuggestionBackThirtyDays() {
        let rings = log(days: 1...7)
        let kept = IgnoredReminderEngine.kept(rings, kind: .weighIn, now: date(8, 6), calendar: calendar)
        XCTAssertNil(suggestion(kept, logs: []))
        let longAgo = IgnoredReminderEngine.kept(rings, kind: .weighIn, now: date(7, 6, month: 10), calendar: calendar)
        XCTAssertNotNil(suggestion(longAgo, logs: []))
    }

    func test_keep_onlyHoldsThatKind() {
        let kept = IgnoredReminderEngine.kept(log(days: 1...7), kind: .lunch, now: date(8, 6), calendar: calendar)
        XCTAssertNotNil(suggestion(kept, logs: []))
    }

    // MARK: - Recording

    func test_replanned_everyDayRepeat_recordsEachRingSince() {
        let plan = [IgnoredReminderEngine.Planned(kind: .weighIn, date: date(1, 7), step: 1, planned: 420)]
        let first = IgnoredReminderEngine.replanned(.init(), plan: plan, now: date(1, 6), calendar: calendar)
        let later = IgnoredReminderEngine.replanned(first, plan: [], now: date(8, 6), calendar: calendar)
        XCTAssertEqual(later.rings.map(\.date), (1...7).map { date($0, 7) })
        XCTAssertTrue(later.pending.isEmpty)
    }

    func test_replanned_switchedOffInBetween_recordsNothingAfter() {
        let plan = [IgnoredReminderEngine.Planned(kind: .weighIn, date: date(1, 7), step: 1, planned: 420)]
        let on = IgnoredReminderEngine.replanned(.init(), plan: plan, now: date(1, 6), calendar: calendar)
        let off = IgnoredReminderEngine.replanned(on, plan: [], now: date(3, 6), calendar: calendar)
        let later = IgnoredReminderEngine.replanned(off, plan: [], now: date(8, 6), calendar: calendar)
        XCTAssertEqual(later.rings.map(\.date), [date(1, 7), date(2, 7)])
    }

    func test_replanned_weeklyAndOneShot_stepRight() {
        let plan = [
            IgnoredReminderEngine.Planned(kind: .workout, date: date(2, 17), step: 7, planned: 1020),
            IgnoredReminderEngine.Planned(kind: .lunch, date: date(3, 12), step: 0, planned: 720),
        ]
        let first = IgnoredReminderEngine.replanned(.init(), plan: plan, now: date(1, 6), calendar: calendar)
        let later = IgnoredReminderEngine.replanned(first, plan: [], now: date(12, 6), calendar: calendar)
        XCTAssertEqual(later.rings.filter { $0.kind == .workout }.map(\.date), [date(2, 17), date(9, 17)])
        XCTAssertEqual(later.rings.filter { $0.kind == .lunch }.map(\.date), [date(3, 12)])
    }

    func test_replanned_acrossDaylightSavingEnd_keepsWallClockTime() {
        let start = calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 7)) ?? Date()
        let plan = [IgnoredReminderEngine.Planned(kind: .weighIn, date: start, step: 1, planned: 420)]
        let first = IgnoredReminderEngine.replanned(.init(), plan: plan, now: start.addingTimeInterval(-3600), calendar: calendar)
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 27, hour: 6)) ?? Date()
        let later = IgnoredReminderEngine.replanned(first, plan: [], now: now, calendar: calendar)
        XCTAssertEqual(later.rings.map { calendar.component(.hour, from: $0.date) }, [7, 7, 7])
    }

    func test_replanned_dropsRingsOlderThanTheWindow() {
        let old = log(days: 1...3)
        let later = IgnoredReminderEngine.replanned(old, plan: [], now: date(29, 6, month: 12), calendar: calendar)
        XCTAssertEqual(later.rings.map(\.date), [date(3, 7)])
    }

    func test_replannedUnheard_dropsDueRingsWithoutCounting() {
        let plan = [IgnoredReminderEngine.Planned(kind: .weighIn, date: date(1, 7), step: 1, planned: 420)]
        let first = IgnoredReminderEngine.replanned(.init(), plan: plan, now: date(1, 6), calendar: calendar)
        let unheard = IgnoredReminderEngine.replannedUnheard(first, plan: plan, now: date(8, 6), calendar: calendar)
        let later = IgnoredReminderEngine.replanned(unheard, plan: [], now: date(9, 6), calendar: calendar)
        XCTAssertTrue(later.rings.isEmpty)
    }

    // MARK: - Doses never take part

    func test_opened_doseSnoozeOrSupplement_isNotRecorded() {
        let ids = [
            "protocol-\(UUID().uuidString)-7-0",
            NotificationService.snoozeIDPrefix + UUID().uuidString,
            NotificationService.dailyIDPrefix + "supplement-480-everyday",
            NotificationService.habitIDPrefix + UUID().uuidString,
        ]
        for id in ids {
            let result = IgnoredReminderEngine.opened(.init(), requestID: id, deliveredAt: date(1, 7), now: date(1, 7), calendar: calendar)
            XCTAssertTrue(result.opened.isEmpty, id)
        }
    }

    func test_opened_weighInReminder_isRecorded() {
        let id = DailyReminderEngine.identifier(kind: .weighIn, triggerKey: "everyday")
        let result = IgnoredReminderEngine.opened(.init(), requestID: id, deliveredAt: date(1, 7), now: date(1, 7), calendar: calendar)
        XCTAssertEqual(result.opened, [.init(kind: .weighIn, date: date(1, 7))])
    }
}
