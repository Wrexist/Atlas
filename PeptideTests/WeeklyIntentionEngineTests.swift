import XCTest
@testable import Peptide

final class WeeklyIntentionEngineTests: XCTestCase {

    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        // A US-style Sunday start, to prove the engine's weeks ignore it.
        calendar.firstWeekday = 1
        return calendar
    }

    private func date(_ day: Int, month: Int = 12, year: Int = 2026, hour: Int = 12, minute: Int = 0) -> Date {
        stockholm.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func intention(_ wish: WeeklyIntention.Wish, weekOf day: Date, obstacle: WeeklyIntention.Obstacle = .tooTired) -> WeeklyIntention {
        let week = WeeklyIntentionEngine.week(containing: day, calendar: stockholm)!
        return WeeklyIntention(
            weekKey: WeeklyIntentionEngine.weekKey(for: day, calendar: stockholm),
            weekStart: week.lowerBound,
            wish: wish,
            obstacle: obstacle,
            planIndex: 1,
            setAt: day
        )
    }

    // MARK: - Weeks

    func test_weekKey_sundayWithSundayFirstCalendar_staysInTheMondayWeek() {
        XCTAssertEqual(WeeklyIntentionEngine.weekKey(for: date(14), calendar: stockholm), "2026-W51")
        XCTAssertEqual(WeeklyIntentionEngine.weekKey(for: date(20, hour: 23), calendar: stockholm), "2026-W51")
        XCTAssertEqual(WeeklyIntentionEngine.weekKey(for: date(21, hour: 0), calendar: stockholm), "2026-W52")
    }

    func test_weekKey_newYearsWeek_usesTheIsoYear() {
        XCTAssertEqual(WeeklyIntentionEngine.weekKey(for: date(3, month: 1, year: 2027), calendar: stockholm), "2026-W53")
        XCTAssertEqual(WeeklyIntentionEngine.weekKey(for: date(4, month: 1, year: 2027), calendar: stockholm), "2027-W01")
    }

    func test_week_midweek_startsMondayAtMidnight() {
        let week = WeeklyIntentionEngine.week(containing: date(17), calendar: stockholm)
        XCTAssertEqual(week?.lowerBound, date(14, hour: 0))
        XCTAssertEqual(week?.upperBound, date(21, hour: 0))
    }

    func test_plannedWeekStart_sunday_plansTheWeekAhead() {
        XCTAssertEqual(WeeklyIntentionEngine.plannedWeekStart(now: date(20, hour: 19), calendar: stockholm), date(21, hour: 0))
    }

    func test_plannedWeekStart_monday_plansThisWeek() {
        XCTAssertEqual(WeeklyIntentionEngine.plannedWeekStart(now: date(21, hour: 8), calendar: stockholm), date(21, hour: 0))
    }

    // MARK: - Wish

    func test_suggestions_allTargetsWithHealth_buildsFourWishesSessionsFirst() {
        let inputs = WeeklyIntentionEngine.Inputs(
            sessionsPerWeek: 4, proteinTargetG: 150, bedtimeMinute: 23 * 60, stepGoal: 8_000, healthConnected: true
        )
        let wishes = WeeklyIntentionEngine.suggestions(inputs)
        XCTAssertEqual(wishes.map(\.kind), [.sessions, .protein, .bedtime, .steps])
        XCTAssertEqual(wishes.map(\.count), [4, 5, 5, 5])
        XCTAssertEqual(wishes[2].bedtimeMinute, 23 * 60)
        XCTAssertEqual(wishes[3].stepGoal, 8_000)
    }

    func test_suggestions_noHealth_leavesOutSleepAndSteps() {
        let inputs = WeeklyIntentionEngine.Inputs(sessionsPerWeek: 3, proteinTargetG: 150, bedtimeMinute: 23 * 60, stepGoal: 8_000)
        XCTAssertEqual(WeeklyIntentionEngine.suggestions(inputs).map(\.kind), [.sessions, .protein])
    }

    func test_suggestions_noTargets_offersDefaultSessions() {
        let wishes = WeeklyIntentionEngine.suggestions(WeeklyIntentionEngine.Inputs())
        XCTAssertEqual(wishes, [WeeklyIntention.Wish(kind: .sessions, count: WeeklyIntentionEngine.defaultSessions)])
    }

    func test_suggestions_oneSessionTarget_neverSuggestsBelowTheFloor() {
        let wishes = WeeklyIntentionEngine.suggestions(WeeklyIntentionEngine.Inputs(sessionsPerWeek: 1))
        XCTAssertEqual(wishes.first?.count, WeeklyIntentionEngine.minimumCount)
    }

    func test_smaller_fourSessions_dropsOneKeepingTheKind() {
        let wish = WeeklyIntention.Wish(kind: .bedtime, count: 5, bedtimeMinute: 23 * 60)
        let smaller = WeeklyIntentionEngine.smaller(wish)
        XCTAssertEqual(smaller?.count, 4)
        XCTAssertEqual(smaller?.bedtimeMinute, 23 * 60)
    }

    func test_smaller_atTheFloor_isNil() {
        XCTAssertNil(WeeklyIntentionEngine.smaller(WeeklyIntention.Wish(kind: .sessions, count: WeeklyIntentionEngine.minimumCount)))
    }

    // MARK: - Plans

    func test_ifThens_everyWishAndObstacle_offersTwoDistinctPlans() {
        for kind in WeeklyIntention.Wish.Kind.allCases {
            for obstacle in WeeklyIntention.Obstacle.allCases {
                let plans = WeeklyIntentionEngine.ifThens(for: kind, obstacle: obstacle)
                XCTAssertEqual(plans.count, 2, "\(kind) \(obstacle)")
                XCTAssertEqual(Set(plans).count, 2, "\(kind) \(obstacle)")
                XCTAssertTrue(plans.allSatisfy { $0.hasPrefix("When ") }, "\(kind) \(obstacle)")
            }
        }
    }

    func test_ifThens_copy_hasNoExclamationOrShameWords() {
        let all = WeeklyIntention.Wish.Kind.allCases.flatMap { kind in
            WeeklyIntention.Obstacle.allCases.flatMap { WeeklyIntentionEngine.ifThens(for: kind, obstacle: $0) }
        }
        for plan in all {
            XCTAssertFalse(plan.contains("!"), plan)
            for word in ["missed", "failed", "streak"] {
                XCTAssertFalse(plan.lowercased().contains(word), plan)
            }
        }
    }

    func test_ifThen_pickedIndex_isTheSentenceShown() {
        let plan = intention(WeeklyIntention.Wish(kind: .sessions, count: 4), weekOf: date(15))
        XCTAssertEqual(
            WeeklyIntentionEngine.ifThen(plan),
            WeeklyIntentionEngine.ifThens(for: .sessions, obstacle: .tooTired)[1]
        )
    }

    // MARK: - Keep

    func test_keepOffer_sundayWithThisWeeksPlan_offersItForNextWeek() {
        let thisWeek = intention(WeeklyIntention.Wish(kind: .sessions, count: 4), weekOf: date(15))
        let offer = WeeklyIntentionEngine.keepOffer([thisWeek], now: date(20, hour: 19), calendar: stockholm)
        XCTAssertEqual(offer, thisWeek)
    }

    func test_keepOffer_plannedWeekAlreadyHasAPlan_isNil() {
        let lastWeek = intention(WeeklyIntention.Wish(kind: .sessions, count: 4), weekOf: date(8))
        let thisWeek = intention(WeeklyIntention.Wish(kind: .protein, count: 5), weekOf: date(15))
        XCTAssertNil(WeeklyIntentionEngine.keepOffer([thisWeek, lastWeek], now: date(15), calendar: stockholm))
    }

    func test_keepOffer_planTwoWeeksOld_isNil() {
        let old = intention(WeeklyIntention.Wish(kind: .sessions, count: 4), weekOf: date(1))
        XCTAssertNil(WeeklyIntentionEngine.keepOffer([old], now: date(15), calendar: stockholm))
    }

    func test_kept_mondayAfter_carriesWishObstacleAndPlanIntoThisWeek() {
        let lastWeek = intention(WeeklyIntention.Wish(kind: .steps, count: 5, stepGoal: 8_000), weekOf: date(10), obstacle: .phoneScrolling)
        let kept = WeeklyIntentionEngine.kept(lastWeek, now: date(14, hour: 7), calendar: stockholm)
        XCTAssertEqual(kept?.weekKey, "2026-W51")
        XCTAssertEqual(kept?.weekStart, date(14, hour: 0))
        XCTAssertEqual(kept?.wish, lastWeek.wish)
        XCTAssertEqual(kept?.obstacle, .phoneScrolling)
        XCTAssertEqual(kept?.planIndex, lastWeek.planIndex)
        XCTAssertNotEqual(kept?.id, lastWeek.id)
    }

    // MARK: - Progress

    func test_done_sessions_countsDistinctDaysInsideTheWeekOnly() {
        let facts = WeeklyIntentionEngine.Facts(workoutDates: [date(13), date(14, hour: 7), date(14, hour: 18), date(16)])
        let week = WeeklyIntentionEngine.week(containing: date(16), calendar: stockholm)!
        XCTAssertEqual(WeeklyIntentionEngine.done(WeeklyIntention.Wish(kind: .sessions, count: 4), facts: facts, in: week, calendar: stockholm), 2)
    }

    func test_done_protein_countsDaysAtOrAboveTarget() {
        let facts = WeeklyIntentionEngine.Facts(
            proteinByDay: [(date(14), 150), (date(15), 149), (date(16), 180)],
            proteinTargetG: 150
        )
        let week = WeeklyIntentionEngine.week(containing: date(16), calendar: stockholm)!
        XCTAssertEqual(WeeklyIntentionEngine.done(WeeklyIntention.Wish(kind: .protein, count: 5), facts: facts, in: week, calendar: stockholm), 2)
    }

    func test_done_bedtime_afterMidnightSleepCountsForTheEveningBefore() {
        let wish = WeeklyIntention.Wish(kind: .bedtime, count: 5, bedtimeMinute: 23 * 60)
        let facts = WeeklyIntentionEngine.Facts(sleepStarts: [
            date(14, hour: 22, minute: 50),   // Monday, on time
            date(16, hour: 0, minute: 5),     // Tuesday's evening, late
            date(16, hour: 23, minute: 10),   // Wednesday, inside the grace
            date(14, hour: 0, minute: 0),     // Sunday the 13th's evening: last week
        ])
        let week = WeeklyIntentionEngine.week(containing: date(16), calendar: stockholm)!
        XCTAssertEqual(WeeklyIntentionEngine.done(wish, facts: facts, in: week, calendar: stockholm), 2)
    }

    func test_done_bedtime_afternoonNap_isNoNight() {
        let wish = WeeklyIntention.Wish(kind: .bedtime, count: 5, bedtimeMinute: 23 * 60)
        let facts = WeeklyIntentionEngine.Facts(sleepStarts: [date(16, hour: 14)])
        let week = WeeklyIntentionEngine.week(containing: date(16), calendar: stockholm)!
        XCTAssertEqual(WeeklyIntentionEngine.done(wish, facts: facts, in: week, calendar: stockholm), 0)
    }

    func test_progressText_twoOfFourSessions_countsUp() {
        let text = WeeklyIntentionEngine.progressText(WeeklyIntention.Wish(kind: .sessions, count: 4), done: 2, calendar: stockholm)
        XCTAssertEqual(text, "2 of 4 sessions")
    }

    func test_progressText_nothingYet_namesThePlanInsteadOfZero() {
        let text = WeeklyIntentionEngine.progressText(WeeklyIntention.Wish(kind: .sessions, count: 4), done: 0, calendar: stockholm)
        XCTAssertFalse(text.contains("0"))
        XCTAssertTrue(text.contains("4 sessions"))
    }

    func test_progressText_pastTheWish_staysAtTheWish() {
        let text = WeeklyIntentionEngine.progressText(WeeklyIntention.Wish(kind: .sessions, count: 4), done: 5, calendar: stockholm)
        XCTAssertEqual(text, "4 of 4 sessions")
    }

    func test_progress_reachedToday_isMetAndTodaysWin() {
        let plan = intention(WeeklyIntention.Wish(kind: .sessions, count: 2), weekOf: date(16))
        let facts = WeeklyIntentionEngine.Facts(workoutDates: [date(14), date(16, hour: 7)])
        let progress = WeeklyIntentionEngine.progress(plan, facts: facts, now: date(16, hour: 18), calendar: stockholm)
        XCTAssertEqual(progress?.isMet, true)
        XCTAssertEqual(progress?.metToday, true)
    }

    func test_progress_reachedYesterday_isMetButNotTodaysWin() {
        let plan = intention(WeeklyIntention.Wish(kind: .sessions, count: 2), weekOf: date(16))
        let facts = WeeklyIntentionEngine.Facts(workoutDates: [date(14), date(15)])
        let progress = WeeklyIntentionEngine.progress(plan, facts: facts, now: date(16, hour: 18), calendar: stockholm)
        XCTAssertEqual(progress?.isMet, true)
        XCTAssertEqual(progress?.metToday, false)
    }

    func test_progress_bedtimeReachedByLastNightsSleep_isTodaysWin() {
        let plan = intention(WeeklyIntention.Wish(kind: .bedtime, count: 2, bedtimeMinute: 23 * 60), weekOf: date(16))
        // Monday's evening, then Tuesday's: Tuesday's night ends Wednesday morning.
        let facts = WeeklyIntentionEngine.Facts(sleepStarts: [date(14, hour: 22, minute: 45), date(15, hour: 22, minute: 50)])
        let progress = WeeklyIntentionEngine.progress(plan, facts: facts, now: date(16, hour: 8), calendar: stockholm)
        XCTAssertEqual(progress?.isMet, true)
        XCTAssertEqual(progress?.metToday, true)
    }

    func test_progress_bedtimeReachedTheNightBefore_isNotTodaysWin() {
        let plan = intention(WeeklyIntention.Wish(kind: .bedtime, count: 2, bedtimeMinute: 23 * 60), weekOf: date(16))
        let facts = WeeklyIntentionEngine.Facts(sleepStarts: [date(14, hour: 22, minute: 45), date(15, hour: 22, minute: 50)])
        let progress = WeeklyIntentionEngine.progress(plan, facts: facts, now: date(17, hour: 8), calendar: stockholm)
        XCTAssertEqual(progress?.isMet, true)
        XCTAssertEqual(progress?.metToday, false)
    }

    func test_progress_planForAnotherWeek_isNil() {
        let nextWeek = intention(WeeklyIntention.Wish(kind: .sessions, count: 2), weekOf: date(22))
        XCTAssertNil(WeeklyIntentionEngine.progress(nextWeek, facts: .init(), now: date(16), calendar: stockholm))
    }

    func test_showsIfThen_beforeWorkEndsAndEvening_isHidden() {
        XCTAssertFalse(WeeklyIntentionEngine.showsIfThen(minuteOfDay: 15 * 60, afterWorkMinute: 16 * 60 + 30))
    }

    func test_showsIfThen_afterWorkBeforeEvening_shows() {
        XCTAssertTrue(WeeklyIntentionEngine.showsIfThen(minuteOfDay: 16 * 60 + 30, afterWorkMinute: 16 * 60 + 30))
    }

    func test_showsIfThen_lateShiftOrNoWork_showsFromEvening() {
        XCTAssertTrue(WeeklyIntentionEngine.showsIfThen(minuteOfDay: 17 * 60, afterWorkMinute: 22 * 60))
        XCTAssertTrue(WeeklyIntentionEngine.showsIfThen(minuteOfDay: 17 * 60, afterWorkMinute: nil))
        XCTAssertFalse(WeeklyIntentionEngine.showsIfThen(minuteOfDay: 16 * 60, afterWorkMinute: nil))
    }

    // MARK: - Through the week

    func test_tomorrowsIfThen_midweekWithPlan_returnsThePickedIfThen() {
        let plan = intention(WeeklyIntention.Wish(kind: .sessions, count: 3), weekOf: date(16))

        let line = WeeklyIntentionEngine.tomorrowsIfThen([plan], now: date(16, hour: 21), calendar: stockholm)

        XCTAssertEqual(line, "When I feel too tired after work, I do just the first warm-up set.")
    }

    func test_tomorrowsIfThen_sundayWithOnlyThisWeeksPlan_isNil() {
        let plan = intention(WeeklyIntention.Wish(kind: .sessions, count: 3), weekOf: date(16))

        XCTAssertNil(WeeklyIntentionEngine.tomorrowsIfThen([plan], now: date(20, hour: 21), calendar: stockholm))
    }

    func test_tomorrowsIfThen_sundayWithNextWeeksPlan_returnsIt() {
        let thisWeek = intention(WeeklyIntention.Wish(kind: .sessions, count: 3), weekOf: date(16))
        let nextWeek = intention(WeeklyIntention.Wish(kind: .sessions, count: 3), weekOf: date(22), obstacle: .phoneScrolling)

        let line = WeeklyIntentionEngine.tomorrowsIfThen([nextWeek, thisWeek], now: date(20, hour: 21), calendar: stockholm)

        XCTAssertEqual(line, "When I get home, I leave my phone in the hallway and change clothes.")
    }

    func test_tomorrowsIfThen_noPlans_isNil() {
        XCTAssertNil(WeeklyIntentionEngine.tomorrowsIfThen([], now: date(16, hour: 21), calendar: stockholm))
    }

    func test_suggestsKeeping_onlyAWeekThatDidntGo_asksForANewPlan() {
        XCTAssertTrue(WeeklyIntentionEngine.suggestsKeeping(nil))
        XCTAssertTrue(WeeklyIntentionEngine.suggestsKeeping(.yes))
        XCTAssertTrue(WeeklyIntentionEngine.suggestsKeeping(.partly))
        XCTAssertFalse(WeeklyIntentionEngine.suggestsKeeping(.no))
    }

    func test_kept_previousWithOutcome_startsTheNewWeekUnanswered() {
        var previous = intention(WeeklyIntention.Wish(kind: .sessions, count: 3), weekOf: date(16))
        previous.outcome = .partly

        let kept = WeeklyIntentionEngine.kept(previous, now: date(20, hour: 19), calendar: stockholm)

        XCTAssertEqual(kept?.weekKey, "2026-W52")
        XCTAssertNil(kept?.outcome)
    }
}
