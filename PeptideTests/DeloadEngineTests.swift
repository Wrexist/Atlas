import XCTest
@testable import Peptide

final class DeloadEngineTests: XCTestCase {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }

    /// Wednesday 2026-10-28 12:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_793_188_800)

    /// A finished workout on the Wednesday `weeksAgo` weeks before `now`,
    /// shifted by `dayOffset` days within that week.
    private func workout(
        weeksAgo: Int, dayOffset: Int = 0, _ lifts: [(id: String, kg: Double, reps: Int)]
    ) -> WorkoutSession {
        let day = calendar.date(byAdding: .day, value: dayOffset - 7 * weeksAgo, to: now)!
        let entries = lifts.enumerated().map { index, lift in
            WorkoutExerciseEntry(exerciseID: lift.id, index: index, sets: [
                SetEntry(index: 1, weightKg: lift.kg, reps: lift.reps, completed: true),
                SetEntry(index: 2, weightKg: lift.kg, reps: lift.reps, completed: true),
            ])
        }
        return WorkoutSession(startedAt: day, finishedAt: day.addingTimeInterval(3600), exercises: entries)
    }

    private func volumeWeeks(_ kgByWeeksAgo: [Int: Double]) -> [WorkoutSession] {
        kgByWeeksAgo.map { weeksAgo, kg in workout(weeksAgo: weeksAgo, [("squat", kg, 10)]) }
    }

    // MARK: - Rising volume

    func test_fourWeeksOfRisingVolume_suggestsDeload() {
        let history = volumeWeeks([5: 55, 4: 60, 3: 65, 2: 70, 1: 75])
        XCTAssertEqual(DeloadEngine.reason(history: history, now: now, calendar: calendar), .risingVolume(underFueled: false))
    }

    func test_threeWeeksOfRisingVolume_isNotEnough() {
        let history = volumeWeeks([3: 65, 2: 70, 1: 75])
        XCTAssertNil(DeloadEngine.reason(history: history, now: now, calendar: calendar))
    }

    func test_aLighterWeekInTheRun_resetsIt() {
        let history = volumeWeeks([5: 60, 4: 65, 3: 50, 2: 70, 1: 75])
        XCTAssertEqual(DeloadEngine.risingVolumeWeeks(history, before: weekStart, calendar: calendar), 3)
        XCTAssertNil(DeloadEngine.reason(history: history, now: now, calendar: calendar))
    }

    func test_aWeekOff_breaksTheRun() {
        let history = volumeWeeks([5: 55, 4: 60, 2: 70, 1: 75])
        XCTAssertEqual(DeloadEngine.risingVolumeWeeks(history, before: weekStart, calendar: calendar), 2)
    }

    func test_thisWeeksWorkouts_doNotChangeTheVerdict() {
        var history = volumeWeeks([5: 55, 4: 60, 3: 65, 2: 70, 1: 75])
        history.append(workout(weeksAgo: 0, dayOffset: -1, [("squat", 40, 5)]))
        XCTAssertEqual(DeloadEngine.reason(history: history, now: now, calendar: calendar), .risingVolume(underFueled: false))
    }

    func test_partialFirstTrainingWeek_isNotABaseline() {
        let history = volumeWeeks([4: 30, 3: 65, 2: 70, 1: 75])
        XCTAssertEqual(DeloadEngine.risingVolumeWeeks(history, before: weekStart, calendar: calendar), 3)
        XCTAssertNil(DeloadEngine.reason(history: history, now: now, calendar: calendar))
    }

    func test_tinyWeeklyRises_doNotCountAsRising() {
        let history = volumeWeeks([5: 60, 4: 60.5, 3: 61, 2: 61.5, 1: 62])
        XCTAssertEqual(DeloadEngine.risingVolumeWeeks(history, before: weekStart, calendar: calendar), 1)
        XCTAssertNil(DeloadEngine.reason(history: history, now: now, calendar: calendar))
    }

    func test_unfinishedWorkouts_areIgnored() {
        var history = volumeWeeks([3: 65, 2: 70, 1: 75])
        var unfinished = workout(weeksAgo: 4, [("squat", 60, 10)])
        unfinished.finishedAt = nil
        history.append(unfinished)
        XCTAssertNil(DeloadEngine.reason(history: history, now: now, calendar: calendar))
    }

    func test_noHistory_isNoDeload() {
        XCTAssertNil(DeloadEngine.reason(history: [], now: now, calendar: calendar))
    }

    // MARK: - Stalled lifts

    private func stalledHistory(progressing: Int) -> [WorkoutSession] {
        let stalled = ["bench", "row", "press"]
        let moving = (0..<progressing).map { "lift\($0)" }
        // Three sessions, oldest first; volume falls so the rising rule stays quiet.
        return [3, 2, 1].map { weeksAgo in
            let step = 3 - weeksAgo
            let lifts = stalled.map { (id: $0, kg: 60.0, reps: 8 - step) }
                + moving.map { (id: $0, kg: 40.0 + 2.5 * Double(step), reps: 8) }
            return workout(weeksAgo: weeksAgo, lifts)
        }
    }

    func test_severalStalledLifts_suggestDeload() {
        XCTAssertEqual(
            DeloadEngine.reason(history: stalledHistory(progressing: 1), now: now, calendar: calendar),
            .stalledLifts(underFueled: false)
        )
    }

    func test_stalledLiftsAsAMinority_doNotSuggestDeload() {
        XCTAssertNil(DeloadEngine.reason(history: stalledHistory(progressing: 4), now: now, calendar: calendar))
    }

    func test_addingWeightWithFewerReps_countsAsProgress() {
        let sessions = [3, 2, 1].map { weeksAgo in
            workout(weeksAgo: weeksAgo, [("bench", weeksAgo == 3 ? 60 : 62.5, weeksAgo == 1 ? 7 : 6)])
        }
        XCTAssertEqual(DeloadEngine.stalledLifts(sessions).stalled, 0)
    }

    func test_liftsWithTooFewSessions_areNotJudged() {
        let sessions = [2, 1].map { workout(weeksAgo: $0, [("bench", 60, 8)]) }
        XCTAssertEqual(DeloadEngine.stalledLifts(sessions).tracked, 0)
    }

    func test_stalledHistoryFollowedByDeloadWeek_returnsNil() {
        let lifts = ["bench", "row", "press"]
        let stalled = [4, 3, 2].map { weeksAgo in
            workout(weeksAgo: weeksAgo, lifts.map { (id: $0, kg: 60.0, reps: 4 + weeksAgo) })
        }
        var deloadWeek = workout(weeksAgo: 1, lifts.map { (id: $0, kg: 54.0, reps: 5) })
        deloadWeek.adjustment = .deload
        XCTAssertEqual(DeloadEngine.reason(history: stalled, now: now, calendar: calendar), .stalledLifts(underFueled: false))
        XCTAssertNil(DeloadEngine.reason(history: stalled + [deloadWeek], now: now, calendar: calendar))
    }

    func test_adjustedSessions_areNotJudgedAsStalls() {
        var lighterDay = workout(weeksAgo: 1, [("bench", 55, 8)])
        lighterDay.adjustment = .lowRecovery
        let sessions = [workout(weeksAgo: 3, [("bench", 60, 8)]), workout(weeksAgo: 2, [("bench", 60, 8)]), lighterDay]
        XCTAssertEqual(DeloadEngine.stalledLifts(sessions).tracked, 0)
    }

    private var weekStart: Date {
        calendar.dateInterval(of: .weekOfYear, for: now)!.start
    }

    // MARK: - Short nights

    /// A night ending at 07:00 `daysAgo` days before `now` after `hours` asleep.
    private func night(daysAgo: Int, hours: Double) -> SleepScoreEngine.Night {
        let day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -daysAgo, to: now)!)
        let end = day.addingTimeInterval(7 * 3600)
        let asleep = hours * 3600
        return SleepScoreEngine.Night(
            start: end.addingTimeInterval(-asleep), end: end,
            deep: asleep * 0.2, core: asleep * 0.55, rem: asleep * 0.25, unspecified: 0, awake: 0
        )
    }

    /// Last week's nights, Tuesday to Saturday morning, `short` of them under six hours.
    private func lastWeeksNights(short: Int) -> [SleepScoreEngine.Night] {
        (0..<5).map { index in night(daysAgo: 8 - index, hours: index < short ? 5 : 7.5) }
    }

    /// `days` workouts last week, Monday on, at the same load.
    private func lastWeeksWorkouts(_ days: Int) -> [WorkoutSession] {
        (0..<days).map { workout(weeksAgo: 1, dayOffset: $0 - 2, [("squat", 80, 8)]) }
    }

    func test_shortNightsInATrainedWeek_suggestDeload() {
        let week = DeloadEngine.Week(nights: lastWeeksNights(short: 4))
        XCTAssertEqual(
            DeloadEngine.reason(history: lastWeeksWorkouts(3), now: now, calendar: calendar, week: week),
            .shortNights(count: 4)
        )
    }

    func test_threeShortNights_areNotEnough() {
        let week = DeloadEngine.Week(nights: lastWeeksNights(short: 3))
        XCTAssertNil(DeloadEngine.reason(history: lastWeeksWorkouts(4), now: now, calendar: calendar, week: week))
    }

    func test_shortNightsInALightTrainingWeek_suggestNothing() {
        let week = DeloadEngine.Week(nights: lastWeeksNights(short: 5))
        XCTAssertNil(DeloadEngine.reason(history: lastWeeksWorkouts(2), now: now, calendar: calendar, week: week))
    }

    func test_shortNightsThisWeek_waitForTheWeekToEnd() {
        let week = DeloadEngine.Week(nights: (0...2).map { night(daysAgo: $0, hours: 5) } + lastWeeksNights(short: 1))
        XCTAssertNil(DeloadEngine.reason(history: lastWeeksWorkouts(3), now: now, calendar: calendar, week: week))
    }

    func test_nightsWithNoSleepRecorded_doNotCountAsShort() {
        let week = DeloadEngine.Week(nights: lastWeeksNights(short: 3) + [night(daysAgo: 9, hours: 0)])
        XCTAssertEqual(DeloadEngine.shortNights(week.nights, in: lastWeek), 3)
    }

    /// Lighter-day workouts can come from a low HRV alone, and rested nights
    /// leave nothing else: that is no deload.
    func test_lighterDayWorkoutsOnRestedNights_suggestNothing() {
        let lighter = lastWeeksWorkouts(4).map { session -> WorkoutSession in
            var session = session
            session.adjustment = .lowRecovery
            return session
        }
        let week = DeloadEngine.Week(nights: lastWeeksNights(short: 0))
        XCTAssertNil(DeloadEngine.reason(history: lighter, now: now, calendar: calendar, week: week))
    }

    // MARK: - Eating

    private var lastWeek: Range<Date> {
        calendar.date(byAdding: .weekOfYear, value: -1, to: weekStart)!..<weekStart
    }

    /// `days` logged days last week at `kcal` and `proteinG`, against a
    /// 2 800 kcal maintenance and a 160 g protein target at 80 kg.
    private func eating(days: Int, kcal: Int = 1_800, proteinG: Int = 100) -> DeloadEngine.Week {
        let intake = (0..<days).map { offset in
            DailyConsumption(
                date: calendar.date(byAdding: .day, value: offset, to: lastWeek.lowerBound)!,
                caloriesKcal: kcal, proteinG: proteinG, carbsG: 0, fatG: 0, waterOz: 0
            )
        }
        return DeloadEngine.Week(intake: intake, maintenanceKcal: 2_800, proteinTargetG: 160, weightKg: 80)
    }

    func test_risingVolumeOnASteepCutShortOnProtein_addsEating() {
        let history = volumeWeeks([5: 55, 4: 60, 3: 65, 2: 70, 1: 75])
        XCTAssertEqual(
            DeloadEngine.reason(history: history, now: now, calendar: calendar, week: eating(days: 4)),
            .risingVolume(underFueled: true)
        )
    }

    func test_stalledLiftsOnASteepCutShortOnProtein_addsEating() {
        XCTAssertEqual(
            DeloadEngine.reason(history: stalledHistory(progressing: 1), now: now, calendar: calendar, week: eating(days: 5)),
            .stalledLifts(underFueled: true)
        )
    }

    func test_threeLoggedDays_areTooFewToJudgeEating() {
        XCTAssertFalse(DeloadEngine.isUnderFueled(eating(days: 3), in: lastWeek))
    }

    func test_proteinNearTarget_addsNothing() {
        XCTAssertFalse(DeloadEngine.isUnderFueled(eating(days: 5, proteinG: 140), in: lastWeek))
    }

    func test_mildDeficit_addsNothing() {
        XCTAssertFalse(DeloadEngine.isUnderFueled(eating(days: 5, kcal: 2_450), in: lastWeek))
    }

    func test_unloggedDays_doNotCountAsEatingNothing() {
        var week = eating(days: 3)
        week.intake += eating(days: 7, kcal: 0, proteinG: 0).intake.suffix(4)
        XCTAssertFalse(DeloadEngine.isUnderFueled(week, in: lastWeek))
    }

    func test_steepCutShortOnProteinAlone_suggestsNoDeload() {
        XCTAssertNil(DeloadEngine.reason(history: lastWeeksWorkouts(4), now: now, calendar: calendar, week: eating(days: 6)))
    }

    func test_partialCalorieDays_doNotCountAsLogged() {
        var week = eating(days: 3)
        week.intake += eating(days: 5, kcal: 500, proteinG: 20).intake.suffix(2)
        XCTAssertFalse(DeloadEngine.isUnderFueled(week, in: lastWeek))
    }

    func test_steepDeficit_isTheSmallerOfTheMuscleCaps() {
        XCTAssertEqual(DietPhase.steepDeficitKcal(atKg: 80), 440, accuracy: 0.001)
        XCTAssertEqual(DietPhase.steepDeficitKcal(atKg: 100), 500)
        XCTAssertEqual(DietPhase.steepDeficitKcal(atKg: 120), 500)
    }

    func test_steepDeficitWithoutWeight_isTheCalorieCap() {
        XCTAssertEqual(DietPhase.steepDeficitKcal(atKg: nil), 500)
        XCTAssertEqual(DietPhase.steepDeficitKcal(atKg: 0), 500)
    }

    func test_steepDeficitForALightBody_neverFallsUnderTheFloor() {
        XCTAssertEqual(DietPhase.steepDeficitKcal(atKg: 40), DietPhase.steepDeficitFloorKcal)
    }

    // MARK: - Last week's inputs

    func test_lastWeekBeforeNow_isTheWeekThatEnded() {
        XCTAssertEqual(DeloadEngine.lastWeekInterval(before: now, today: now, calendar: calendar), lastWeek)
    }

    func test_lookAheadWithinTheWeek_readsTheSameLastWeek() {
        let sunday = calendar.date(byAdding: .day, value: 4, to: now)!
        XCTAssertEqual(DeloadEngine.lastWeekInterval(before: sunday, today: now, calendar: calendar), lastWeek)
    }

    func test_lookAheadIntoNextWeek_readsNoLastWeek() {
        let nextMonday = calendar.date(byAdding: .weekOfYear, value: 1, to: weekStart)!
        let sunday = calendar.date(byAdding: .day, value: -1, to: nextMonday)!
        XCTAssertNil(DeloadEngine.lastWeekInterval(before: nextMonday, today: sunday, calendar: calendar))
    }

    func test_workoutsAloneEarnNothing_soLastWeekIsNeverBuilt() {
        var built = 0
        func lastWeeksInputs() -> DeloadEngine.Week {
            built += 1
            return DeloadEngine.Week(nights: lastWeeksNights(short: 5))
        }
        XCTAssertNil(DeloadEngine.reason(history: lastWeeksWorkouts(2), now: now, calendar: calendar, week: lastWeeksInputs()))
        XCTAssertEqual(built, 0)
    }

    // MARK: - Declined deload

    private func decline(in sessionID: UUID) -> DeloadEngine.Decline {
        DeloadEngine.Decline(weekStart: calendar.dateInterval(of: .weekOfYear, for: now)!.start, sessionID: sessionID)
    }

    func test_declinedDeload_laterWorkoutSameWeek_staysDeclined() {
        let declined = decline(in: UUID())
        let saturday = calendar.date(byAdding: .day, value: 3, to: now)!
        XCTAssertTrue(DeloadEngine.isDeclined(declined, for: UUID(), now: saturday, calendar: calendar))
        XCTAssertTrue(DeloadEngine.isDeclined(declined, for: nil, now: saturday, calendar: calendar),
                      "A workout about to start that week starts at normal loads")
    }

    func test_declinedDeload_workoutItWasDeclinedIn_canStillSwitchBack() {
        let sessionID = UUID()
        XCTAssertFalse(DeloadEngine.isDeclined(decline(in: sessionID), for: sessionID, now: now, calendar: calendar))
    }

    func test_declinedDeload_nextWeek_isOfferedAgain() {
        let nextMonday = calendar.date(byAdding: .day, value: 5, to: now)!
        XCTAssertFalse(DeloadEngine.isDeclined(decline(in: UUID()), for: nil, now: nextMonday, calendar: calendar))
    }

    func test_noDecline_isNotDeclined() {
        XCTAssertFalse(DeloadEngine.isDeclined(nil, for: nil, now: now, calendar: calendar))
    }

    // MARK: - Planned deload

    /// A training period whose day 1 was `daysAgo` days before `now`.
    private func plan(startedDaysAgo daysAgo: Int, lengthDays: Int = 84) -> ProgramPlan {
        ProgramPlan(
            start: calendar.date(byAdding: .day, value: -daysAgo, to: now)!,
            lengthDays: lengthDays,
            updatedAt: now,
            calendar: calendar
        )
    }

    func test_weekSixOfThePlan_isAPlannedDeload() {
        XCTAssertEqual(DeloadEngine.reason(history: [], now: now, calendar: calendar, plan: plan(startedDaysAgo: 35)), .planned(week: 6))
    }

    func test_weekFive_isNotADeloadButWarnsOfWeekSix() {
        let fifth = plan(startedDaysAgo: 28)
        XCTAssertNil(DeloadEngine.reason(history: [], now: now, calendar: calendar, plan: fifth))
        XCTAssertEqual(DeloadEngine.plannedDeloadAhead(fifth, history: [], on: now, calendar: calendar), 6)
    }

    func test_fridayStart_plannedWeekIsTheWholeCalendarWeek() {
        // Day 1 on a Friday: week 1 is its calendar week, so week 6 is
        // Monday to Sunday and a deload on its Monday doesn't end it.
        var mondayDeload = workout(weeksAgo: 0, dayOffset: -2, [("squat", 50, 6)])
        mondayDeload.adjustment = .deload
        XCTAssertEqual(
            DeloadEngine.reason(history: [mondayDeload], now: now, calendar: calendar, plan: plan(startedDaysAgo: 33)),
            .planned(week: 6)
        )
    }

    func test_deloadTwoWeeksAgo_holdsOffThePlannedWeekAndItsHeadsUp() {
        var earlier = workout(weeksAgo: 2, [("squat", 50, 6)])
        earlier.adjustment = .deload
        XCTAssertNil(DeloadEngine.reason(history: [earlier], now: now, calendar: calendar, plan: plan(startedDaysAgo: 35)))
        XCTAssertNil(DeloadEngine.plannedDeloadAhead(plan(startedDaysAgo: 28), history: [earlier], on: now, calendar: calendar))
    }

    func test_plannedWeeks_areSixAndTwelveAndNeverAShortLastWeek() {
        let twelveWeeks = plan(startedDaysAgo: 0)
        XCTAssertEqual((1...12).filter { DeloadEngine.isPlannedDeload(week: $0, in: twelveWeeks, calendar: calendar) }, [6, 12])
        XCTAssertFalse(DeloadEngine.isPlannedDeload(week: 12, in: plan(startedDaysAgo: 0, lengthDays: 80), calendar: calendar))
    }

    func test_afterThePeriod_noPlannedDeload() {
        XCTAssertNil(DeloadEngine.programWeek(plan(startedDaysAgo: 90), on: now, calendar: calendar))
        XCTAssertNil(DeloadEngine.reason(history: [], now: now, calendar: calendar, plan: plan(startedDaysAgo: 90)))
    }
}
