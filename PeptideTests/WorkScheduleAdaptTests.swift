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

        XCTAssertEqual(Engine.minute(for: minutes(8, 30), rule: .beforeWork, blocks: day, tuning: schedule.tuning(.breakfast)), minutes(7, 30))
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
        let workday = Engine.blocks(on: october(19), schedule: schedule, calendar: calendar)

        XCTAssertEqual(Engine.minute(for: minutes(11), rule: .breakOrNearest, blocks: workday, tuning: schedule.tuning(.lunch)), minutes(12, 10))
        XCTAssertEqual(Engine.minute(for: minutes(11), rule: .breakOrNearest, blocks: [], tuning: schedule.tuning(.lunch)), minutes(11))

        schedule.learns = false
        XCTAssertEqual(Engine.minute(for: minutes(11), rule: .breakOrNearest, blocks: workday, tuning: schedule.tuning(.lunch)), minutes(12))
    }

    func test_learnedTrainingTime_isUsedWhenASessionFits() {
        var schedule = weekdays(shift(8, 17))
        schedule.learned = WorkSchedule.Learned(
            sleepMinutes: nil, morningMinutes: nil, workdayTimes: ["workout": minutes(6)], nights: 0, learnedAt: october(19)
        )
        let workday = Engine.blocks(on: october(19), schedule: schedule, calendar: calendar)

        XCTAssertEqual(Engine.minute(for: minutes(18), rule: .training, blocks: workday, tuning: schedule.tuning(.workout)), minutes(6))

        schedule.learned?.workdayTimes["workout"] = minutes(16)
        XCTAssertEqual(Engine.minute(for: minutes(18), rule: .training, blocks: workday, tuning: schedule.tuning(.workout)), minutes(18))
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
        let workouts = [19, 21, 23].map { october($0, 17, 40) }

        let learned = WorkLearningEngine.learn(
            schedule: schedule, nights: nights, meals: meals, workouts: workouts, now: october(26, 12), calendar: calendar
        )

        XCTAssertEqual(learned.sleepMinutes, 510)
        XCTAssertEqual(learned.morningMinutes, 75)
        XCTAssertEqual(learned.workdayTimes["lunch"], minutes(11, 40))
        XCTAssertEqual(learned.workdayTimes["workout"], minutes(17, 45))
        XCTAssertNil(learned.workdayTimes["dinner"])
        XCTAssertEqual(learned.nights, 9)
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

    func test_learn_ignoresNightsOlderThanFourWeeks() {
        let schedule = weekdays(shift(8, 17))
        let old = [3, 4, 10, 11].map { night(waking: $0, 8, asleep: 600) }

        let learned = WorkLearningEngine.learn(
            schedule: schedule, nights: old, meals: [], workouts: [], now: october(31 + 30, 12), calendar: calendar
        )

        XCTAssertNil(learned.sleepMinutes)
        XCTAssertEqual(learned.nights, 0)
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
