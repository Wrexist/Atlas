import XCTest
@testable import Peptide

final class LifeReminderEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private typealias Engine = LifeReminderEngine

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? Date()
    }

    private func reminder(due: Date, repeat rule: LifeReminderRepeat? = nil) -> LifeReminder {
        LifeReminder(title: "Chore", dueAt: due, repeatRule: rule, createdAt: due, updatedAt: due)
    }

    // MARK: - nextDue

    func test_oneOff_hasNoNextDue() {
        let item = reminder(due: date(2026, 12, 14, 18, 30))
        XCTAssertNil(Engine.nextDue(after: date(2026, 12, 14, 19), reminder: item, calendar: calendar))
    }

    func test_monthlyOn31st_clampsToEndOfFebruary() {
        let item = reminder(due: date(2027, 1, 31, 9), repeat: .monthly(day: 31))
        XCTAssertEqual(Engine.nextDue(after: date(2027, 1, 31, 10), reminder: item, calendar: calendar), date(2027, 2, 28, 9))
    }

    func test_monthlyOn31st_inLeapYear_landsOn29th() {
        let item = reminder(due: date(2028, 1, 31, 9), repeat: .monthly(day: 31))
        XCTAssertEqual(Engine.nextDue(after: date(2028, 1, 31, 10), reminder: item, calendar: calendar), date(2028, 2, 29, 9))
    }

    func test_monthly_doneEarly_skipsToNextMonth() {
        let item = reminder(due: date(2026, 12, 25, 9), repeat: .monthly(day: 25))
        XCTAssertEqual(Engine.nextDue(after: date(2026, 12, 20, 12), reminder: item, calendar: calendar), date(2027, 1, 25, 9))
    }

    func test_monthly_doneLate_takesNextMonthDayAfterDone() {
        let item = reminder(due: date(2026, 11, 25, 9), repeat: .monthly(day: 25))
        XCTAssertEqual(Engine.nextDue(after: date(2026, 12, 14, 12), reminder: item, calendar: calendar), date(2026, 12, 25, 9))
    }

    func test_weekly_doneOnItsDay_comesBackNextWeek() {
        // 2026-12-14 is a Monday.
        let item = reminder(due: date(2026, 12, 14, 8), repeat: .weekly(.monday))
        XCTAssertEqual(Engine.nextDue(after: date(2026, 12, 14, 20), reminder: item, calendar: calendar), date(2026, 12, 21, 8))
    }

    func test_weekly_doneDayBefore_doesNotComeBackTomorrow() {
        let item = reminder(due: date(2026, 12, 14, 8), repeat: .weekly(.monday))
        XCTAssertEqual(Engine.nextDue(after: date(2026, 12, 13, 20), reminder: item, calendar: calendar), date(2026, 12, 21, 8))
    }

    func test_everyDays_slidesFromTheDayItWasDone() {
        let item = reminder(due: date(2026, 12, 1, 10), repeat: .everyDays(14))
        XCTAssertEqual(Engine.nextDue(after: date(2026, 12, 4, 21), reminder: item, calendar: calendar), date(2026, 12, 18, 10))
    }

    func test_everyDays_keepsClockAcrossDaylightSavingChange() {
        let item = reminder(due: date(2027, 3, 20, 9, 15), repeat: .everyDays(7))
        XCTAssertEqual(Engine.nextDue(after: date(2027, 3, 25, 12), reminder: item, calendar: calendar), date(2027, 4, 1, 9, 15))
    }

    // MARK: - completed

    func test_completed_oneOff_isFinished() {
        let done = Engine.completed(reminder(due: date(2026, 12, 14, 18)), at: date(2026, 12, 14, 18, 5), calendar: calendar)
        XCTAssertEqual(done.completedAt, date(2026, 12, 14, 18, 5))
        XCTAssertTrue(done.isFinished)
    }

    func test_completed_repeating_movesDueAndStaysOpen() {
        let item = reminder(due: date(2026, 12, 14, 8), repeat: .weekly(.monday))
        let done = Engine.completed(item, at: date(2026, 12, 14, 9), calendar: calendar)
        XCTAssertFalse(done.isFinished)
        XCTAssertEqual(done.lastDoneAt, date(2026, 12, 14, 9))
        XCTAssertEqual(done.dueAt, date(2026, 12, 21, 8))
        XCTAssertEqual(done.updatedAt, date(2026, 12, 14, 9))
    }

    // MARK: - aligned

    func test_snoozedRepeating_comesBackAtItsOwnTime() {
        var item = reminder(due: date(2026, 12, 14, 8), repeat: .everyDays(7))
        item.timeOfDay = 8 * 60
        let snoozed = Engine.postponed(item, by: 3600, now: date(2026, 12, 14, 8, 7))
        let done = Engine.completed(snoozed, at: date(2026, 12, 14, 9, 10), calendar: calendar)
        XCTAssertEqual(done.dueAt, date(2026, 12, 21, 8))
    }

    func test_aligned_weekly_movesToFirstMatchingDay() {
        // Tuesday the 15th, every Monday: the 21st.
        XCTAssertEqual(Engine.aligned(date(2026, 12, 15, 9), to: .weekly(.monday), calendar: calendar), date(2026, 12, 21, 9))
    }

    func test_aligned_weekly_keepsAMatchingDay() {
        XCTAssertEqual(Engine.aligned(date(2026, 12, 14, 9), to: .weekly(.monday), calendar: calendar), date(2026, 12, 14, 9))
    }

    func test_aligned_monthlyLastDay_landsOnMonthEnd() {
        XCTAssertEqual(
            Engine.aligned(date(2027, 2, 3, 9), to: .monthly(day: LifeReminderRepeat.lastDayOfMonth), calendar: calendar),
            date(2027, 2, 28, 9)
        )
    }

    // MARK: - status

    func test_status_countsCalendarDays() {
        let now = date(2026, 12, 14, 23)
        XCTAssertEqual(Engine.status(of: reminder(due: date(2026, 12, 14, 8)), now: now, calendar: calendar), .today)
        XCTAssertEqual(Engine.status(of: reminder(due: date(2026, 12, 15, 1)), now: now, calendar: calendar), .upcoming(days: 1))
        XCTAssertEqual(Engine.status(of: reminder(due: date(2026, 12, 17, 9)), now: now, calendar: calendar), .upcoming(days: 3))
        XCTAssertEqual(Engine.status(of: reminder(due: date(2026, 12, 12, 23, 30)), now: now, calendar: calendar), .overdue(days: 2))
    }

    // MARK: - toSchedule

    func test_toSchedule_keepsSoonestFutureOpenReminders_upToLimit() {
        let now = date(2026, 12, 14, 12)
        var finished = reminder(due: date(2026, 12, 14, 13))
        finished.completedAt = date(2026, 12, 14, 11)
        let past = reminder(due: date(2026, 12, 14, 11))
        let future = (1...5).map { reminder(due: date(2026, 12, 14 + $0, 9)) }
        let planned = Engine.toSchedule([finished, past] + future.reversed(), now: now, limit: 3)
        XCTAssertEqual(planned.map(\.id), future.prefix(3).map(\.id))
    }

    // MARK: - Quick picks

    func test_tonight_beforeCutoff_isEight() {
        XCTAssertEqual(Engine.date(for: .tonight, now: date(2026, 12, 14, 15, 10), calendar: calendar), date(2026, 12, 14, 20))
    }

    func test_tonight_afterCutoff_isAnHourFromNow() {
        XCTAssertEqual(Engine.date(for: .tonight, now: date(2026, 12, 14, 19, 45), calendar: calendar), date(2026, 12, 14, 20, 45))
    }

    func test_tomorrowMorning_isNineTomorrow() {
        XCTAssertEqual(Engine.date(for: .tomorrowMorning, now: date(2026, 12, 31, 23, 50), calendar: calendar), date(2027, 1, 1, 9))
    }

    func test_in15Minutes_dropsSeconds() {
        let now = date(2026, 12, 14, 10, 0).addingTimeInterval(42)
        XCTAssertEqual(Engine.date(for: .in15Minutes, now: now, calendar: calendar), date(2026, 12, 14, 10, 15))
    }

    // MARK: - Sync

    func test_merge_keepsTheLaterEditOfTheSameReminder() {
        let original = reminder(due: date(2026, 12, 14, 8), repeat: .weekly(.monday))
        let ticked = Engine.completed(original, at: date(2026, 12, 14, 9), calendar: calendar)
        let other = reminder(due: date(2026, 12, 20, 8))
        let merged = ProfileMergeEngine.mergeLifeReminders([original], [ticked, other])
        XCTAssertEqual(merged.map(\.id), [original.id, other.id])
        XCTAssertEqual(merged.first?.dueAt, date(2026, 12, 21, 8))
    }

    // MARK: - Decoding

    func test_decoding_toleratesMissingOptionalFields() throws {
        let json = #"{"id":"6F1C2C1E-0F1B-4E4B-9D7E-2B0C6A1F0A11","dueAt":0}"#
        let decoded = try JSONDecoder().decode(LifeReminder.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.iconSymbol, LifeReminder.defaultIcon)
        XCTAssertNil(decoded.repeatRule)
        XCTAssertFalse(decoded.isFinished)
    }

    func test_habitsSlice_withoutRemindersKey_decodes() throws {
        let slice = try JSONDecoder().decode(HabitsSlice.self, from: Data(#"{"habits":[],"habitEntries":[]}"#.utf8))
        XCTAssertTrue(slice.lifeReminders.isEmpty)
    }
}
