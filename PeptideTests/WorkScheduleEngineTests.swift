import XCTest
@testable import Peptide

final class WorkScheduleEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private typealias Shift = WorkSchedule.Shift
    private typealias Engine = WorkScheduleEngine

    /// 2026-10-`day` at the given time; the 19th is a Monday.
    private func october(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute)) ?? Date()
    }

    private func minutes(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

    private func shift(_ start: Int, _ end: Int, breakAt: Int? = nil, breakMinutes: Int = 30) -> Shift {
        Shift(start: minutes(start), end: minutes(end), breakStart: breakAt.map { minutes($0) }, breakMinutes: breakMinutes)
    }

    /// Monday to Friday on `shift`, switched on.
    private func weekdays(_ shift: Shift, commute: Int = 0) -> WorkSchedule {
        WorkSchedule(
            isEnabled: true,
            weekly: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, shift) }),
            extraShifts: [:],
            daysOff: [],
            commuteMinutes: commute,
            updatedAt: october(1)
        )
    }

    private func blocks(_ today: Shift?, yesterday: Shift? = nil, commute: Int = 0) -> [Engine.Block] {
        Engine.blocks(today: today, yesterday: yesterday, commute: commute)
    }

    // MARK: - Moving a reminder

    func test_lunchAtWork_withBreak_movesToTheBreak() {
        let day = blocks(shift(8, 17, breakAt: 12))

        XCTAssertEqual(Engine.minute(for: minutes(11), rule: .breakOrNearest, blocks: day), minutes(12))
        XCTAssertEqual(Engine.minute(for: minutes(12, 30), rule: .breakOrNearest, blocks: day), minutes(12))
    }

    func test_lunchInsideTheBreak_staysPut() {
        let day = blocks(shift(8, 17, breakAt: 12))

        XCTAssertEqual(Engine.minute(for: minutes(12, 10), rule: .breakOrNearest, blocks: day), minutes(12, 10))
    }

    func test_reminderOutsideWork_staysPut() {
        let day = blocks(shift(8, 17))

        XCTAssertEqual(Engine.minute(for: minutes(19), rule: .afterWork, blocks: day), minutes(19))
        XCTAssertEqual(Engine.minute(for: minutes(7), rule: .beforeWork, blocks: day), minutes(7))
    }

    func test_supplementAtWork_withoutBreak_movesToTheNearerEnd() {
        let day = blocks(shift(8, 17))

        XCTAssertEqual(Engine.minute(for: minutes(9), rule: .breakOrNearest, blocks: day), minutes(7, 45))
        XCTAssertEqual(Engine.minute(for: minutes(16), rule: .breakOrNearest, blocks: day), minutes(17, 15))
    }

    func test_breakfastAtWork_movesBeforeLeaving_commuteIncluded() {
        let day = blocks(shift(7, 16), commute: 30)

        XCTAssertEqual(Engine.minute(for: minutes(8, 30), rule: .beforeWork, blocks: day), minutes(6, 15))
    }

    func test_dinnerDuringAnEveningShift_movesAfterIt() {
        let day = blocks(shift(14, 22))

        XCTAssertEqual(Engine.minute(for: minutes(19), rule: .afterWork, blocks: day), minutes(22, 15))
    }

    func test_dinnerDuringANightShift_movesBeforeIt_asAfterIsTomorrow() {
        let day = blocks(shift(18, 2))

        XCTAssertEqual(Engine.minute(for: minutes(19), rule: .afterWork, blocks: day), minutes(17, 45))
    }

    func test_nightShiftFromYesterday_blocksTheMorning() {
        let day = blocks(nil, yesterday: shift(22, 6))

        XCTAssertEqual(Engine.minute(for: minutes(5, 30), rule: .beforeWork, blocks: day), minutes(6, 15))
    }

    // MARK: - Workouts

    func test_workoutDuringWork_movesToAfterWork() {
        let day = blocks(shift(8, 17), commute: 30)

        XCTAssertEqual(Engine.minute(for: minutes(17), rule: .training, blocks: day), minutes(17, 45))
    }

    func test_workoutJustBeforeAShift_movesWhereAWholeSessionFits() {
        let day = blocks(shift(18, 23))

        XCTAssertEqual(Engine.minute(for: minutes(17, 30), rule: .training, blocks: day), minutes(16, 45))
    }

    func test_workoutWithoutWork_keepsItsTime_evenLate() {
        XCTAssertEqual(Engine.minute(for: minutes(21, 30), rule: .training, blocks: []), minutes(21, 30))
    }

    func test_dayLongShift_leavesNoRoomToTrain() {
        var schedule = weekdays(shift(6, 21))
        schedule.commuteMinutes = 15

        XCTAssertNil(Engine.minute(for: minutes(17), rule: .training, blocks: Engine.blocks(on: october(19), schedule: schedule, calendar: calendar)))
        XCTAssertFalse(Engine.hasRoomToTrain(on: october(19), schedule: schedule, calendar: calendar))
        XCTAssertTrue(Engine.hasRoomToTrain(on: october(24), schedule: schedule, calendar: calendar), "Saturday is off")
    }

    // MARK: - The schedule

    func test_switchedOff_hasNoBlocks() {
        var schedule = weekdays(shift(8, 17))
        schedule.isEnabled = false

        XCTAssertTrue(Engine.blocks(on: october(19), schedule: schedule, calendar: calendar).isEmpty)
    }

    func test_singleDayOff_andExtraShift_replaceTheUsualWeek() {
        var schedule = weekdays(shift(8, 17))
        schedule.daysOff = [DayKey.dashed(october(19), calendar: calendar)]
        schedule.extraShifts = [DayKey.dashed(october(24), calendar: calendar): shift(10, 14)]

        XCTAssertNil(schedule.shift(on: october(19), calendar: calendar))
        XCTAssertEqual(schedule.shift(on: october(20), calendar: calendar), shift(8, 17))
        XCTAssertEqual(schedule.shift(on: october(24), calendar: calendar), shift(10, 14))
        XCTAssertTrue(schedule.isException(october(24), calendar: calendar))
    }

    func test_pruned_dropsPastExceptionsOnly() {
        var schedule = weekdays(shift(8, 17))
        schedule.daysOff = [DayKey.dashed(october(18), calendar: calendar), DayKey.dashed(october(20), calendar: calendar)]

        XCTAssertEqual(schedule.pruned(before: october(19, 9), calendar: calendar).daysOff, [DayKey.dashed(october(20), calendar: calendar)])
    }

    func test_workdays_countsTheWeeksShifts() {
        var schedule = weekdays(shift(8, 17))
        schedule.daysOff = [DayKey.dashed(october(21), calendar: calendar)]

        XCTAssertEqual(Engine.workdays(inWeekStarting: october(19), schedule: schedule, calendar: calendar), 4)
    }

    func test_longShift_isAtLeastNineHoursOfWork() {
        XCTAssertTrue(Engine.isLongShift(on: october(19), schedule: weekdays(shift(7, 17, breakAt: 12)), calendar: calendar))
        XCTAssertFalse(Engine.isLongShift(on: october(19), schedule: weekdays(shift(8, 17, breakAt: 12)), calendar: calendar))
    }

    func test_minutesBeforeWork_isTheTimeUntilLeaving() {
        let day = blocks(shift(16, 22), commute: 30)

        XCTAssertEqual(Engine.minutesBeforeWork(from: minutes(14), blocks: day), 75)
        XCTAssertNil(Engine.minutesBeforeWork(from: minutes(17), blocks: day))
        XCTAssertNil(Engine.minutesBeforeWork(from: minutes(14), blocks: []))
    }

    func test_bedtime_givesAFullNightBeforeAnEarlyShift() {
        XCTAssertEqual(Engine.bedtime(before: shift(7, 16), commute: 30, latest: minutes(23)), minutes(21, 30))
        XCTAssertNil(Engine.bedtime(before: shift(14, 22), commute: 0, latest: minutes(23)))
        XCTAssertNil(Engine.bedtime(before: nil, commute: 0, latest: minutes(23)))
    }

    // MARK: - Reminder plans

    func test_dailyLunchReminder_ringsInTheBreakOnWorkdays() {
        var settings = DailyReminderSettings.defaults(training: nil)
        settings.slots[.lunch]?.isEnabled = true
        let plan = DailyReminderEngine.plan(
            settings: settings, trainingWeekdays: [], now: october(19, 6), calendar: calendar,
            work: weekdays(shift(8, 17, breakAt: 12))
        ) { _, _ in false }

        XCTAssertEqual(plan.count, 7)
        XCTAssertEqual(plan.first?.fireDate, october(19, 12))
        XCTAssertEqual(plan.first { calendar.component(.weekday, from: $0.fireDate) == 7 }?.fireDate, october(24, 12, 30))
        XCTAssertTrue(plan.allSatisfy(\.trigger.repeats))
    }

    func test_workoutReminder_quietOnADayWithNoRoom() {
        var settings = DailyReminderSettings.defaults(training: nil)
        settings.slots[.workout]?.isEnabled = true
        let plan = DailyReminderEngine.plan(
            settings: settings, trainingWeekdays: [], now: october(19, 6), calendar: calendar,
            work: weekdays(shift(6, 21))
        ) { _, _ in false }

        XCTAssertEqual(Set(plan.map { calendar.component(.weekday, from: $0.fireDate) }), [1, 7])
    }

    func test_dayOffOnAFullWorkday_getsItsWorkoutReminderBack() {
        var settings = DailyReminderSettings.defaults(training: nil)
        settings.slots[.workout]?.isEnabled = true
        var schedule = weekdays(shift(6, 21))
        schedule.daysOff = [DayKey.dashed(october(21), calendar: calendar)]
        let plan = DailyReminderEngine.plan(
            settings: settings, trainingWeekdays: [], now: october(19, 6), calendar: calendar, work: schedule
        ) { _, _ in false }

        let wednesday = plan.first { calendar.component(.weekday, from: $0.fireDate) == 4 }
        XCTAssertEqual(wednesday?.fireDate, october(21, 17))
        XCTAssertEqual(wednesday?.trigger.repeats, false)
    }

    func test_singleShiftOnADayOff_movesThatDaysReminderOnce() {
        var settings = DailyReminderSettings.defaults(training: nil)
        settings.slots[.dinner]?.isEnabled = true
        var schedule = weekdays(shift(8, 17))
        schedule.extraShifts = [DayKey.dashed(october(24), calendar: calendar): shift(14, 22)]
        let plan = DailyReminderEngine.plan(
            settings: settings, trainingWeekdays: [], now: october(19, 6), calendar: calendar, work: schedule
        ) { _, _ in false }

        let saturday = plan.first { calendar.component(.weekday, from: $0.fireDate) == 7 }
        XCTAssertEqual(saturday?.fireDate, october(24, 22, 15))
        XCTAssertEqual(saturday?.trigger.repeats, false)
    }

    func test_supplementAtWork_waitsForTheBreak() {
        let supplement = Supplement(name: "Creatine", dose: "5 g", minuteOfDay: minutes(10), reminderEnabled: true)
        let plan = SupplementEngine.reminderPlan(
            [supplement], now: october(19, 6), calendar: calendar, work: weekdays(shift(8, 17, breakAt: 12))
        )

        XCTAssertEqual(plan.first?.fireDate, october(19, 12))
    }

    private let mealTimes = SupplementPlanEngine.Times(breakfast: 8 * 60, lunch: 12 * 60 + 30, dinner: 18 * 60, workout: 17 * 60)

    private func withDinner() -> Supplement {
        Supplement(name: "Omega-3", minuteOfDay: minutes(18), reminderEnabled: true, moment: .dinner)
    }

    func test_dinnerSupplementOnAnEveningShift_ringsWithTheMovedDinnerReminder() {
        let dinner = ReminderMergeEngine.Anchor(minute: minutes(18), thread: "daily-dinner", kind: .dinner)
        let plan = SupplementEngine.reminderPlan(
            [withDinner()], now: october(19, 6), calendar: calendar, anchors: [dinner],
            work: weekdays(shift(14, 22)), times: mealTimes
        )

        XCTAssertEqual(plan.first?.fireDate, october(19, 22, 15), "Dinner moves after the shift, not to before it")
        XCTAssertEqual(plan.first?.joined, dinner)
    }

    func test_dinnerSupplementWithTheDinnerReminderOff_stillFollowsDinner() {
        let plan = SupplementEngine.reminderPlan(
            [withDinner()], now: october(19, 6), calendar: calendar, work: weekdays(shift(14, 22)), times: mealTimes
        )

        XCTAssertEqual(plan.first?.fireDate, october(19, 22, 15))
    }

    func test_dinnerSupplementOnADayOff_keepsDinnerTime() {
        let plan = SupplementEngine.reminderPlan(
            [withDinner()], now: october(19, 6), calendar: calendar, work: weekdays(shift(14, 22)), times: mealTimes
        )

        let saturday = plan.first { calendar.component(.weekday, from: $0.fireDate) == 7 }
        XCTAssertEqual(saturday?.fireDate, october(24, 18))
    }

    func test_fixedTimeSupplementOnAWorkday_waitsForTheBreakAsBefore() {
        let fixed = Supplement(name: "Creatine", minuteOfDay: minutes(10), reminderEnabled: true)
        let plan = SupplementEngine.reminderPlan(
            [fixed], now: october(19, 6), calendar: calendar,
            work: weekdays(shift(8, 17, breakAt: 12)), times: mealTimes
        )

        XCTAssertEqual(plan.first?.fireDate, october(19, 12))
    }

    func test_firedMinute_fixedTimeAtWork_isTheBreak() {
        let fixed = Supplement(name: "Creatine", minuteOfDay: minutes(10), reminderEnabled: true)

        let minute = SupplementEngine.firedMinute(
            fixed, on: october(19, 6), times: mealTimes, work: weekdays(shift(8, 17, breakAt: 12)), calendar: calendar
        )

        XCTAssertEqual(minute, minutes(12))
    }

    func test_firedMinute_dinnerOnAnEveningShift_movesWithDinner() {
        let minute = SupplementEngine.firedMinute(
            withDinner(), on: october(19, 6), times: mealTimes, work: weekdays(shift(14, 22)), calendar: calendar
        )

        XCTAssertEqual(minute, minutes(22, 15))
    }

    func test_firedMinute_dayOff_keepsItsTime() {
        let minute = SupplementEngine.firedMinute(
            withDinner(), on: october(24, 6), times: mealTimes, work: weekdays(shift(14, 22)), calendar: calendar
        )

        XCTAssertEqual(minute, minutes(18))
    }

    func test_bedtimeSupplement_userBedtimeSet_ringsHalfAnHourBefore() {
        var schedule = weekdays(shift(8, 17))
        schedule.bedtimeMinutes = minutes(23)
        let times = SupplementPlanEngine.Times(
            breakfast: 8 * 60, lunch: 12 * 60 + 30, dinner: 18 * 60, workout: 17 * 60,
            bedtime: SupplementPlanEngine.bedtime(work: schedule, beforeWorkday: true)
        )
        let magnesium = Supplement(
            name: "Magnesium", minuteOfDay: times.minute(of: .bedtime), reminderEnabled: true, moment: .bedtime
        )
        let plan = SupplementEngine.reminderPlan(
            [magnesium], now: october(19, 6), calendar: calendar, work: schedule, times: times
        )

        XCTAssertEqual(plan.first?.fireDate, october(19, 22, 30))
    }

    func test_movedTrigger_isAOneShotThatDay() {
        let slot = ReminderTriggerEngine.Slot(weekday: 2, hour: 12, minute: 0)
        let triggers = ReminderTriggerEngine.triggers(
            for: [slot], now: october(19, 6), calendar: calendar,
            isSkipped: { _ in false },
            moved: { _ in self.october(19, 13) }
        )

        XCTAssertEqual(triggers.first?.repeats, false)
        XCTAssertEqual(triggers.first?.nextFireDate, october(19, 13))
    }

    // MARK: - Today and sync

    func test_checklist_dayWithNoRoomToTrain_isRest() {
        var profile = UserProfile.fresh
        profile.workSchedule = weekdays(shift(6, 21))
        let state = TodayChecklistEngine.state(
            profile: profile, consumption: .empty(on: october(19), calendar: calendar), trainedToday: false,
            now: october(19, 12), calendar: calendar
        )

        XCTAssertFalse(state.isTrainingDay)
        XCTAssertTrue(state.isDone(.training))
    }

    func test_storedProfile_roundTrip_keepsWorkSchedule() throws {
        var profile = UserProfile.fresh
        profile.workSchedule = weekdays(shift(8, 17, breakAt: 12), commute: 15)

        XCTAssertEqual(try StoredProfile.make(from: profile).toUserProfile().workSchedule, profile.workSchedule)
    }

    func test_reconcile_keepsNewerWorkSchedule() {
        var primary = UserProfile.fresh
        primary.workSchedule = weekdays(shift(8, 17))
        var other = UserProfile.fresh
        var newer = weekdays(shift(9, 18))
        newer.updatedAt = october(2)
        other.workSchedule = newer

        XCTAssertEqual(ProfileMergeEngine.reconcile(primary, with: other).workSchedule, newer)
        XCTAssertEqual(ProfileMergeEngine.reconcile(other, with: primary).workSchedule, newer)
    }

    // MARK: - Short rest between shifts

    private func shortRestShift(_ start: Int, _ end: Int) -> WorkSchedule.Shift {
        WorkSchedule.Shift(start: start, end: end, breakStart: nil, breakMinutes: 0)
    }

    func test_earliestBedtime_homeFromEveningShift_isHalfAnHourLaterOnTheQuarter() {
        let tonight = [WorkScheduleEngine.Block(start: 13 * 60 + 40, end: 22 * 60 + 40, pause: nil)]
        XCTAssertEqual(WorkScheduleEngine.earliestBedtime(after: tonight), 23 * 60 + 15)
        XCTAssertEqual(WorkScheduleEngine.bedtime(22 * 60 + 30, after: tonight), 23 * 60 + 15)
        XCTAssertEqual(WorkScheduleEngine.bedtime(23 * 60 + 30, after: tonight), 23 * 60 + 30)
    }

    func test_earliestBedtime_shiftPastMidnight_staysOnTonightsClock() {
        // 16:00 to 00:30 with a 15 min commute: home 00:45, bed 01:15.
        let blocks = WorkScheduleEngine.blocks(
            today: shortRestShift(16 * 60, 30), yesterday: nil, commute: 15
        )
        XCTAssertEqual(WorkScheduleEngine.bedtime(23 * 60, after: blocks), 25 * 60 + 15)
    }

    func test_earliestBedtime_nightShiftOrNoWork_leavesBedtime() {
        let night = WorkScheduleEngine.blocks(today: shortRestShift(22 * 60, 6 * 60), yesterday: nil, commute: 0)
        XCTAssertEqual(WorkScheduleEngine.bedtime(23 * 60, after: night), 23 * 60)
        XCTAssertEqual(WorkScheduleEngine.bedtime(23 * 60, after: []), 23 * 60)
    }

    func test_restMinutes_overMidnightShiftThenEarlyShift_isShort() {
        let late = shortRestShift(16 * 60, 30)
        let early = shortRestShift(7 * 60, 15 * 60)
        XCTAssertEqual(WorkScheduleEngine.restMinutes(after: late, before: early), 6 * 60 + 30)
        XCTAssertTrue(WorkScheduleEngine.isShortRest(after: late, before: early))
    }

    func test_isShortRest_elevenHoursOrDayOff_isNot() {
        let evening = shortRestShift(14 * 60, 22 * 60)
        XCTAssertFalse(WorkScheduleEngine.isShortRest(after: evening, before: shortRestShift(9 * 60, 17 * 60)))
        XCTAssertFalse(WorkScheduleEngine.isShortRest(after: evening, before: nil))
        XCTAssertFalse(WorkScheduleEngine.isShortRest(after: nil, before: shortRestShift(6 * 60, 14 * 60)))
    }

    func test_shortRestWake_eveningThenEarlyShift_isTomorrowsWakeOnTonightsClock() {
        let wake = WorkScheduleEngine.shortRestWake(
            today: shortRestShift(14 * 60, 22 * 60), tomorrow: shortRestShift(6 * 60, 14 * 60), commute: 30, morning: 60
        )
        XCTAssertEqual(wake, 24 * 60 + 4 * 60 + 30)
    }

    func test_shortRestWake_afterNightShift_isNil() {
        XCTAssertNil(WorkScheduleEngine.shortRestWake(
            today: shortRestShift(22 * 60, 6 * 60), tomorrow: shortRestShift(14 * 60, 22 * 60), commute: 0, morning: 60
        ))
    }
}
