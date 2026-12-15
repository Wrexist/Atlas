import XCTest
@testable import Peptide

/// The work hours' own settings, rotations and what they learn from
/// sleep, meals and workouts.
final class WorkScheduleAdaptTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        c.firstWeekday = 2
        return c
    }()

    private typealias Shift = WorkSchedule.Shift
    private typealias Engine = WorkScheduleEngine

    /// 2026-10-`day` at the given time; the 19th is a Monday.
    private func october(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute)) ?? Date()
    }

    private func minutes(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

    private func shift(_ start: Int, _ end: Int, breakAt: Int? = nil) -> Shift {
        Shift(start: minutes(start), end: minutes(end), breakStart: breakAt.map { minutes($0) }, breakMinutes: 30)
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

    /// A night that ends on October `day` at `hour:minute` after
    /// `asleep` minutes of sleep.
    private func night(waking day: Int, _ hour: Int, _ minute: Int = 0, asleep: Int) -> SleepScoreEngine.Night {
        let end = october(day, hour, minute)
        return SleepScoreEngine.Night(
            start: end.addingTimeInterval(-Double(asleep) * 60), end: end,
            deep: 0, core: Double(asleep) * 60, rem: 0, unspecified: 0, awake: 0
        )
    }

    // MARK: - Rotation

    func test_twoWeekRotation_secondWeekUsesItsOwnShifts() {
        var schedule = weekdays(shift(8, 17))
        schedule.setRotation(weeks: 2, now: october(19, 9), calendar: calendar)
        schedule.weekly[WorkSchedule.key(week: 1, weekday: 2)] = nil

        XCTAssertEqual(schedule.shift(on: october(19), calendar: calendar), shift(8, 17))
        XCTAssertNil(schedule.shift(on: october(26), calendar: calendar))
        XCTAssertEqual(schedule.shift(on: october(26 + 7), calendar: calendar), shift(8, 17))
        XCTAssertTrue(schedule.isException(october(26), calendar: calendar))
        XCTAssertFalse(schedule.hasSingleDayChange(october(26), calendar: calendar))
    }

    func test_setRotation_keepsThisWeekAndCopiesWeekOne() {
        var schedule = weekdays(shift(8, 17))
        schedule.setRotation(weeks: 3, now: october(28), calendar: calendar)

        XCTAssertEqual(schedule.rotationWeek(of: october(28), calendar: calendar), 0)
        XCTAssertEqual(schedule.patternShift(week: 2, weekday: 4), shift(8, 17))

        schedule.anchor(week: 2, at: october(28), calendar: calendar)
        XCTAssertEqual(schedule.rotationWeek(of: october(28), calendar: calendar), 2)
        XCTAssertEqual(schedule.rotationWeek(of: october(21), calendar: calendar), 1)

        schedule.setRotation(weeks: 1, now: october(28), calendar: calendar)
        XCTAssertEqual(Set(schedule.weekly.keys), Set(2...6))
    }

    // MARK: - The user's own settings

    func test_longerGap_movesBreakfastFurtherFromWork() {
        var schedule = weekdays(shift(8, 17))
        schedule.bufferMinutes = 30
        let day = Engine.blocks(on: october(19), schedule: schedule, calendar: calendar)

        XCTAssertEqual(Engine.minute(for: minutes(8, 30), rule: .beforeWork, blocks: day, tuning: schedule.tuning(.breakfast, planned: minutes(8, 30))), minutes(7, 30))
    }

    func test_longerWorkout_needsMoreRoom() {
        var schedule = weekdays(Shift(start: minutes(6), end: minutes(20, 45), breakStart: nil, breakMinutes: 0))
        XCTAssertTrue(Engine.hasRoomToTrain(on: october(19), schedule: schedule, calendar: calendar))

        schedule.trainingMinutes = 90
        XCTAssertFalse(Engine.hasRoomToTrain(on: october(19), schedule: schedule, calendar: calendar))
    }

    func test_remindersSwitchedOff_keepTheirTimeAtWork() {
        var settings = DailyReminderSettings.defaults(training: nil)
        settings.slots[.lunch]?.isEnabled = true
        let planned = settings.slot(.lunch)
        var schedule = weekdays(shift(8, 17, breakAt: 14))
        schedule.adapts.remove(.reminders)

        let plan = DailyReminderEngine.plan(
            settings: settings, trainingWeekdays: [], now: october(19, 6), calendar: calendar, work: schedule
        ) { _, _ in false }

        XCTAssertNil(schedule.planning(.reminders))
        XCTAssertNotNil(schedule.planning(.training))
        XCTAssertEqual(plan.first?.fireDate, october(19, planned.hour, planned.minute))
    }

    // MARK: - Learned times

    func test_learnedLunchTime_isUsedOnWorkdaysWhenFree() {
        var schedule = weekdays(shift(8, 17, breakAt: 12))
        schedule.learned = WorkSchedule.Learned(
            sleepMinutes: nil, morningMinutes: nil, workdayTimes: ["lunch": minutes(12, 10)], nights: 0, learnedAt: october(19)
        )
        schedule.acceptedTimes = ["lunch.workday"]
        let workday = Engine.blocks(on: october(19), schedule: schedule, calendar: calendar)

        XCTAssertEqual(Engine.minute(for: minutes(11), rule: .breakOrNearest, blocks: workday, tuning: schedule.tuning(.lunch, planned: minutes(11))), minutes(12, 10))
        XCTAssertEqual(Engine.minute(for: minutes(11), rule: .breakOrNearest, blocks: [], tuning: schedule.tuning(.lunch, planned: minutes(11))), minutes(11))

        schedule.learns = false
        XCTAssertEqual(Engine.minute(for: minutes(11), rule: .breakOrNearest, blocks: workday, tuning: schedule.tuning(.lunch, planned: minutes(11))), minutes(12))
    }

    func test_learnedTrainingTime_isUsedWhenASessionFits() {
        var schedule = weekdays(shift(8, 17))
        schedule.learned = WorkSchedule.Learned(
            sleepMinutes: nil, morningMinutes: nil, workdayTimes: ["workout": minutes(6)], nights: 0, learnedAt: october(19)
        )
        schedule.acceptedTimes = ["workout.workday"]
        let workday = Engine.blocks(on: october(19), schedule: schedule, calendar: calendar)

        XCTAssertEqual(Engine.minute(for: minutes(18), rule: .training, blocks: workday, tuning: schedule.tuning(.workout, planned: minutes(18))), minutes(6))

        schedule.learned?.workdayTimes["workout"] = minutes(16)
        XCTAssertEqual(Engine.minute(for: minutes(18), rule: .training, blocks: workday, tuning: schedule.tuning(.workout, planned: minutes(18))), minutes(18))
    }

    func test_bedtime_followsLearnedSleep_untilTheUserSetsTheirOwn() {
        var schedule = weekdays(shift(7, 16), commute: 30)
        schedule.learned = WorkSchedule.Learned(
            sleepMinutes: 450, morningMinutes: 45, workdayTimes: [:], nights: 20, learnedAt: october(19)
        )

        XCTAssertEqual(schedule.sleepNeed, 450)
        XCTAssertEqual(schedule.morningNeed, 45)
        XCTAssertEqual(
            Engine.bedtime(before: shift(7, 16), commute: 30, latest: minutes(23, 30), sleep: schedule.sleepNeed, morning: schedule.morningNeed),
            minutes(22)
        )

        schedule.sleepMinutes = 540
        schedule.pinned.insert(.sleep)
        XCTAssertEqual(schedule.sleepNeed, 540)
        XCTAssertFalse(schedule.isLearned(.sleep))
        XCTAssertTrue(schedule.isLearned(.morning))
    }

    // MARK: - Learning

    func test_learn_findsSleepMorningMealsAndWorkouts() {
        let schedule = weekdays(shift(8, 17, breakAt: 12), commute: 30)
        let nights = [17, 18, 24, 25].map { night(waking: $0, 8, asleep: 510) }
            + (19...23).map { night(waking: $0, 6, 15, asleep: 390) }
        let meals = (19...23).map { (date: october($0, 11, 40), category: MealCategory.lunch) }
            + [(date: october(24, 13), category: MealCategory.lunch)]
        let workouts = (19...23).map { october($0, 17, 40) }

        let learned = WorkLearningEngine.learn(
            schedule: schedule, nights: nights, meals: meals, workouts: workouts, now: october(26, 12), calendar: calendar
        )

        XCTAssertEqual(learned.sleepMinutes, 510)
        XCTAssertEqual(learned.morningMinutes, 75)
        XCTAssertEqual(learned.workdayTimes["lunch"], minutes(11, 40))
        XCTAssertEqual(learned.workdayTimes["workout"], minutes(17, 45))
        XCTAssertNil(learned.workdayTimes["dinner"])
        XCTAssertNil(learned.dayOffTimes["lunch"], "one Saturday lunch is too little for a day-off time")
        XCTAssertEqual(learned.nights, 9)
    }

    // MARK: - Days off

    func test_learn_keepsWorkdaysAndDaysOffApart() {
        let schedule = weekdays(shift(8, 17, breakAt: 12))
        let offDays = [10, 11, 17, 18, 24, 25]
        let meals = (19...23).map { (date: october($0, 11, 40), category: MealCategory.lunch) }
            + offDays.map { (date: october($0, 13, 5), category: MealCategory.lunch) }
            + offDays.map { (date: october($0, 13, 50), category: MealCategory.lunch) }
        let weighIns = (19...23).map { october($0, 6, 10) } + offDays.map { october($0, 9, 30) }
        let workouts = (19...23).map { october($0, 17, 40) } + [10, 11, 17, 18, 24].map { october($0, 10, 5) }

        let learned = WorkLearningEngine.learn(
            schedule: schedule, nights: [], meals: meals, workouts: workouts, weighIns: weighIns,
            now: october(26, 12), calendar: calendar
        )

        XCTAssertEqual(learned.workdayTimes["lunch"], minutes(11, 40))
        XCTAssertEqual(learned.dayOffTimes["lunch"], minutes(13, 5), "a day's first lunch counts, not a second helping")
        XCTAssertEqual(learned.workdayTimes["weighIn"], minutes(6, 10))
        XCTAssertEqual(learned.dayOffTimes["weighIn"], minutes(9, 30))
        XCTAssertEqual(learned.workdayTimes["workout"], minutes(17, 45))
        XCTAssertEqual(learned.dayOffTimes["workout"], minutes(10))
    }

    func test_dayAfterANightShift_countsAsAWorkday() {
        var schedule = weekdays(shift(8, 17))
        schedule.weekly[6] = shift(22, 6)

        XCTAssertTrue(WorkLearningEngine.isWorkday(october(24, 3), schedule: schedule, calendar: calendar))
        XCTAssertFalse(WorkLearningEngine.isWorkday(october(25, 12), schedule: schedule, calendar: calendar))
    }

    func test_dayOffTime_isUsedOnlyOnDaysWithoutWork() {
        var schedule = weekdays(shift(8, 17, breakAt: 12))
        schedule.learned = WorkSchedule.Learned(
            sleepMinutes: nil, morningMinutes: nil,
            workdayTimes: ["lunch": minutes(12, 10)], dayOffTimes: ["lunch": minutes(13)],
            nights: 0, learnedAt: october(19)
        )
        let tuning = schedule.tuning(.lunch, planned: minutes(12, 30))
        let workday = Engine.blocks(on: october(19), schedule: schedule, calendar: calendar)

        XCTAssertEqual(Engine.minute(for: minutes(12, 30), rule: .breakOrNearest, blocks: [], tuning: tuning), minutes(13))
        XCTAssertEqual(Engine.minute(for: minutes(12, 30), rule: .breakOrNearest, blocks: workday, tuning: tuning), minutes(12, 10))

        let saturday = DailyReminderEngine.workSlots(minutes(12, 30), rule: .breakOrNearest, weekdays: [7], work: schedule, kind: .lunch)
        XCTAssertEqual(saturday.first?.hour, 13)
        XCTAssertEqual(saturday.first?.minute, 0)
        XCTAssertEqual(Engine.firing(minutes(12, 30), rule: .breakOrNearest, on: october(24), schedule: schedule, calendar: calendar, kind: .lunch), october(24, 13))

        schedule.learns = false
        XCTAssertEqual(Engine.minute(for: minutes(12, 30), rule: .breakOrNearest, blocks: [], tuning: schedule.tuning(.lunch, planned: minutes(12, 30))), minutes(12, 30))
    }

    func test_dayOffTrainingTime_needsTheWholeSessionInsideTrainingHours() {
        var schedule = weekdays(shift(8, 17))
        schedule.learned = WorkSchedule.Learned(
            sleepMinutes: nil, morningMinutes: nil, workdayTimes: [:], dayOffTimes: ["workout": minutes(10)],
            nights: 0, learnedAt: october(19)
        )
        schedule.acceptedTimes = ["workout.dayOff"]
        XCTAssertEqual(Engine.minute(for: minutes(17), rule: .training, blocks: [], tuning: schedule.tuning(.workout, planned: minutes(17))), minutes(10))

        schedule.learned?.dayOffTimes["workout"] = minutes(21, 30)
        XCTAssertEqual(Engine.minute(for: minutes(17), rule: .training, blocks: [], tuning: schedule.tuning(.workout, planned: minutes(17))), minutes(17))
    }

    func test_learnedWorkoutTimeKeptOwn_isNotUsed() {
        var schedule = weekdays(shift(8, 17))
        schedule.learned = WorkSchedule.Learned(
            sleepMinutes: nil, morningMinutes: nil, workdayTimes: ["workout": minutes(6)], dayOffTimes: ["workout": minutes(10)],
            nights: 0, learnedAt: october(19)
        )
        schedule.acceptedTimes = ["workout.workday", "workout.dayOff"]
        XCTAssertEqual(schedule.learnedWorkoutMinute(workday: true, planned: minutes(17)), minutes(6))
        XCTAssertEqual(schedule.learnedWorkoutMinute(workday: false, planned: minutes(17)), minutes(10))
        schedule.ignoredTimes = ["workout.workday"]
        XCTAssertNil(schedule.learnedWorkoutMinute(workday: true, planned: minutes(17)))
        schedule.learns = false
        XCTAssertNil(schedule.learnedWorkoutMinute(workday: false, planned: minutes(17)))
    }

    func test_learnedWorkoutTime_movesUnder45MinutesAndAsksBeforeABiggerMove() {
        var schedule = weekdays(shift(8, 17))
        schedule.learned = WorkSchedule.Learned(
            sleepMinutes: nil, morningMinutes: nil, workdayTimes: ["workout": minutes(17, 30)], dayOffTimes: ["workout": minutes(7)],
            nights: 0, learnedAt: october(19)
        )
        XCTAssertEqual(schedule.learnedWorkoutMinute(workday: true, planned: minutes(17)), minutes(17, 30))
        XCTAssertNil(schedule.learnedWorkoutMinute(workday: false, planned: minutes(17)), "Ten hours away waits for the user's answer")
        schedule.acceptedTimes = ["workout.dayOff"]
        XCTAssertEqual(schedule.learnedWorkoutMinute(workday: false, planned: minutes(17)), minutes(7))
    }

    func test_findingsSavedBeforeDaysOff_decodeWithNoDayOffTimes() throws {
        let old = #"{"sleepMinutes":480,"workdayTimes":{"lunch":700},"nights":12,"learnedAt":0}"#
        let learned = try JSONDecoder().decode(WorkSchedule.Learned.self, from: Data(old.utf8))

        XCTAssertEqual(learned.workdayTimes["lunch"], 700)
        XCTAssertTrue(learned.dayOffTimes.isEmpty)
        XCTAssertTrue(learned.progress.isEmpty)
        XCTAssertNil(learned.morningMinutes)
    }

    func test_learn_withTooLittleData_findsNothing() {
        let schedule = weekdays(shift(8, 17))
        let nights = [night(waking: 24, 8, asleep: 500), night(waking: 25, 8, asleep: 500), night(waking: 20, 6, asleep: 400)]

        let learned = WorkLearningEngine.learn(
            schedule: schedule, nights: nights, meals: [], workouts: [october(20, 18)], now: october(26, 12), calendar: calendar
        )

        XCTAssertNil(learned.sleepMinutes)
        XCTAssertNil(learned.morningMinutes)
        XCTAssertTrue(learned.workdayTimes.isEmpty)
    }

    // MARK: - Suggest, then apply

    /// The user's lunch reminder at 12:30.
    private let reminders = DailyReminderSettings(slots: [.lunch: .init(isEnabled: true, hour: 12, minute: 30)])

    /// Lunch learned at `learned` on workdays and days off.
    private func lunchLearned(at learned: Int) -> WorkSchedule {
        var schedule = weekdays(shift(8, 17))
        schedule.learned = WorkSchedule.Learned(
            sleepMinutes: nil, morningMinutes: nil,
            workdayTimes: ["lunch": learned], dayOffTimes: ["lunch": learned],
            nights: 0, learnedAt: october(19)
        )
        return schedule
    }

    func test_moveAcrossMidnight_isMeasuredTheShortWay() {
        XCTAssertEqual(LearnedTimeEngine.distance(23 * 60 + 50, 10), 20)
        XCTAssertEqual(LearnedTimeEngine.distance(8 * 60, 9 * 60), 60)
    }

    func test_smallMove_isUsedWithoutAsking() {
        let schedule = lunchLearned(at: minutes(12, 0))

        XCTAssertTrue(LearnedTimeEngine.suggestions(schedule: schedule, reminders: reminders).isEmpty)
        XCTAssertEqual(schedule.tuning(.lunch, planned: minutes(12, 30)).preferredOff, minutes(12))
        XCTAssertEqual(Engine.firing(minutes(12, 30), rule: .breakOrNearest, on: october(24), schedule: schedule, calendar: calendar, kind: .lunch), october(24, 12))
    }

    func test_bigMove_waitsUntilAccepted() {
        var schedule = lunchLearned(at: minutes(11, 15))

        let pending = LearnedTimeEngine.suggestions(schedule: schedule, reminders: reminders)
        XCTAssertEqual(pending, [
            LearnedTimeEngine.Suggestion(kind: .lunch, planned: minutes(12, 30), learned: minutes(11, 15), workday: true),
            LearnedTimeEngine.Suggestion(kind: .lunch, planned: minutes(12, 30), learned: minutes(11, 15), workday: false)
        ])
        XCTAssertNil(schedule.tuning(.lunch, planned: minutes(12, 30)).preferred)
        XCTAssertNil(schedule.tuning(.lunch, planned: minutes(12, 30)).preferredOff)
        XCTAssertEqual(Engine.firing(minutes(12, 30), rule: .breakOrNearest, on: october(24), schedule: schedule, calendar: calendar, kind: .lunch), october(24, 12, 30))

        schedule.acceptedTimes.insert("lunch.dayOff")
        XCTAssertEqual(LearnedTimeEngine.suggestions(schedule: schedule, reminders: reminders).map(\.workday), [true])
        XCTAssertEqual(Engine.firing(minutes(12, 30), rule: .breakOrNearest, on: october(24), schedule: schedule, calendar: calendar, kind: .lunch), october(24, 11, 15))
    }

    func test_acceptedWorkdayTime_leavesTheDayOffTimeWaiting() {
        var schedule = lunchLearned(at: minutes(11, 15))
        schedule.learned?.dayOffTimes["lunch"] = minutes(14)
        schedule.acceptedTimes.insert("lunch.workday")

        XCTAssertEqual(schedule.tuning(.lunch, planned: minutes(12, 30)).preferred, minutes(11, 15))
        XCTAssertNil(schedule.tuning(.lunch, planned: minutes(12, 30)).preferredOff, "the day-off time was never shown, so it still waits")
        XCTAssertEqual(
            LearnedTimeEngine.suggestions(schedule: schedule, reminders: reminders),
            [LearnedTimeEngine.Suggestion(kind: .lunch, planned: minutes(12, 30), learned: minutes(14), workday: false)]
        )
    }

    func test_ignoredKind_staysOnTheUsersTime() {
        var schedule = lunchLearned(at: minutes(11, 15))
        schedule.ignoredTimes.formUnion(["lunch.workday", "lunch.dayOff"])

        XCTAssertTrue(LearnedTimeEngine.suggestions(schedule: schedule, reminders: reminders).isEmpty)
        XCTAssertNil(schedule.tuning(.lunch, planned: minutes(12, 30)).preferredOff)

        schedule.learned?.dayOffTimes["lunch"] = minutes(12, 15)
        XCTAssertNil(schedule.tuning(.lunch, planned: minutes(12, 30)).preferredOff, "even a small move stays off once ignored")
    }

    // MARK: - Still learning

    func test_learn_countsWhatItHasNotLearnedYet() {
        let schedule = weekdays(shift(8, 17, breakAt: 12))
        let meals = [19, 20].map { (date: october($0, 11, 40), category: MealCategory.lunch) }
            + [(date: october(20, 12, 30), category: MealCategory.lunch)]
            + (19...22).map { (date: october($0, 7), category: MealCategory.breakfast) }
        // Friday and Saturday evenings, each before a day off.
        let nights = [24, 25].map { night(waking: $0, 8, asleep: 500) }

        let learned = WorkLearningEngine.learn(
            schedule: schedule, nights: nights, meals: meals, workouts: [october(19, 17)], now: october(26, 12), calendar: calendar
        )
        typealias Key = WorkLearningEngine.ProgressKey

        XCTAssertEqual(learned.progress[Key.time(.lunch, workday: true)], 2, "two lunches on one day count once")
        XCTAssertEqual(learned.progress[Key.time(.workout, workday: true)], 1)
        XCTAssertEqual(learned.progress[Key.sleep], 2)
        XCTAssertEqual(learned.progress[Key.offBedtime], 2)
        XCTAssertNotNil(learned.workdayTimes["breakfast"])
        XCTAssertNil(learned.progress[Key.time(.breakfast, workday: true)], "a learned time isn't counted any more")
        XCTAssertNil(learned.progress[Key.time(.lunch, workday: false)], "nothing seen, nothing to count")
        XCTAssertNil(learned.progress[Key.morning])
    }

    func test_needed_matchesTheMinimumEachFindingWaitsFor() {
        typealias Key = WorkLearningEngine.ProgressKey

        XCTAssertEqual(WorkLearningEngine.needed(for: Key.sleep), WorkLearningEngine.minimumNights)
        XCTAssertEqual(WorkLearningEngine.needed(for: Key.morning), WorkLearningEngine.minimumMornings)
        XCTAssertEqual(WorkLearningEngine.needed(for: Key.workBedtime), WorkLearningEngine.minimumFreeNights)
        XCTAssertEqual(WorkLearningEngine.needed(for: Key.time(.workout, workday: false)), WorkLearningEngine.minimumWorkouts)
        XCTAssertEqual(WorkLearningEngine.needed(for: Key.time(.lunch, workday: true)), WorkLearningEngine.minimumMealDays)
    }

    func test_onlyCountsChanging_keepsTheSameFindings() {
        let before = WorkSchedule.Learned(
            sleepMinutes: nil, morningMinutes: nil, workdayTimes: ["lunch": 700],
            progress: ["sleep": 2], nights: 2, learnedAt: october(19)
        )
        var after = before
        after.progress = ["sleep": 3]
        after.nights = 3

        XCTAssertTrue(after.sameFindings(as: before))
        after.sleepMinutes = 480
        XCTAssertFalse(after.sameFindings(as: before))
    }

    func test_learn_ignoresNightsOlderThanFourWeeks() {
        let schedule = weekdays(shift(8, 17))
        let old = [3, 4, 10, 11].map { night(waking: $0, 8, asleep: 600) }

        let learned = WorkLearningEngine.learn(
            schedule: schedule, nights: old, meals: [], workouts: [], now: october(31 + 30, 12), calendar: calendar
        )

        XCTAssertNil(learned.sleepMinutes)
        XCTAssertEqual(learned.nights, 0)
    }

    // MARK: - Bedtime

    func test_learn_findsBedtimeBeforeWorkdaysAndDaysOffApart() {
        let schedule = weekdays(shift(7, 16))
        // Sunday to Thursday evenings lead into a workday; Friday and
        // Saturday into the weekend, past midnight.
        let beforeWork = (19...23).map { day in
            SleepScoreEngine.Night(start: october(day - 1, 22, 40), end: october(day, 6), deep: 0, core: 7 * 3600, rem: 0, unspecified: 0, awake: 0)
        }
        let beforeOff = [17, 18, 24, 25].map { day in
            SleepScoreEngine.Night(start: october(day, 0, 50), end: october(day, 9), deep: 0, core: 8 * 3600, rem: 0, unspecified: 0, awake: 0)
        }
        let daySleep = (10...12).map { day in
            SleepScoreEngine.Night(start: october(day, 14), end: october(day, 18), deep: 0, core: 4 * 3600, rem: 0, unspecified: 0, awake: 0)
        }

        let learned = WorkLearningEngine.learn(
            schedule: schedule, nights: beforeWork + beforeOff + daySleep, meals: [], workouts: [], now: october(26, 12), calendar: calendar
        )

        XCTAssertEqual(learned.workBedtime, minutes(22, 45))
        XCTAssertEqual(learned.offBedtime, minutes(24, 45), "after midnight reads past 24:00 on the evening's clock")
    }

    func test_usualBedtime_isOnlyUsedWhileLearning() {
        var schedule = weekdays(shift(7, 16))
        schedule.learned = WorkSchedule.Learned(
            sleepMinutes: nil, morningMinutes: nil, workdayTimes: [:], workBedtime: minutes(22, 30), offBedtime: minutes(24),
            nights: 10, learnedAt: october(19)
        )

        XCTAssertEqual(schedule.usualBedtime(beforeWorkday: true), minutes(22, 30))
        XCTAssertEqual(schedule.usualBedtime(beforeWorkday: false), minutes(24))
        schedule.learns = false
        XCTAssertNil(schedule.usualBedtime(beforeWorkday: true))
    }

    func test_bedtimeReminder_ringsHalfAnHourBefore_onTheRightNight() {
        let close = EveningClose(closedOn: october(19), routineID: nil, isRestDay: true, boxBatchID: nil, bedtimeMinute: minutes(24, 15))
        let early = EveningClose(closedOn: october(19), routineID: nil, isRestDay: true, boxBatchID: nil, bedtimeMinute: minutes(22))

        XCTAssertEqual(bedtimeFire(close, now: october(19, 21)), october(19, 23, 45))
        XCTAssertEqual(bedtimeFire(early, now: october(19, 21)), october(19, 21, 30))
        XCTAssertNil(bedtimeFire(early, now: october(19, 21, 40)))
    }

    func test_bedtimeReminder_afterMidnight_ringsTheNextMorningsClock() {
        let close = EveningClose(closedOn: october(19), routineID: nil, isRestDay: true, boxBatchID: nil, bedtimeMinute: minutes(24, 45))

        XCTAssertEqual(bedtimeFire(close, now: october(19, 23)), october(20, 0, 15))
    }

    /// The reminder for the evening `close` was made, with no work set.
    private func bedtimeFire(_ close: EveningClose, now: Date) -> Date? {
        BedtimeReminderEngine.plan(now: now, work: nil, calendar: calendar) {
            self.calendar.isDate($0, inSameDayAs: close.closedOn) ? close : nil
        }?.fireDate
    }

    // MARK: - Saved schedules

    func test_scheduleSavedBeforeTheSettings_decodesWithDefaults() throws {
        let old = #"{"isEnabled":true,"weekly":{"2":{"start":480,"end":1020,"breakMinutes":30}},"extraShifts":{},"daysOff":[],"commuteMinutes":15,"updatedAt":0}"#
        let schedule = try JSONDecoder().decode(WorkSchedule.self, from: Data(old.utf8))

        XCTAssertEqual(schedule.weekly[2]?.start, 480)
        XCTAssertEqual(schedule.rotationWeeks, 1)
        XCTAssertEqual(schedule.bufferMinutes, Engine.bufferMinutes)
        XCTAssertEqual(schedule.adapts, Set(WorkSchedule.Area.allCases))
        XCTAssertTrue(schedule.learns)
        XCTAssertNil(schedule.learned)
        XCTAssertTrue(schedule.acceptedTimes.isEmpty)
        XCTAssertTrue(schedule.ignoredTimes.isEmpty)
    }

    func test_newSettings_roundTrip() throws {
        var schedule = weekdays(shift(8, 17))
        schedule.setRotation(weeks: 2, now: october(19), calendar: calendar)
        schedule.bufferMinutes = 30
        schedule.adapts = [.training]
        schedule.pinned = [.sleep]

        let decoded = try JSONDecoder().decode(WorkSchedule.self, from: JSONEncoder().encode(schedule))
        XCTAssertEqual(decoded, schedule)
    }
}
