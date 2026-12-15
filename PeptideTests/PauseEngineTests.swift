import XCTest
@testable import Peptide

@MainActor
final class PauseEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        calendar.firstWeekday = 2
        return calendar
    }()

    /// A wall-clock time in Stockholm. 7 December 2026 is a Monday.
    private func date(_ day: Int, month: Int = 12, year: Int = 2026, hour: Int = 12, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func key(_ day: Int, month: Int = 12, year: Int = 2026) -> String {
        DayKey.compact(date(day, month: month, year: year), calendar: calendar)
    }

    private func pause(days: Int = 3, from now: Date? = nil) -> RoutinePause {
        PauseEngine.start(.sick, days: days, now: now ?? date(7, hour: 20), previous: nil, calendar: calendar)
    }

    // MARK: - Counting missed days as paused

    private func backfill(_ days: [Int], met: Set<String> = [], previous: RoutinePause? = nil) -> RoutinePause? {
        PauseEngine.backfill(.sick, days: days.map { date($0, hour: 0) }, met: met, now: date(17, hour: 9), previous: previous, calendar: calendar)
    }

    func test_backfill_missedDays_becomePausedAndEndedToday() {
        let filled = backfill([14, 15, 16])
        XCTAssertEqual(filled?.dayKeys, [key(14), key(15), key(16)])
        XCTAssertEqual(filled?.resumeAt, date(17, hour: 0))
        XCTAssertEqual(filled?.start, date(14, hour: 0))
        XCTAssertFalse(PauseEngine.isActive(filled, now: date(17, hour: 9)))
    }

    func test_backfill_neverPausesAMetDay() {
        XCTAssertEqual(backfill([14, 15, 16], met: [key(15)])?.dayKeys, [key(14), key(16)])
    }

    func test_backfill_keepsEarlierPausedDays() {
        let earlier = pause(days: 2, from: date(1, hour: 9))
        XCTAssertEqual(backfill([15, 16], previous: earlier)?.dayKeys, [key(1), key(2), key(15), key(16)])
    }

    func test_backfill_reachesAtMostFourteenDaysBack() {
        let filled = backfill(Array(1...16))
        XCTAssertEqual(filled?.dayKeys.count, PauseEngine.maxDays)
        XCTAssertFalse(filled?.dayKeys.contains(key(2)) ?? true)
    }

    func test_backfill_todayAndLater_areLeftOut() {
        XCTAssertNil(backfill([17, 18]))
    }

    // MARK: - Days covered and the end date

    func test_start_defaultLength_coversTodayAndNextTwoDays() {
        let started = pause(days: PauseEngine.defaultDays)
        XCTAssertEqual(started.dayKeys, [key(7), key(8), key(9)])
        XCTAssertEqual(started.resumeAt, date(10, hour: 0))
    }

    func test_start_moreThanFourteenDays_isCappedAtFourteen() {
        let started = pause(days: 30)
        XCTAssertEqual(started.dayKeys.count, PauseEngine.maxDays)
        XCTAssertEqual(started.resumeAt, date(21, hour: 0))
    }

    func test_start_zeroDays_coversToday() {
        let started = pause(days: 0)
        XCTAssertEqual(started.dayKeys, [key(7)])
        XCTAssertEqual(started.resumeAt, date(8, hour: 0))
    }

    func test_isActive_aroundResumeMidnight_endsExactlyAtMidnight() {
        let started = pause()
        XCTAssertTrue(PauseEngine.isActive(started, now: date(9, hour: 23, minute: 59)))
        XCTAssertTrue(PauseEngine.isActive(started, now: date(10, hour: 0).addingTimeInterval(-1)))
        XCTAssertFalse(PauseEngine.isActive(started, now: date(10, hour: 0)))
    }

    func test_start_spanningMonthAndYearEnd_resumesInJanuary() {
        let started = pause(days: 4, from: date(30, hour: 9))
        XCTAssertEqual(started.dayKeys, [key(30), key(31), key(1, month: 1, year: 2027), key(2, month: 1, year: 2027)])
        XCTAssertEqual(started.resumeAt, date(3, month: 1, year: 2027, hour: 0))
    }

    func test_start_acrossDaylightSavingEnd_resumesAtLocalMidnight() {
        // Stockholm leaves summer time on 25 October 2026.
        let started = pause(days: 2, from: date(24, month: 10, hour: 18))
        XCTAssertEqual(started.resumeAt, date(26, month: 10, hour: 0))
        XCTAssertEqual(calendar.component(.hour, from: started.resumeAt), 0)
    }

    func test_start_afterEarlierPause_keepsItsPastDays() {
        let first = pause(days: 2, from: date(1, hour: 9))
        let second = PauseEngine.start(.travel, days: 1, now: date(7, hour: 9), previous: first, calendar: calendar)
        XCTAssertEqual(second.dayKeys, [key(1), key(2), key(7)])
    }

    func test_startTomorrow_oneDay_coversOnlyTomorrow() {
        let started = PauseEngine.start(.sick, days: 1, startsTomorrow: true, now: date(7, hour: 21, minute: 30), previous: nil, calendar: calendar)
        XCTAssertEqual(started.dayKeys, [key(8)])
        XCTAssertEqual(started.start, date(8, hour: 0))
        XCTAssertEqual(started.resumeAt, date(9, hour: 0))
        XCTAssertEqual(PauseEngine.heldUntil(.daily, pause: started, now: date(7, hour: 21, minute: 30)), date(9, hour: 0))
    }

    func test_startTomorrow_leavesTodayOutOfDayKeys() {
        let started = PauseEngine.start(.travel, days: PauseEngine.defaultDays, startsTomorrow: true, now: date(7, hour: 21), previous: nil, calendar: calendar)
        XCTAssertEqual(started.dayKeys, [key(8), key(9), key(10)])
        XCTAssertEqual(started.resumeAt, date(11, hour: 0))
        XCTAssertEqual(
            PauseEngine.resumeDay(startsTomorrow: true, days: PauseEngine.defaultDays, now: date(7, hour: 21), calendar: calendar),
            started.resumeAt
        )
    }

    func test_end_early_keepsTodayAndFreesLaterDays() {
        let ended = PauseEngine.end(pause(), now: date(8, hour: 10), calendar: calendar)
        XCTAssertEqual(ended.dayKeys, [key(7), key(8)])
        XCTAssertEqual(ended.resumeAt, date(8, hour: 10))
        XCTAssertFalse(PauseEngine.isActive(ended, now: date(8, hour: 10)))
    }

    func test_endSameDayAsStart_freesToday() {
        let ended = PauseEngine.end(pause(), now: date(7, hour: 20, minute: 5), calendar: calendar)
        XCTAssertTrue(ended.dayKeys.isEmpty)
    }

    func test_endSameDayAsStart_keepsEarlierPausedDays() {
        let first = pause(days: 2, from: date(1, hour: 9))
        let second = PauseEngine.start(.travel, days: 3, now: date(7, hour: 9), previous: first, calendar: calendar)
        let ended = PauseEngine.end(second, now: date(7, hour: 9, minute: 1), calendar: calendar)
        XCTAssertEqual(ended.dayKeys, [key(1), key(2)])
    }

    // MARK: - Reminders

    func test_heldUntil_medication_isNeverHeld() {
        XCTAssertNil(PauseEngine.heldUntil(.medication, pause: pause(), now: date(8)))
    }

    func test_heldUntil_everyOtherSource_isHeldToResume() {
        for source in PauseEngine.ReminderSource.allCases where source != .medication {
            XCTAssertEqual(PauseEngine.heldUntil(source, pause: pause(), now: date(8)), date(10, hour: 0), "\(source)")
        }
    }

    func test_heldUntil_afterResume_isNotHeld() {
        XCTAssertNil(PauseEngine.heldUntil(.daily, pause: pause(), now: date(10, hour: 0)))
    }

    func test_deferring_everyDayRepeat_becomesOneShotOnFirstDayBack() {
        let everyday = ReminderTriggerEngine.Trigger(
            key: "everyday",
            components: DateComponents(hour: 12, minute: 30),
            repeats: true,
            nextFireDate: date(8, hour: 12, minute: 30)
        )
        let deferred = PauseEngine.deferring([everyday], until: date(10, hour: 0), calendar: calendar)
        // One in, one out: a pause never takes pending slots from doses.
        XCTAssertEqual(deferred.count, 1)
        XCTAssertEqual(deferred.first?.key, "everyday")
        XCTAssertEqual(deferred.first?.repeats, false)
        XCTAssertEqual(deferred.first?.nextFireDate, date(10, hour: 12, minute: 30))
    }

    func test_deferring_weekdayRepeats_neverAddTriggers() {
        let week = (1...7).map { weekday in
            ReminderTriggerEngine.Trigger(
                key: "w\(weekday)",
                components: DateComponents(hour: 7, minute: 0, weekday: weekday),
                repeats: true,
                nextFireDate: calendar.nextDate(
                    after: date(7, hour: 20), matching: DateComponents(hour: 7, minute: 0, weekday: weekday),
                    matchingPolicy: .nextTime
                )!
            )
        }
        let deferred = PauseEngine.deferring(week, until: date(21, hour: 0), calendar: calendar)
        XCTAssertEqual(deferred.count, week.count)
        XCTAssertTrue(deferred.allSatisfy { !$0.repeats && $0.nextFireDate >= date(21, hour: 0) })
        XCTAssertEqual(Set(deferred.map(\.key)), Set(week.map(\.key)))
    }

    func test_deferring_repeatNextRingingAfterPause_staysRepeating() {
        let saturday = ReminderTriggerEngine.Trigger(
            key: "w7",
            components: DateComponents(hour: 9, minute: 0, weekday: 7),
            repeats: true,
            nextFireDate: date(12, hour: 9)
        )
        XCTAssertEqual(PauseEngine.deferring([saturday], until: date(10, hour: 0), calendar: calendar), [saturday])
    }

    func test_deferring_oneShotInsidePause_movesToItsWeekdayAfter() {
        let tuesday = ReminderTriggerEngine.Trigger(
            key: "w3",
            components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date(8, hour: 7)),
            repeats: false,
            nextFireDate: date(8, hour: 7)
        )
        let deferred = PauseEngine.deferring([tuesday], until: date(10, hour: 0), calendar: calendar)
        XCTAssertEqual(deferred.map(\.nextFireDate), [date(15, hour: 7)])
    }

    func test_deferring_noPause_keepsTriggers() {
        let trigger = ReminderTriggerEngine.Trigger(
            key: "everyday", components: DateComponents(hour: 8, minute: 0), repeats: true, nextFireDate: date(8, hour: 8)
        )
        XCTAssertEqual(PauseEngine.deferring([trigger], until: nil, calendar: calendar), [trigger])
    }

    func test_noticeDate_ringsOnFirstDayBackInTheMorning() {
        XCTAssertEqual(PauseEngine.noticeDate(for: pause(), now: date(8), calendar: calendar), date(10, hour: PauseEngine.noticeHour))
        XCTAssertNil(PauseEngine.noticeDate(for: pause(), now: date(10, hour: 1), calendar: calendar))
    }

    // MARK: - Neutral days

    func test_minimumDay_pausedYesterday_isNotAMissedDay() {
        let summary = MinimumDayEngine.summary(
            metDayKeys: [key(7)], metToday: false, now: date(9),
            pausedDayKeys: [key(8)], calendar: calendar
        )
        XCTAssertEqual(summary.status, .keepGoing)
    }

    func test_minimumDay_pausedDaysInWeek_lowerTheWeeksGoal() {
        let summary = MinimumDayEngine.summary(
            metDayKeys: [key(7), key(8)], metToday: false, now: date(11),
            pausedDayKeys: [key(9), key(10), key(11)], calendar: calendar
        )
        XCTAssertEqual(summary.weeklyGoal, 2)
        XCTAssertEqual(summary.weekProgress, 1)
    }

    func test_minimumDay_pausedDayMetAnyway_countsAsMetNotAsDayOff() {
        let summary = MinimumDayEngine.summary(
            metDayKeys: [key(7), key(8)], metToday: false, now: date(9),
            pausedDayKeys: [key(8), key(9)], calendar: calendar
        )
        XCTAssertEqual(summary.metThisWeek, 2)
        XCTAssertEqual(summary.weeklyGoal, MinimumDay.weeklyGoal - 1)
    }

    func test_minimumDay_weekFullyPaused_goalIsNeverBelowOne() {
        XCTAssertEqual(MinimumDayEngine.weeklyGoal(pausedDays: 7), 1)
        XCTAssertEqual(MinimumDayEngine.weeklyGoal(pausedDays: 0), MinimumDay.weeklyGoal)
    }

    func test_bridgedRun_pausedDayBetweenDoneDays_neitherCountsNorBreaks() {
        let done: Set<String> = [key(7), key(9)]
        let isDone = { (day: Date) in done.contains(DayKey.compact(day, calendar: self.calendar)) }
        let withPause = StreakFreezeService.bridgedRun(
            endingAt: date(9), isDone: isDone, frozenDayKeys: [], pausedDayKeys: [key(8)], calendar: calendar
        )
        let without = StreakFreezeService.bridgedRun(endingAt: date(9), isDone: isDone, frozenDayKeys: [], calendar: calendar)
        XCTAssertEqual(withPause, 2)
        XCTAssertEqual(without, 1)
    }

    func test_habitStreak_pausedMissedDay_isNeutral() {
        let habit = Habit(
            id: UUID(), name: "Walk", iconSymbol: "figure.walk", tintHex: 0x5BC489,
            schedule: .daily, targetValue: nil, createdAt: .distantPast
        )
        let entries = [7, 9].map { HabitEntry(habitId: habit.id, date: date($0)) }
        let summary = HabitsService.summary(
            for: habit, entries: entries, pausedDayKeys: [key(8)], on: date(9), calendar: calendar
        )
        XCTAssertEqual(summary.currentStreak, 2)
        XCTAssertEqual(summary.bestStreak, 2)
    }

    // MARK: - Weekly habits

    private func weekly(pausedNovember days: ClosedRange<Int>?) -> (current: Int, best: Int) {
        let done = Set([2, 3, 4, 16, 17, 18].map { date($0, month: 11) })
        let paused = Set((days.map(Array.init) ?? []).map { key($0, month: 11) })
        return HabitsService.weeklyStreaks(
            target: 3, completedDays: done, pausedDayKeys: paused,
            on: date(18, month: 11), allowsMissingWeek: true, calendar: calendar
        )
    }

    func test_weeklyHabit_fullyPausedWeek_bridgesTheRun() {
        let streaks = weekly(pausedNovember: 9...15)
        XCTAssertEqual(streaks.current, 2)
        XCTAssertEqual(streaks.best, 2)
    }

    func test_weeklyHabit_pauseLeavingTooFewDays_isNeutral() {
        XCTAssertEqual(weekly(pausedNovember: 9...13).current, 2)
    }

    func test_weeklyHabit_pauseLeavingEnoughDays_stillBreaks() {
        XCTAssertEqual(weekly(pausedNovember: 9...11).current, 1)
        XCTAssertEqual(weekly(pausedNovember: nil).current, 1)
    }
}
