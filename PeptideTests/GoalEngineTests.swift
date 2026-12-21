import XCTest
@testable import Peptide

/// Progress, pace, free time and the nudge plan for goals.
final class GoalEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        return c
    }()

    /// 2026-12-`day` at `hour:minute`; the 21st is a Monday.
    private func dec(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    /// Monday to Friday 08:00–17:00, no commute.
    private var office: WorkSchedule {
        var schedule = WorkSchedule.starter(updatedAt: dec(1))
        schedule.isEnabled = true
        return schedule
    }

    private func goal(
        target: Int = 70,
        cadence: GoalCadence = .weekly,
        session: Int = 15,
        nudges: GoalNudgeLevel = .normal,
        priority: GoalPriority = .normal
    ) -> PersonalGoal {
        PersonalGoal(
            title: "Spanish", target: target, cadence: cadence, step: session, sessionMinutes: session,
            nudges: nudges, priority: priority, createdAt: dec(1), updatedAt: dec(1)
        )
    }

    private func log(_ goal: PersonalGoal, _ amount: Int, at date: Date) -> PersonalGoalLog {
        PersonalGoalLog(goalId: goal.id, date: date, amount: amount)
    }

    // MARK: - Periods and progress

    func test_weeklyPeriod_runsMondayToNextMonday() {
        let period = GoalEngine.period(of: goal(), now: dec(23, 12), calendar: calendar)

        XCTAssertEqual(period.start, dec(21))
        XCTAssertEqual(period.end, dec(28))
    }

    func test_totalWithoutDeadline_isOpenEnded() {
        let period = GoalEngine.period(of: goal(cadence: .total), now: dec(23), calendar: calendar)

        XCTAssertTrue(period.isOpenEnded)
    }

    func test_progress_countsOnlyThisGoalInThisPeriod() {
        let spanish = goal()
        let other = goal()
        let entries = [
            log(spanish, 20, at: dec(21, 9)),
            log(spanish, 15, at: dec(23, 9)),
            log(spanish, 40, at: dec(20, 9)),
            log(other, 30, at: dec(22, 9)),
        ]

        let progress = GoalEngine.progress(of: spanish, entries: entries, now: dec(23, 12), calendar: calendar)

        XCTAssertEqual(progress.done, 35)
        XCTAssertEqual(progress.remaining, 35)
        XCTAssertEqual(progress.daysLeft, 5)
    }

    func test_pace_followsAnEvenSpreadOverTheWeek() {
        let spanish = goal(target: 70)
        func pace(_ done: Int) -> GoalEngine.Pace {
            GoalEngine.progress(of: spanish, entries: [log(spanish, done, at: dec(21, 9))], now: dec(23, 12), calendar: calendar).pace
        }

        XCTAssertEqual(pace(0), .behind)
        XCTAssertEqual(pace(25), .onTrack)
        XCTAssertEqual(pace(30), .ahead)
        XCTAssertEqual(pace(70), .done)
    }

    func test_dailyGoal_isNeverBehindBeforeTheDayIsOver() {
        let daily = goal(target: 20, cadence: .daily)

        let progress = GoalEngine.progress(of: daily, entries: [], now: dec(23, 22), calendar: calendar)

        XCTAssertEqual(progress.pace, .onTrack)
    }

    // MARK: - Who is up

    func test_pausedGoal_isNotActive() {
        var paused = goal()
        paused.isPaused = true

        XCTAssertFalse(GoalEngine.isActive(paused, on: dec(23), work: nil, calendar: calendar))
    }

    func test_goalWithDays_isOnlyActiveOnThem() {
        var weekend = goal()
        weekend.days = [.saturday, .sunday]

        XCTAssertFalse(GoalEngine.isActive(weekend, on: dec(23), work: nil, calendar: calendar))
        XCTAssertTrue(GoalEngine.isActive(weekend, on: dec(26), work: nil, calendar: calendar))
    }

    func test_goalPastItsDeadline_isNotActive() {
        var dated = goal(cadence: .total)
        dated.deadline = dec(22)

        XCTAssertTrue(GoalEngine.isActive(dated, on: dec(22, 20), work: nil, calendar: calendar))
        XCTAssertFalse(GoalEngine.isActive(dated, on: dec(23), work: nil, calendar: calendar))
    }

    func test_goalThatSkipsWorkdays_isOnlyActiveOnDaysOff() {
        var offDays = goal()
        offDays.skipsWorkdays = true

        XCTAssertFalse(GoalEngine.isActive(offDays, on: dec(23), work: office, calendar: calendar))
        XCTAssertTrue(GoalEngine.isActive(offDays, on: dec(26), work: office, calendar: calendar))
    }

    func test_ranked_putsBehindFirstThenPriority_andDropsReached() {
        let behind = goal(target: 70)
        let ahead = goal(target: 70)
        var urgent = goal(target: 70, priority: .high)
        urgent.title = "Urgent"
        let reached = goal(target: 10)
        let entries = [
            log(ahead, 40, at: dec(21, 9)),
            log(urgent, 25, at: dec(21, 9)),
            log(reached, 10, at: dec(21, 9)),
        ]

        let order = GoalEngine.ranked(
            [ahead, urgent, behind, reached], entries: entries, on: dec(23), work: nil, now: dec(23, 12), calendar: calendar
        ).map(\.goal.id)

        XCTAssertEqual(order, [behind.id, urgent.id, ahead.id])
    }

    // MARK: - Free time

    func test_freeWindows_withoutWork_spanWakingToWindDown() {
        let windows = GoalEngine.freeWindows(on: dec(23), work: nil, calendar: calendar)

        XCTAssertEqual(windows, [GoalEngine.FreeWindow(start: 7 * 60 + 30, end: 22 * 60)])
    }

    func test_freeWindows_onAWorkday_leaveTheShiftOut() {
        let windows = GoalEngine.freeWindows(on: dec(21), work: office, calendar: calendar)

        XCTAssertEqual(windows, [
            GoalEngine.FreeWindow(start: 7 * 60 + 30, end: 8 * 60),
            GoalEngine.FreeWindow(start: 17 * 60, end: 22 * 60),
        ])
    }

    func test_freeMinutes_countsWhatIsLeftOfTheGap() {
        XCTAssertEqual(GoalEngine.freeMinutes(at: dec(26, 20), work: nil, calendar: calendar), 120)
        XCTAssertNil(GoalEngine.freeMinutes(at: dec(26, 21, 50), work: nil, calendar: calendar))
        XCTAssertNil(GoalEngine.freeMinutes(at: dec(21, 10), work: office, calendar: calendar))
    }

    func test_suggestion_picksTheGoalThatFitsTheTimeLeft() {
        let long = goal(target: 70, session: 90)
        let short = goal(target: 70, session: 15)

        let pick = GoalEngine.suggestion(goals: [long, short], entries: [], work: nil, now: dec(26, 21), calendar: calendar)

        XCTAssertEqual(pick?.candidate.goal.id, short.id)
        XCTAssertEqual(pick?.freeMinutes, 60)
    }

    // MARK: - Adapting to the day

    func test_suggestion_onALightDay_offersOnlyShortSittings() {
        let long = goal(target: 70, session: 45)
        let short = goal(target: 70, session: 15)
        let light = GoalEngine.Conditions(load: .light)

        let pick = GoalEngine.suggestion(
            goals: [long, short], entries: [], work: nil, now: dec(26, 20), calendar: calendar, conditions: light
        )

        XCTAssertEqual(pick?.candidate.goal.id, short.id)
    }

    func test_suggestion_onARestDay_offersNothing() {
        let rest = GoalEngine.Conditions(load: .rest)

        XCTAssertNil(GoalEngine.suggestion(
            goals: [goal(session: 15)], entries: [], work: nil, now: dec(26, 20), calendar: calendar, conditions: rest
        ))
    }

    func test_freeMinutes_leavesOutTheWorkoutStillAhead() {
        let workout = [GoalEngine.FreeWindow(start: 20 * 60, end: 21 * 60 + 30)]

        XCTAssertEqual(GoalEngine.freeMinutes(at: dec(26, 19), work: nil, calendar: calendar, busy: workout), 60)
        XCTAssertNil(GoalEngine.freeMinutes(at: dec(26, 20, 30), work: nil, calendar: calendar, busy: workout))
        XCTAssertEqual(GoalEngine.freeMinutes(at: dec(26, 21, 35), work: nil, calendar: calendar, busy: workout), 25)
    }

    func test_load_fromTheLighterDayReason() {
        XCTAssertEqual(GoalEngine.Load(nil), .usual)
        XCTAssertEqual(GoalEngine.Load(.lateShift), .light)
        XCTAssertEqual(GoalEngine.Load(.illnessRest([])), .rest)
    }

    func test_usualMinute_needsEnoughLogsThenIsTheMedian() {
        let spanish = goal()
        let evenings = (21...24).map { log(spanish, 5, at: dec($0, 20, 30)) }

        XCTAssertNil(GoalEngine.usualMinute(of: spanish, entries: evenings, calendar: calendar))

        let five = evenings + [log(spanish, 5, at: dec(25, 8, 0))]
        XCTAssertEqual(GoalEngine.usualMinute(of: spanish, entries: five, calendar: calendar), 20 * 60 + 30)
    }

    func test_plan_ringsAtTheUsualTime_whenItIsFree() {
        let spanish = goal()
        let logs = (21...25).map { log(spanish, 5, at: dec($0, 20, 30)) }

        let nudges = GoalEngine.plan(goals: [spanish], entries: logs, work: nil, now: dec(26, 6), calendar: calendar)

        XCTAssertEqual(nudges.first?.fireDate, dec(26, 20, 20))
    }

    func test_plan_onALightDay_asksOnceToday() {
        let often = (0..<3).map { _ in goal(session: 15, nudges: .often) }

        let nudges = GoalEngine.plan(
            goals: often, entries: [], work: nil, now: dec(26, 6), calendar: calendar,
            conditions: GoalEngine.Conditions(load: .light)
        )

        XCTAssertEqual(nudges.filter { calendar.isDate($0.fireDate, inSameDayAs: dec(26)) }.count, 1)
    }

    func test_plan_onARestDay_leavesTodayQuietButNotTomorrow() {
        let nudges = GoalEngine.plan(
            goals: [goal(session: 15)], entries: [], work: nil, now: dec(26, 6), calendar: calendar,
            conditions: GoalEngine.Conditions(load: .rest)
        )

        XCTAssertFalse(nudges.isEmpty)
        XCTAssertTrue(nudges.allSatisfy { !calendar.isDate($0.fireDate, inSameDayAs: dec(26)) })
    }

    // MARK: - Nudges

    func test_plan_ringsInTheEveningGap_notTheRushBeforeWork() {
        let nudges = GoalEngine.plan(goals: [goal()], entries: [], work: office, now: dec(21, 6), calendar: calendar)

        XCTAssertEqual(nudges.first?.fireDate, dec(21, 17, 10))
    }

    func test_plan_today_startsAfterNow() {
        let nudges = GoalEngine.plan(goals: [goal()], entries: [], work: office, now: dec(21, 17, 30), calendar: calendar)

        XCTAssertEqual(nudges.first?.fireDate, dec(21, 17, 45))
    }

    func test_plan_keepsToTheGoalsPartOfTheDay() {
        var evening = goal()
        evening.timeOfDay = .evening

        let nudges = GoalEngine.plan(goals: [evening], entries: [], work: nil, now: dec(26, 6), calendar: calendar)

        XCTAssertEqual(nudges.first?.fireDate, dec(26, 17))
    }

    func test_plan_skipsOffPausedAndReachedGoals() {
        var off = goal()
        off.nudges = .off
        var paused = goal()
        paused.isPaused = true
        let reached = goal(target: 15)
        let entries = [log(reached, 15, at: dec(21, 9))]

        let nudges = GoalEngine.plan(goals: [off, paused, reached], entries: entries, work: nil, now: dec(23, 6), calendar: calendar)

        XCTAssertTrue(nudges.isEmpty)
    }

    func test_plan_leavesAGoalThatIsAheadAlone_exceptOften() {
        let normal = goal(target: 70)
        var often = goal(target: 70, nudges: .often)
        often.title = "Often"
        let entries = [log(normal, 40, at: dec(21, 9)), log(often, 40, at: dec(21, 9))]

        let nudges = GoalEngine.plan(goals: [normal, often], entries: entries, work: nil, now: dec(23, 6), calendar: calendar)

        // Later days are read as their own date: by the 25th 40 of 70 is no
        // longer ahead, so only today is held to "ahead".
        let today = nudges.filter { calendar.isDate($0.fireDate, inSameDayAs: dec(23)) }
        XCTAssertEqual(Set(today.map(\.goal.id)), [often.id])
    }

    func test_plan_dailyGoalDoneToday_isNudgedAgainTomorrow() {
        let daily = goal(target: 20, cadence: .daily)
        let entries = [log(daily, 20, at: dec(23, 8))]

        let nudges = GoalEngine.plan(goals: [daily], entries: entries, work: nil, now: dec(23, 9), calendar: calendar)

        XCTAssertEqual(nudges.map(\.fireDate), [dec(24, 7, 40), dec(25, 7, 40)])
    }

    func test_plan_isCappedAndSortedByTime() {
        let goals = (0..<6).map { _ in goal() }

        let nudges = GoalEngine.plan(goals: goals, entries: [], work: nil, now: dec(23, 6), calendar: calendar)

        XCTAssertLessThanOrEqual(nudges.count, GoalEngine.notificationLimit)
        XCTAssertEqual(nudges.map(\.fireDate), nudges.map(\.fireDate).sorted())
    }

    // MARK: - Storage

    func test_goal_decodesWhenFieldsAreMissingOrUnknown() throws {
        let id = UUID()
        let json = #"{"id":"\#(id.uuidString)","title":"Read","measure":"someday","nudges":"loud"}"#

        let decoded = try JSONDecoder().decode(PersonalGoal.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.id, id)
        XCTAssertEqual(decoded.title, "Read")
        XCTAssertEqual(decoded.measure, .minutes)
        XCTAssertEqual(decoded.nudges, .normal)
        XCTAssertTrue(decoded.days.isEmpty)
    }

    func test_habitsSlice_withoutGoals_decodesToEmpty() throws {
        let slice = try JSONDecoder().decode(HabitsSlice.self, from: Data(#"{"habits":[],"habitEntries":[]}"#.utf8))

        XCTAssertTrue(slice.personalGoals.isEmpty)
        XCTAssertTrue(slice.personalGoalLogs.isEmpty)
    }

    func test_merge_keepsTheLaterEditOfAGoal_andUnionsNewOnes() {
        var mine = goal()
        mine.updatedAt = dec(10)
        var theirs = mine
        theirs.isPaused = true
        theirs.updatedAt = dec(11)
        let extra = goal()

        let merged = ProfileMergeEngine.mergePersonalGoals([mine], [theirs, extra])

        XCTAssertEqual(merged.map(\.id), [mine.id, extra.id])
        XCTAssertTrue(merged[0].isPaused)
    }
}
