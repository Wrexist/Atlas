import XCTest
@testable import Peptide

final class HabitSuggestionEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    /// 2026-12-`day`; the 18th is a Friday.
    private func dec(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    /// Friday noon; tonight is before a day off.
    private var now: Date { dec(18, 12) }

    /// Monday to Friday 08:00 to 17:00, in bed by 23:00 before a day off.
    private func work() -> WorkSchedule {
        var schedule = WorkSchedule.starter(updatedAt: dec(1))
        schedule.isEnabled = true
        schedule.commuteMinutes = 15
        schedule.bedtimeMinutes = 23 * 60
        return schedule
    }

    private func habit(
        _ name: String = "Stretch",
        schedule: HabitSchedule = .daily,
        reminder: Int? = nil,
        setAt: Date? = nil,
        anchor: HabitReminderAnchor? = nil,
        created: Date? = nil
    ) -> Habit {
        Habit(
            name: name,
            iconSymbol: "figure.cooldown",
            tintHex: 0x5BC489,
            schedule: schedule,
            reminderTime: reminder.map { Habit.reminderTime(hour: $0 / 60, minute: $0 % 60) },
            reminderSetAt: setAt,
            reminderAnchor: anchor,
            createdAt: created ?? dec(1)
        )
    }

    /// Done on each December `days`, at `minute` past midnight when given.
    private func done(_ habit: Habit, on days: [Int], at minute: Int? = nil) -> [HabitEntry] {
        days.map { day in
            HabitEntry(habitId: habit.id, date: dec(day), value: 1,
                       loggedAt: minute.map { dec(day, $0 / 60, $0 % 60) }, calendar: calendar)
        }
    }

    private func suggest(
        _ habits: [Habit],
        _ entries: [HabitEntry],
        work: WorkSchedule? = nil,
        pause: RoutinePause? = nil,
        dismissed: [String: Date] = [:]
    ) -> [HabitSuggestion] {
        HabitSuggestionEngine.suggestions(
            habits: habits, entries: entries, now: now, calendar: calendar,
            work: work, pause: pause, dismissed: dismissed
        )
    }

    // MARK: - Remind at the usual time

    func test_usualTime_steadyTicksWithoutReminder_offersARingFifteenMinutesBefore() {
        let stretch = habit()
        let found = suggest([stretch], done(stretch, on: Array(10...17), at: 7 * 60 + 10))
        XCTAssertEqual(found.first?.kind, .remindAt(minute: 6 * 60 + 55, usual: 7 * 60 + 10))
        XCTAssertEqual(found.first?.id, "remind.\(stretch.id.uuidString)")
    }

    func test_usualTime_fewerThanFiveTimedDays_offersNothing() {
        let stretch = habit()
        XCTAssertTrue(suggest([stretch], done(stretch, on: Array(14...17), at: 7 * 60)).isEmpty)
    }

    func test_usualTime_scatteredTicks_offersNothing() {
        let stretch = habit()
        let times = [7 * 60, 12 * 60, 18 * 60, 22 * 60, 9 * 60, 15 * 60]
        let entries = zip(12...17, times).flatMap { day, minute in done(stretch, on: [day], at: minute) }
        XCTAssertTrue(suggest([stretch], entries).isEmpty)
    }

    func test_usualTime_shortlyBeforeBedtime_offersTheBeforeBedAnchor() {
        let floss = habit("Floss")
        let found = suggest([floss], done(floss, on: Array(10...17), at: 22 * 60 + 40), work: work())
        XCTAssertEqual(found.first?.kind, .remindBeforeBed(anchor: .beforeBed(minutes: 30), fallback: 22 * 60 + 25))
        XCTAssertEqual(found.first?.id, "bed.\(floss.id.uuidString)")
    }

    func test_usualTime_farFromBedtime_staysAClockTime() {
        let stretch = habit()
        let found = suggest([stretch], done(stretch, on: Array(10...17), at: 19 * 60), work: work())
        XCTAssertEqual(found.first?.kind, .remindAt(minute: 18 * 60 + 45, usual: 19 * 60))
    }

    func test_beforeBedAnchor_picksTheOffsetNearestALeadBeforeTheUsualTime() {
        XCTAssertEqual(HabitSuggestionEngine.beforeBedAnchor(usual: 23 * 60, bedtime: 23 * 60), .beforeBed(minutes: 15))
        XCTAssertEqual(HabitSuggestionEngine.beforeBedAnchor(usual: 22 * 60, bedtime: 23 * 60), .beforeBed(minutes: 60))
        XCTAssertNil(HabitSuggestionEngine.beforeBedAnchor(usual: 21 * 60, bedtime: 23 * 60))
        XCTAssertNil(HabitSuggestionEngine.beforeBedAnchor(usual: 23 * 60 + 10, bedtime: 23 * 60))
        // A bedtime after midnight still counts from the evening.
        XCTAssertEqual(HabitSuggestionEngine.beforeBedAnchor(usual: 23 * 60 + 50, bedtime: 24 * 60 + 15), .beforeBed(minutes: 45))
    }

    // MARK: - Move a reminder

    func test_move_reminderFarFromTheUsualTime_offersTheUsualTime() {
        let read = habit("Read 20 pages", reminder: 20 * 60)
        let found = suggest([read], done(read, on: Array(10...17), at: 21 * 60 + 10))
        XCTAssertEqual(found.first?.kind, .move(from: 20 * 60, to: 20 * 60 + 55, usual: 21 * 60 + 10))
        XCTAssertEqual(found.first?.id, "move.\(read.id.uuidString)")
    }

    func test_move_withinTheSilentMove_offersNothing() {
        let read = habit("Read 20 pages", reminder: 20 * 60 + 30)
        XCTAssertTrue(suggest([read], done(read, on: Array(10...17), at: 21 * 60 + 10)).isEmpty)
    }

    func test_move_ticksBeforeTheTimeWasPicked_teachNothing() {
        let read = habit("Read 20 pages", reminder: 20 * 60, setAt: dec(16))
        XCTAssertTrue(suggest([read], done(read, on: Array(10...17), at: 21 * 60 + 10)).isEmpty)
    }

    // MARK: - Often left undone

    func test_forgotten_fewerThanHalfOfTheLastDueDays_offersToPickATime() {
        let stretch = habit()
        let found = suggest([stretch], done(stretch, on: [13, 15]))
        XCTAssertEqual(found.first?.kind, .pickTime)
        XCTAssertEqual(found.first?.id, "nudge.\(stretch.id.uuidString)")
    }

    func test_forgotten_halfOfTheLastDueDays_offersNothing() {
        let stretch = habit()
        XCTAssertTrue(suggest([stretch], done(stretch, on: [12, 14, 16])).isEmpty)
    }

    func test_forgotten_lessThanAWeekOld_offersNothing() {
        let stretch = habit(created: dec(14))
        XCTAssertTrue(suggest([stretch], done(stretch, on: [15])).isEmpty)
    }

    func test_forgotten_neverDone_offersNothing() {
        XCTAssertTrue(suggest([habit()], []).isEmpty)
    }

    func test_forgotten_perWeekHabit_offersNothing() {
        let swim = habit("Swim", schedule: .timesPerWeek(2))
        XCTAssertTrue(suggest([swim], done(swim, on: [13])).isEmpty)
    }

    func test_forgotten_pausedDays_dontCountAsUndone() {
        let stretch = habit()
        let entries = done(stretch, on: [8, 9, 10, 11])
        XCTAssertEqual(suggest([stretch], entries).first?.kind, .pickTime)
        let sick = PauseEngine.backfill(
            .sick, days: (14...17).map { dec($0) }, met: [], now: now, previous: nil, calendar: calendar
        )
        XCTAssertNotNil(sick)
        XCTAssertTrue(suggest([stretch], entries, pause: sick).isEmpty)
    }

    // MARK: - Left out

    func test_anchoredHabit_offersNothing() {
        let floss = habit("Floss", reminder: 20 * 60, anchor: .beforeBed(minutes: 30))
        XCTAssertTrue(suggest([floss], done(floss, on: Array(10...17), at: 22 * 60 + 40), work: work()).isEmpty)
    }

    func test_runningPause_offersNothing() {
        let stretch = habit()
        let pause = PauseEngine.start(.travel, days: 3, now: now, previous: nil, calendar: calendar)
        XCTAssertTrue(suggest([stretch], done(stretch, on: Array(10...17), at: 7 * 60), pause: pause).isEmpty)
    }

    // MARK: - Dismissal

    func test_dismissed_hiddenUntilItsDateThenBack() {
        let stretch = habit()
        let entries = done(stretch, on: Array(10...17), at: 7 * 60)
        let id = "remind.\(stretch.id.uuidString)"
        XCTAssertTrue(suggest([stretch], entries, dismissed: [id: dec(20)]).isEmpty)
        XCTAssertEqual(suggest([stretch], entries, dismissed: [id: dec(17)]).count, 1)
    }

    func test_dismissals_notNowLastsAWeekAndNeverAYear() throws {
        let suite = "HabitSuggestionEngineTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        HabitSuggestionDismissals.dismiss("remind.a", days: HabitSuggestionEngine.notNowDays, now: now, calendar: calendar, defaults: defaults)
        HabitSuggestionDismissals.dismiss("move.b", days: HabitSuggestionEngine.neverDays, now: now, calendar: calendar, defaults: defaults)

        let sixDays = try XCTUnwrap(calendar.date(byAdding: .day, value: 6, to: now))
        let eightDays = try XCTUnwrap(calendar.date(byAdding: .day, value: 8, to: now))
        let almostAYear = try XCTUnwrap(calendar.date(byAdding: .day, value: 364, to: now))
        let overAYear = try XCTUnwrap(calendar.date(byAdding: .day, value: 366, to: now))
        XCTAssertEqual(Set(HabitSuggestionDismissals.load(now: sixDays, defaults: defaults).keys), ["remind.a", "move.b"])
        XCTAssertEqual(Set(HabitSuggestionDismissals.load(now: eightDays, defaults: defaults).keys), ["move.b"])
        XCTAssertEqual(Set(HabitSuggestionDismissals.load(now: almostAYear, defaults: defaults).keys), ["move.b"])
        XCTAssertTrue(HabitSuggestionDismissals.load(now: overAYear, defaults: defaults).isEmpty)
    }

    // MARK: - Ranking and taking

    func test_ranking_usualTimeThenMoveThenPickATime() {
        let stretch = habit("Stretch")
        let read = habit("Read", reminder: 20 * 60)
        let walk = habit("Walk")
        let entries = done(stretch, on: [13, 15])
            + done(read, on: Array(10...17), at: 21 * 60 + 10)
            + done(walk, on: Array(10...17), at: 7 * 60)
        let ids = suggest([stretch, read, walk], entries).map(\.id)
        XCTAssertEqual(ids, [
            "remind.\(walk.id.uuidString)",
            "move.\(read.id.uuidString)",
            "nudge.\(stretch.id.uuidString)",
        ])
    }

    func test_applied_beforeBed_setsTheAnchorWithAFallbackTime() {
        let floss = habit("Floss")
        let suggestion = HabitSuggestion(habit: floss, kind: .remindBeforeBed(anchor: .beforeBed(minutes: 30), fallback: 22 * 60 + 25))
        let applied = suggestion.applied(now: now)
        XCTAssertEqual(applied?.reminderAnchor, .beforeBed(minutes: 30))
        XCTAssertEqual(applied?.reminderMinute(calendar: calendar), 22 * 60 + 25)
        XCTAssertEqual(applied?.reminderSetAt, now)
    }

    func test_applied_move_keepsNoAnchorAndTakesTheNewTime() {
        let read = habit("Read", reminder: 20 * 60)
        let applied = HabitSuggestion(habit: read, kind: .move(from: 20 * 60, to: 20 * 60 + 55, usual: 21 * 60 + 10)).applied(now: now)
        XCTAssertEqual(applied?.reminderMinute(calendar: calendar), 20 * 60 + 55)
        XCTAssertNil(applied?.reminderAnchor)
    }

    func test_applied_pickTime_changesNothing() {
        XCTAssertNil(HabitSuggestion(habit: habit(), kind: .pickTime).applied(now: now))
    }
}
