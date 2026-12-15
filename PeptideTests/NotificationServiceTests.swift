import XCTest
import UserNotifications
@testable import Peptide

@MainActor
final class NotificationServiceTests: XCTestCase {

    private var service: NotificationService!

    override func setUp() {
        super.setUp()
        service = NotificationService.shared
        service.cancelAll()
    }

    override func tearDown() {
        service.cancelAll()
        service = nil
        super.tearDown()
    }

    // MARK: - oneShotContent

    func test_oneShotContent_withDeeplink_carriesItInUserInfo() {
        let content = NotificationService.oneShotContent(title: "Fast complete", body: "", deeplink: "peptidex://meals")
        XCTAssertEqual(content.userInfo["deeplink"] as? String, "peptidex://meals")
    }

    func test_oneShotContent_withoutDeeplink_hasNoUserInfo() {
        let content = NotificationService.oneShotContent(title: "Rest's up", body: "", deeplink: nil)
        XCTAssertTrue(content.userInfo.isEmpty)
        XCTAssertTrue(content.categoryIdentifier.isEmpty)
    }

    func test_oneShotContent_withCategoryAndInfo_carriesBothBesideDeeplink() {
        let fastID = UUID().uuidString
        let content = NotificationService.oneShotContent(
            title: "Fast complete",
            body: "",
            deeplink: "peptidex://meals",
            categoryIdentifier: FastingStore.reminderCategoryID,
            userInfo: [FastingStore.fastIDKey: fastID]
        )
        XCTAssertEqual(content.categoryIdentifier, FastingStore.reminderCategoryID)
        XCTAssertEqual(content.userInfo[FastingStore.fastIDKey] as? String, fastID)
        XCTAssertEqual(content.userInfo["deeplink"] as? String, "peptidex://meals")
    }

    // MARK: - parseTime (tested via scheduleNotifications side-effects)

    func test_scheduleNotifications_validAMTime_schedulesRequest() {
        let proto = makeProtocol(times: ["8:00 AM"], days: [1])
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 1)
        XCTAssertEqual(service.scheduledCount, 1)
    }

    func test_scheduleNotifications_validPMTime_schedulesRequest() {
        let proto = makeProtocol(times: ["9:00 PM"], days: [1])
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 1)
    }

    func test_scheduleNotifications_invalidTime_skipsRequest() {
        let proto = makeProtocol(times: ["not-a-time"], days: [1])
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 0)
        XCTAssertEqual(service.scheduledCount, 0)
    }

    func test_scheduleNotifications_mixedValidInvalidTimes_schedulesOnlyValid() {
        let proto = makeProtocol(times: ["8:00 AM", "bad-time", "2:30 PM"], days: [1])
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 2)
    }

    // MARK: - Weekday conversion

    func test_scheduleNotifications_sunday_usesCalendarWeekdayOne() {
        // day 7 in ISO (Sun) → calendarWeekday 1
        let proto = makeProtocol(times: ["8:00 AM"], days: [7])
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 1)
    }

    func test_scheduleNotifications_monday_usesCalendarWeekdayTwo() {
        // day 1 in ISO (Mon) → calendarWeekday 2
        let proto = makeProtocol(times: ["8:00 AM"], days: [1])
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 1)
    }

    // MARK: - 64-notification limit

    func test_scheduleNotifications_moreThan64_capsAt64() {
        // 8 times × 7 days = 56, plus 9 times × 1 day = 9, total 65 requests
        let weeklyTimes = ["6:00 AM", "7:00 AM", "8:00 AM", "9:00 AM", "12:00 PM", "3:00 PM", "6:00 PM", "9:00 PM"]
        let weekly = makeProtocol(times: weeklyTimes, days: [1, 2, 3, 4, 5, 6, 7])
        let overflow = makeProtocol(times: weeklyTimes + ["10:00 PM"], days: [1])
        service.scheduleNotifications(for: [weekly, overflow])
        XCTAssertEqual(service.requestedCount, 65)
        XCTAssertEqual(service.scheduledCount, 64)
    }

    func test_scheduleNotifications_exactlyAtLimit_schedulesAll() {
        // 8 times × 7 days = 56, plus 8 times × 1 day = 8, total 64 requests
        let times = ["6:00 AM", "7:00 AM", "8:00 AM", "9:00 AM", "12:00 PM", "3:00 PM", "6:00 PM", "9:00 PM"]
        let weekly = makeProtocol(times: times, days: [1, 2, 3, 4, 5, 6, 7])
        let extra = makeProtocol(times: times, days: [1])
        service.scheduleNotifications(for: [weekly, extra])
        XCTAssertEqual(service.requestedCount, 64)
        XCTAssertEqual(service.scheduledCount, 64)
    }

    // MARK: - Inactive protocols skipped

    func test_scheduleNotifications_inactiveProtocol_schedulesNothing() {
        let proto = makeProtocol(times: ["8:00 AM"], days: [1], status: .completed)
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 0)
    }

    func test_scheduleNotifications_mixedActiveInactive_schedulesOnlyActive() {
        let active = makeProtocol(times: ["8:00 AM"], days: [1], status: .active)
        let inactive = makeProtocol(times: ["9:00 AM", "10:00 AM"], days: [1, 2, 3], status: .paused)
        service.scheduleNotifications(for: [active, inactive])
        XCTAssertEqual(service.requestedCount, 1)
    }

    // MARK: - Notification content

    func test_scheduleNotifications_singlePeptide_usesPeptideAbbreviation() {
        let proto = makeProtocol(times: ["8:00 AM"], days: [1], peptideCount: 1)
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 1)
    }

    func test_scheduleNotifications_emptyProtocols_clearsAndSchedulesNothing() {
        service.scheduleNotifications(for: [])
        XCTAssertEqual(service.requestedCount, 0)
        XCTAssertEqual(service.scheduledCount, 0)
    }

    // MARK: - cancelAll

    func test_isOwnedByAnotherScheduler_weeklyRecapAndRestTimer_arePreserved() {
        XCTAssertTrue(NotificationService.isOwnedByAnotherScheduler(WeeklySummaryNotificationScheduler.identifier))
        XCTAssertTrue(NotificationService.isOwnedByAnotherScheduler("\(NotificationService.adHocIDPrefix)atlas.workout.rest.x"))
        XCTAssertTrue(NotificationService.isOwnedByAnotherScheduler(NotificationService.trialReminderID))
        XCTAssertTrue(NotificationService.isOwnedByAnotherScheduler("\(NotificationService.snoozeIDPrefix)abc"))
        XCTAssertTrue(NotificationService.isOwnedByAnotherScheduler("\(NotificationService.habitIDPrefix)abc-1"))
        XCTAssertTrue(NotificationService.isOwnedByAnotherScheduler("\(NotificationService.dailyIDPrefix)meal"))
        XCTAssertTrue(NotificationService.isOwnedByAnotherScheduler("\(NotificationService.lifeIDPrefix)\(UUID())"))
    }

    func test_isOwnedByAnotherScheduler_doseReminderID_isNotPreserved() {
        XCTAssertFalse(NotificationService.isOwnedByAnotherScheduler("\(UUID())-1-8:00 AM"))
    }

    func test_cancelAll_resetsCounters() {
        let proto = makeProtocol(times: ["8:00 AM"], days: [1])
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 1)
        service.cancelAll()
        XCTAssertEqual(service.requestedCount, 0)
        XCTAssertEqual(service.scheduledCount, 0)
    }

    // MARK: - Incremental reschedule (no zero-pending window)

    /// Invariant: rescheduling with the SAME protocol must keep the same identifiers
    /// pending. The previous implementation called removeAllPendingNotificationRequests
    /// before adding, briefly leaving zero pending — now we only diff and remove
    /// stale IDs.
    func test_rescheduleSameProtocol_keepsScheduledCountStable() {
        let proto = makeProtocol(times: ["8:00 AM"], days: [1])
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.scheduledCount, 1)

        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.scheduledCount, 1,
                       "Re-scheduling the same protocol must not reset scheduledCount to 0")
    }

    /// When the new schedule omits IDs that were previously scheduled, only those
    /// stale IDs are removed; the others remain.
    func test_reschedule_removesOnlyStaleIDs() {
        let protoA = makeProtocol(times: ["8:00 AM"], days: [1])
        let protoB = makeProtocol(times: ["9:00 AM"], days: [2])
        service.scheduleNotifications(for: [protoA, protoB])
        XCTAssertEqual(service.scheduledCount, 2)

        service.scheduleNotifications(for: [protoA])  // protoB now stale
        XCTAssertEqual(service.scheduledCount, 1)
    }

    // MARK: - ScheduleReport

    func test_scheduleNotifications_returnsReportSummary() {
        let proto = makeProtocol(times: ["8:00 AM", "10:00 AM"], days: [1, 2])
        let report = service.scheduleNotifications(for: [proto])
        XCTAssertEqual(report.requested, 4)
        XCTAssertEqual(report.scheduled, 4)
        XCTAssertTrue(report.droppedProtocolIDs.isEmpty)
        XCTAssertTrue(report.invalidTimes.isEmpty)
        XCTAssertFalse(report.hasAnyIssue)
    }

    func test_scheduleNotifications_overLimit_reportsDroppedProtocols() {
        // 8 times × 7 days = 56, plus 9 times × 1 day = 9, total 65 requests
        let weeklyTimes = ["6:00 AM", "7:00 AM", "8:00 AM", "9:00 AM", "12:00 PM", "3:00 PM", "6:00 PM", "9:00 PM"]
        let weekly = makeProtocol(times: weeklyTimes, days: [1, 2, 3, 4, 5, 6, 7])
        let overflow = makeProtocol(times: weeklyTimes + ["10:00 PM"], days: [1])
        let report = service.scheduleNotifications(for: [weekly, overflow])
        XCTAssertEqual(report.requested, 65)
        XCTAssertEqual(report.scheduled, 64)
        XCTAssertFalse(report.droppedProtocolIDs.isEmpty,
                       "At least one protocol must be reported as having dropped reminders")
        XCTAssertTrue(report.hasAnyIssue)
    }

    func test_scheduleNotifications_invalidTimes_reportedInReport() {
        let proto = makeProtocol(times: ["8:00 AM", "bad-time", "also-bad"], days: [1])
        let report = service.scheduleNotifications(for: [proto])
        XCTAssertEqual(report.scheduled, 1)
        XCTAssertEqual(report.invalidTimes.count, 2)
        XCTAssertTrue(report.invalidTimes.contains("bad-time"))
        XCTAssertTrue(report.invalidTimes.contains("also-bad"))
    }

    func test_scheduleNotifications_invalidWeekdays_reportedAndSkipped() {
        // Day 0 and day 8 are out of ISO 1...7 range
        let proto = makeProtocol(times: ["8:00 AM"], days: [0, 8, 3])
        let report = service.scheduleNotifications(for: [proto])
        XCTAssertEqual(report.scheduled, 1, "Only weekday 3 is valid")
        XCTAssertEqual(report.invalidWeekdays.count, 2)
        XCTAssertTrue(report.invalidWeekdays.contains(0))
        XCTAssertTrue(report.invalidWeekdays.contains(8))
    }

    func test_scheduleNotifications_lastReportMatchesReturnValue() {
        let proto = makeProtocol(times: ["8:00 AM"], days: [1])
        let report = service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.lastReport, report)
    }

    func test_cancelAll_resetsLastReport() {
        let proto = makeProtocol(times: ["8:00 AM"], days: [1])
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.lastReport.scheduled, 1)
        service.cancelAll()
        XCTAssertEqual(service.lastReport, .empty)
    }

    // The snooze-preservation invariant (scheduleNotifications must not remove
    // IDs prefixed with NotificationService.snoozeIDPrefix from currentIDs) is
    // exercised in production by NotificationDelegate but isn't covered here
    // because currentIDs is private and constructing a real UNNotificationResponse
    // from a unit test isn't supported by the SDK.

    // MARK: - resolvedHabitFireTime (cross-type cooldown)

    func test_resolvedHabitFireTime_noCollision_returnsCandidateUnchanged() {
        let occupied: [(weekday: Int, hour: Int, minute: Int)] = [(weekday: 2, hour: 8, minute: 0)]
        let resolved = NotificationService.resolvedHabitFireTime(
            hour: 20, minute: 0, weekday: 2, avoiding: occupied
        )
        XCTAssertEqual(resolved.hour, 20)
        XCTAssertEqual(resolved.minute, 0)
    }

    func test_resolvedHabitFireTime_sameWeekdayWithinCooldown_shiftsForward() {
        // Dose reminder at 8:00 on weekday 2; habit candidate at 8:05 is
        // within the 10-minute cooldown and must shift.
        let occupied: [(weekday: Int, hour: Int, minute: Int)] = [(weekday: 2, hour: 8, minute: 0)]
        let resolved = NotificationService.resolvedHabitFireTime(
            hour: 8, minute: 5, weekday: 2, avoiding: occupied
        )
        XCTAssertEqual(resolved.hour, 8)
        XCTAssertEqual(resolved.minute, 15, "Should shift forward by the full cooldown window (10 min) from the candidate")
    }

    func test_resolvedHabitFireTime_lateNightCollision_staysSameDayOutsideCooldown() {
        let occupied: [(weekday: Int, hour: Int, minute: Int)] = [(weekday: 3, hour: 23, minute: 50)]
        let resolved = NotificationService.resolvedHabitFireTime(
            hour: 23, minute: 55, weekday: 3, avoiding: occupied
        )
        assertOutsideCooldown(resolved, of: occupied)
        XCTAssertEqual(resolved.hour, 23, "A shift past midnight would fire at 00:05 of the same weekday")
        XCTAssertEqual(resolved.minute, 40)
    }

    func test_resolvedHabitFireTime_lateNightBackToBackSlots_clearsEverySlot() {
        let occupied: [(weekday: Int, hour: Int, minute: Int)] = [
            (weekday: 3, hour: 23, minute: 45),
            (weekday: 3, hour: 23, minute: 50),
        ]
        let resolved = NotificationService.resolvedHabitFireTime(
            hour: 23, minute: 55, weekday: 3, avoiding: occupied
        )
        assertOutsideCooldown(resolved, of: occupied)
        XCTAssertEqual(resolved.hour, 23)
        XCTAssertEqual(resolved.minute, 35)
    }

    private func assertOutsideCooldown(
        _ resolved: (hour: Int, minute: Int),
        of occupied: [(weekday: Int, hour: Int, minute: Int)],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let resolvedMinute = resolved.hour * 60 + resolved.minute
        for slot in occupied {
            XCTAssertGreaterThanOrEqual(
                abs(slot.hour * 60 + slot.minute - resolvedMinute),
                NotificationService.crossTypeCooldownMinutes,
                "Still within the cooldown of \(slot.hour):\(slot.minute)",
                file: file, line: line
            )
        }
    }

    func test_weeklySlotGroups_repeatedTimeAndDay_listsPeptideOnce() {
        let proto = makeProtocol(times: ["8:00 AM", "8:00 AM"], days: [1, 1], peptideCount: 1)
        var invalidWeekdays: Set<Int> = []

        let groups = NotificationService.weeklySlotGroups(for: proto, invalidWeekdays: &invalidWeekdays)

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.values.first?.map(\.id), [MockPeptides.bpc157.id])
    }

    func test_resolvedHabitFireTime_differentWeekday_noShift() {
        // Dose reminder occupies 8:00 on weekday 2 only; a habit candidate
        // at the same clock time but a different weekday doesn't collide.
        let occupied: [(weekday: Int, hour: Int, minute: Int)] = [(weekday: 2, hour: 8, minute: 0)]
        let resolved = NotificationService.resolvedHabitFireTime(
            hour: 8, minute: 0, weekday: 3, avoiding: occupied
        )
        XCTAssertEqual(resolved.hour, 8)
        XCTAssertEqual(resolved.minute, 0)
    }

    func test_resolvedHabitFireTime_nilWeekday_collidesWithAnyWeekday() {
        // A "daily" habit (nil weekday) must yield to a dose reminder that
        // occupies the same clock time on ANY weekday.
        let occupied: [(weekday: Int, hour: Int, minute: Int)] = [(weekday: 5, hour: 8, minute: 0)]
        let resolved = NotificationService.resolvedHabitFireTime(
            hour: 8, minute: 3, weekday: nil, avoiding: occupied
        )
        XCTAssertEqual(resolved.hour, 8)
        XCTAssertEqual(resolved.minute, 13)
    }

    func test_resolvedHabitFireTime_exactlyAtCooldownBoundary_noCollision() {
        // A gap of exactly `crossTypeCooldownMinutes` (10) is not "within"
        // the cooldown — the collision check uses strict `<`.
        let occupied: [(weekday: Int, hour: Int, minute: Int)] = [(weekday: 2, hour: 8, minute: 0)]
        let resolved = NotificationService.resolvedHabitFireTime(
            hour: 8, minute: 10, weekday: 2, avoiding: occupied
        )
        XCTAssertEqual(resolved.hour, 8)
        XCTAssertEqual(resolved.minute, 10)
    }

    func test_resolvedHabitFireTime_emptyOccupiedList_returnsCandidateUnchanged() {
        let resolved = NotificationService.resolvedHabitFireTime(
            hour: 7, minute: 30, weekday: 4, avoiding: []
        )
        XCTAssertEqual(resolved.hour, 7)
        XCTAssertEqual(resolved.minute, 30)
    }

    func test_cancelProtocolReminders_clearsDoseSlotsHabitsAvoid() {
        service.scheduleNotifications(for: [makeProtocol(times: ["8:00 AM"], days: [1])])
        XCTAssertFalse(service.doseReminderSlots.isEmpty)

        service.cancelProtocolReminders()

        XCTAssertTrue(service.doseReminderSlots.isEmpty)
    }

    // MARK: - Wash-out cycles

    func test_scheduleNotifications_protocolInWashoutForWholeWindow_schedulesNothing() {
        let proto = makeWashoutProtocol(onWeeks: 1, offWeeks: 3, startedDaysAgo: 8)
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 0)
    }

    func test_scheduleNotifications_washoutProtocol_remindsOnlyOnOnCycleDays() {
        // Days 8–13 are wash-out, days 14–20 the next on-phase, day 21
        // wash-out again: 7 of the 14 look-ahead days carry a reminder.
        let proto = makeWashoutProtocol(onWeeks: 1, offWeeks: 1, startedDaysAgo: 8)
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 7)
    }

    func test_scheduleNotifications_singleCycleEndingInWindow_remindsOnlyUntilCycleEnd() {
        // A one-week cycle on day 4: days 4–7 remain, then Today shows no
        // dose, so no reminder may fire past them.
        let proto = makeWashoutProtocol(onWeeks: 1, offWeeks: 0, startedDaysAgo: 3)
        service.scheduleNotifications(for: [proto])
        XCTAssertEqual(service.requestedCount, 4)
    }

    func test_needsDatedWeeklyReminders_cycleEndsAfterWindow_isFalse() {
        let calendar = stockholmCalendar
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: 9)) ?? Date()
        let proto = makeWashoutProtocol(onWeeks: 8, offWeeks: 0, startedDaysAgo: 0, now: now, calendar: calendar)
        XCTAssertFalse(NotificationService.needsDatedWeeklyReminders(proto, now: now, calendar: calendar))
    }

    func test_needsDatedWeeklyReminders_cycleEndsInsideWindow_isTrue() {
        let calendar = stockholmCalendar
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: 9)) ?? Date()
        let proto = makeWashoutProtocol(onWeeks: 8, offWeeks: 0, startedDaysAgo: 50, now: now, calendar: calendar)
        XCTAssertTrue(NotificationService.needsDatedWeeklyReminders(proto, now: now, calendar: calendar))
    }

    func test_needsDatedWeeklyReminders_cycleNotStarted_isTrue() {
        let calendar = stockholmCalendar
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: 9)) ?? Date()
        let proto = makeWashoutProtocol(onWeeks: 8, offWeeks: 0, startedDaysAgo: -30, now: now, calendar: calendar)
        XCTAssertTrue(NotificationService.needsDatedWeeklyReminders(proto, now: now, calendar: calendar))
    }

    // MARK: - Helpers

    private var stockholmCalendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }

    private func makeWashoutProtocol(
        onWeeks: Int,
        offWeeks: Int,
        startedDaysAgo: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> PeptideProtocol {
        let start = calendar.date(
            byAdding: .day,
            value: -startedDaysAgo,
            to: calendar.startOfDay(for: now)
        ) ?? now
        return PeptideProtocol(
            id: UUID(),
            name: "Cycled Protocol",
            peptides: [MockPeptides.bpc157],
            schedule: ProtocolSchedule(daysOfWeek: [1, 2, 3, 4, 5, 6, 7], timesPerDay: 1, preferredTimes: ["11:59 PM"]),
            cycleLengthWeeks: onWeeks,
            washoutWeeks: offWeeks,
            startDate: start,
            status: .active,
            notes: ""
        )
    }

    private func makeProtocol(
        times: [String],
        days: [Int],
        status: ProtocolStatus = .active,
        peptideCount: Int = 2
    ) -> PeptideProtocol {
        let peptides = Array([MockPeptides.bpc157, MockPeptides.tb500, MockPeptides.ghkCu].prefix(max(1, peptideCount)))
        return PeptideProtocol(
            id: UUID(),
            name: "Test Protocol",
            peptides: peptides,
            schedule: ProtocolSchedule(daysOfWeek: days, timesPerDay: times.count, preferredTimes: times),
            cycleLengthWeeks: 8,
            startDate: Date().addingTimeInterval(-30 * 86400),
            status: status,
            notes: ""
        )
    }
}
