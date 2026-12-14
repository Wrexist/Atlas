import XCTest
@testable import Peptide

final class FastingEngineTests: XCTestCase {

    private let stockholm: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        stockholm.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func fast(start: Date, hours: Double?, target: Double = 16) -> FastSession {
        FastSession(
            startedAt: start,
            endedAt: hours.map { start.addingTimeInterval($0 * 3600) },
            targetHours: target,
            plan: .sixteen
        )
    }

    // MARK: - Open fasts from two devices (C240)

    func test_supersededOpenFasts_twoOpenFasts_closesOlderAtNewerStart() {
        let older = fast(start: date(2026, 10, 20, 18), hours: nil)
        let newer = fast(start: date(2026, 10, 20, 20), hours: nil)
        let superseded = FastingEngine.supersededOpenFasts(in: [newer, older])
        XCTAssertEqual(superseded.map(\.id), [older.id])
        XCTAssertEqual(superseded.first?.endedAt, newer.startedAt)
    }

    func test_supersededOpenFasts_oneOpenFast_closesNothing() {
        let open = fast(start: date(2026, 10, 20, 20), hours: nil)
        let ended = fast(start: date(2026, 10, 19, 20), hours: 16)
        XCTAssertTrue(FastingEngine.supersededOpenFasts(in: [open, ended]).isEmpty)
    }

    // MARK: - Stage at time t

    func test_stage_followsElapsedHourThresholds() {
        XCTAssertEqual(FastingEngine.stage(forElapsed: 0), .fed)
        XCTAssertEqual(FastingEngine.stage(forElapsed: 3.99 * 3600), .fed)
        XCTAssertEqual(FastingEngine.stage(forElapsed: 4 * 3600), .earlyFasting)
        XCTAssertEqual(FastingEngine.stage(forElapsed: 11.9 * 3600), .earlyFasting)
        XCTAssertEqual(FastingEngine.stage(forElapsed: 12 * 3600), .fatBurning)
        XCTAssertEqual(FastingEngine.stage(forElapsed: 16 * 3600), .ketosis)
        XCTAssertEqual(FastingEngine.stage(forElapsed: 40 * 3600), .ketosis)
    }

    func test_stage_ofActiveFast_usesNow() {
        let start = date(2026, 10, 20, 20)
        let open = fast(start: start, hours: nil)
        XCTAssertEqual(FastingEngine.stage(of: open, at: start.addingTimeInterval(13 * 3600)), .fatBurning)
        XCTAssertEqual(FastingEngine.timeUntilNextStage(of: open, at: start.addingTimeInterval(13 * 3600)), 3 * 3600)
    }

    func test_stage_ofEndedFast_freezesAtEnd() {
        let start = date(2026, 10, 20, 20)
        let ended = fast(start: start, hours: 10)
        XCTAssertEqual(FastingEngine.stage(of: ended, at: start.addingTimeInterval(48 * 3600)), .earlyFasting)
    }

    func test_timeUntilNextStage_inLastStage_isNil() {
        let start = date(2026, 10, 20, 20)
        XCTAssertNil(FastingEngine.timeUntilNextStage(of: fast(start: start, hours: nil), at: start.addingTimeInterval(20 * 3600)))
    }

    // MARK: - Progress

    func test_progressAndRemaining_halfwayThroughSixteenHours() {
        let start = date(2026, 10, 20, 20)
        let open = fast(start: start, hours: nil)
        let now = start.addingTimeInterval(8 * 3600)
        XCTAssertEqual(FastingEngine.progress(open, at: now), 0.5, accuracy: 0.0001)
        XCTAssertEqual(FastingEngine.remaining(open, at: now), 8 * 3600, accuracy: 0.001)
    }

    func test_progress_pastTarget_clampsToOne() {
        let start = date(2026, 10, 20, 20)
        let open = fast(start: start, hours: nil)
        XCTAssertEqual(FastingEngine.progress(open, at: start.addingTimeInterval(20 * 3600)), 1)
        XCTAssertEqual(FastingEngine.remaining(open, at: start.addingTimeInterval(20 * 3600)), 0)
    }

    func test_elapsed_clockBeforeStart_isZero() {
        let start = date(2026, 10, 20, 20)
        XCTAssertEqual(FastingEngine.elapsed(fast(start: start, hours: nil), at: start.addingTimeInterval(-60)), 0)
    }

    func test_metGoal_requiresEndedFastReachingTarget() {
        let start = date(2026, 10, 20, 20)
        XCTAssertTrue(FastingEngine.metGoal(fast(start: start, hours: 16)))
        XCTAssertFalse(FastingEngine.metGoal(fast(start: start, hours: 15.9)))
        XCTAssertFalse(FastingEngine.metGoal(fast(start: start, hours: nil)))
    }

    // MARK: - Crossing midnight

    func test_fastCrossingMidnight_countsForTheDayItEnds() {
        let overnight = fast(start: date(2026, 10, 19, 20), hours: 16) // ends 20 Oct 12:00
        let days = FastingEngine.completionDays([overnight], calendar: stockholm)
        XCTAssertEqual(days, [stockholm.startOfDay(for: date(2026, 10, 20, 12))])
        XCTAssertEqual(FastingEngine.currentStreak([overnight], asOf: date(2026, 10, 20, 18), calendar: stockholm), 1)
    }

    // MARK: - Streaks

    func test_currentStreak_consecutiveDaysEndingToday() {
        let fasts = (18...20).map { fast(start: date(2026, 10, $0, 0), hours: 16) }
        XCTAssertEqual(FastingEngine.currentStreak(fasts, asOf: date(2026, 10, 20, 22), calendar: stockholm), 3)
    }

    func test_currentStreak_todayNotYetDone_keepsYesterdaysRun() {
        let fasts = (18...19).map { fast(start: date(2026, 10, $0, 0), hours: 16) }
        XCTAssertEqual(FastingEngine.currentStreak(fasts, asOf: date(2026, 10, 20, 9), calendar: stockholm), 2)
    }

    func test_currentStreak_missedDay_resetsToZero() {
        let fasts = [fast(start: date(2026, 10, 17, 0), hours: 16)]
        XCTAssertEqual(FastingEngine.currentStreak(fasts, asOf: date(2026, 10, 20, 9), calendar: stockholm), 0)
    }

    func test_currentStreak_fastEndedEarly_doesNotCount() {
        let fasts = [
            fast(start: date(2026, 10, 19, 0), hours: 16),
            fast(start: date(2026, 10, 20, 0), hours: 10),
        ]
        XCTAssertEqual(FastingEngine.currentStreak(fasts, asOf: date(2026, 10, 20, 22), calendar: stockholm), 1)
    }

    func test_bestStreak_findsLongestRunAcrossGaps() {
        let fasts = [1, 2, 3, 5, 6].map { fast(start: date(2026, 10, $0, 0), hours: 16) }
        XCTAssertEqual(FastingEngine.bestStreak(fasts, calendar: stockholm), 3)
        XCTAssertEqual(FastingEngine.bestStreak([], calendar: stockholm), 0)
    }

    func test_currentStreak_frozenMissedDay_bridgesTheRun() {
        let fasts = [17, 18, 20].map { fast(start: date(2026, 10, $0, 0), hours: 16) }
        let frozen: Set = [StreakFreezeService.dayKey(for: date(2026, 10, 19, 12), calendar: stockholm)]
        XCTAssertEqual(FastingEngine.currentStreak(fasts, asOf: date(2026, 10, 20, 22), calendar: stockholm), 1)
        XCTAssertEqual(
            FastingEngine.currentStreak(fasts, asOf: date(2026, 10, 20, 22), frozenDayKeys: frozen, calendar: stockholm), 4
        )
    }

    func test_bestStreak_trailingFreezeAfterTheLastFast_addsNothing() {
        let fasts = [1, 2, 3, 5, 6].map { fast(start: date(2026, 10, $0, 0), hours: 16) }
        let frozen = Set([4, 7].map { StreakFreezeService.dayKey(for: date(2026, 10, $0, 12), calendar: stockholm) })
        XCTAssertEqual(FastingEngine.bestStreak(fasts, frozenDayKeys: frozen, calendar: stockholm), 6)
    }

    func test_currentStreak_whereDSTSkipsMidnight_staysContinuous() {
        // Havana springs forward at midnight on 8 March 2026, so that day
        // starts at 01:00.
        var havana = Calendar(identifier: .gregorian)
        havana.timeZone = TimeZone(identifier: "America/Havana")!
        let start = { (day: Int) in havana.date(from: DateComponents(year: 2026, month: 3, day: day, hour: 2))! }
        let fasts = (6...9).map { fast(start: start($0), hours: 16) }
        let now = havana.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 20))!
        let frozen: Set = [StreakFreezeService.dayKey(for: start(5), calendar: havana)]
        XCTAssertEqual(FastingEngine.currentStreak(fasts, asOf: now, frozenDayKeys: frozen, calendar: havana), 4)
        XCTAssertEqual(FastingEngine.bestStreak(fasts, frozenDayKeys: frozen, calendar: havana), 4)
    }

    func test_twoFastsSameDay_countOnce() {
        let fasts = [
            fast(start: date(2026, 10, 20, 0), hours: 16),
            fast(start: date(2026, 10, 19, 22), hours: 16),
        ]
        XCTAssertEqual(FastingEngine.bestStreak(fasts, calendar: stockholm), 1)
    }

    // MARK: - DST

    func test_fastAcrossSpringForward_lastsFullTargetInElapsedTime() {
        // Stockholm springs forward at 02:00 on 29 March 2026.
        let start = date(2026, 3, 28, 22)
        let open = fast(start: start, hours: nil)
        let targetEnd = open.targetEnd
        XCTAssertEqual(targetEnd.timeIntervalSince(start), 16 * 3600)
        // Wall clock reads an hour later than a naive 22:00 + 16 h = 14:00.
        XCTAssertEqual(stockholm.component(.hour, from: targetEnd), 15)
        XCTAssertEqual(FastingEngine.stage(of: open, at: targetEnd), .ketosis)
        XCTAssertEqual(FastingEngine.remaining(open, at: targetEnd), 0)
    }

    func test_streak_spanningDSTChange_staysContinuous() {
        let springFasts = (28...30).map { fast(start: date(2026, 3, $0, 0), hours: 16) }
        XCTAssertEqual(FastingEngine.currentStreak(springFasts, asOf: date(2026, 3, 30, 20), calendar: stockholm), 3)
        XCTAssertEqual(FastingEngine.bestStreak(springFasts, calendar: stockholm), 3)

        // Stockholm falls back at 03:00 on 25 October 2026.
        let autumnFasts = (24...26).map { fast(start: date(2026, 10, $0, 0), hours: 16) }
        XCTAssertEqual(FastingEngine.currentStreak(autumnFasts, asOf: date(2026, 10, 26, 20), calendar: stockholm), 3)
        XCTAssertEqual(FastingEngine.bestStreak(autumnFasts, calendar: stockholm), 3)
    }

    // MARK: - Helpers

    func test_averageDuration_ignoresActiveFast() {
        let start = date(2026, 10, 1, 0)
        let fasts = [
            fast(start: start, hours: 14),
            fast(start: start.addingTimeInterval(86_400), hours: 18),
            fast(start: start.addingTimeInterval(2 * 86_400), hours: nil),
        ]
        XCTAssertEqual(FastingEngine.averageDuration(fasts) ?? 0, 16 * 3600, accuracy: 0.001)
        XCTAssertNil(FastingEngine.averageDuration([]))
    }

    func test_clock_formatsHoursAndMinutesWithoutWrapping() {
        XCTAssertEqual(FastingEngine.clock(16 * 3600 + 5 * 60), "16:05")
        XCTAssertEqual(FastingEngine.clock(36 * 3600), "36:00")
        XCTAssertEqual(FastingEngine.clock(-5), "0:00")
    }

    func test_clampedTargetHours_staysInRange() {
        XCTAssertEqual(FastingEngine.clampedTargetHours(0), 1)
        XCTAssertEqual(FastingEngine.clampedTargetHours(100), 72)
        XCTAssertEqual(FastingEngine.clampedTargetHours(.nan), 16)
    }

    func test_fastingProtocol_unknownStoredValue_readsAsCustom() {
        XCTAssertEqual(FastingProtocol(storedRaw: "5:2"), .custom)
        XCTAssertEqual(FastingProtocol(storedRaw: "16:8"), .sixteen)
        XCTAssertEqual(FastingProtocol.omad.defaultFastingHours, 23)
    }

    // MARK: - Editing times (D009)

    func test_endRange_endedFast_stopsAtNextFastStart() {
        let first = fast(start: date(2026, 10, 20, 20), hours: 22)
        let second = fast(start: date(2026, 10, 21, 20), hours: nil)
        let range = FastingEngine.endRange(of: first, in: [second, first], now: date(2026, 10, 22, 9))

        XCTAssertEqual(range.lowerBound, first.startedAt)
        XCTAssertEqual(range.upperBound, second.startedAt)
    }

    func test_endRange_openFast_stopsAtNow() {
        let open = fast(start: date(2026, 10, 20, 20), hours: nil)
        let now = date(2026, 10, 21, 18)
        XCTAssertEqual(FastingEngine.endRange(of: open, in: [open], now: now).upperBound, now)
    }

    func test_startRange_stopsAtPreviousFastEnd() {
        let first = fast(start: date(2026, 10, 19, 20), hours: 16)
        let second = fast(start: date(2026, 10, 20, 20), hours: 16)
        let range = FastingEngine.startRange(of: second, in: [second, first], now: date(2026, 10, 22, 9))

        XCTAssertEqual(range.lowerBound, first.endedAt)
        XCTAssertEqual(range.upperBound, second.endedAt)
    }

    // MARK: - A meal logged during a fast (E106)

    private func meal(at date: Date, calories: Int = 450) -> MealEntry {
        MealEntry(date: date, category: .breakfast, name: "Oats", calories: calories,
                  proteinG: 15, carbsG: 60, fatG: 10, source: .manual)
    }

    func test_firstMealBreaking_breakfastDuringFast_returnsItsTime() {
        let open = fast(start: date(2026, 10, 20, 20), hours: nil)
        let breakfast = date(2026, 10, 21, 8, 30)
        XCTAssertEqual(
            FastingEngine.firstMealBreaking(open, meals: [meal(at: breakfast)], now: date(2026, 10, 21, 9)),
            breakfast
        )
    }

    func test_firstMealBreaking_severalMeals_returnsTheEarliest() {
        let open = fast(start: date(2026, 10, 20, 20), hours: nil)
        let meals = [meal(at: date(2026, 10, 21, 10)), meal(at: date(2026, 10, 21, 8))]
        XCTAssertEqual(
            FastingEngine.firstMealBreaking(open, meals: meals, now: date(2026, 10, 21, 11)),
            date(2026, 10, 21, 8)
        )
    }

    func test_firstMealBreaking_zeroCalorieDrink_doesNotBreakTheFast() {
        let open = fast(start: date(2026, 10, 20, 20), hours: nil)
        let coffee = meal(at: date(2026, 10, 21, 7), calories: 0)
        XCTAssertNil(FastingEngine.firstMealBreaking(open, meals: [coffee], now: date(2026, 10, 21, 9)))
    }

    func test_firstMealBreaking_mealBeforeStartOrStillAhead_isIgnored() {
        let open = fast(start: date(2026, 10, 20, 20), hours: nil)
        let dinner = meal(at: date(2026, 10, 20, 19))
        let plannedLunch = meal(at: date(2026, 10, 21, 12))
        XCTAssertNil(FastingEngine.firstMealBreaking(open, meals: [dinner, plannedLunch], now: date(2026, 10, 21, 9)))
    }

    func test_firstMealBreaking_endedFast_offersNothing() {
        let ended = fast(start: date(2026, 10, 20, 20), hours: 16)
        XCTAssertNil(FastingEngine.firstMealBreaking(ended, meals: [meal(at: date(2026, 10, 21, 8))], now: date(2026, 10, 21, 13)))
    }
    // MARK: - Meals during a fast

    func test_fastingWindowToday_overnightFast_runsFromMidnightToTarget() {
        let open = fast(start: date(2026, 10, 20, 20), hours: nil)
        XCTAssertEqual(FastingEngine.fastingWindowToday(open, now: date(2026, 10, 21, 9), calendar: stockholm), 0..<(12 * 60))
    }

    func test_fastingWindowToday_startedToday_runsFromItsStartToMidnight() {
        let open = fast(start: date(2026, 10, 20, 20), hours: nil)
        XCTAssertEqual(FastingEngine.fastingWindowToday(open, now: date(2026, 10, 20, 21), calendar: stockholm), (20 * 60)..<(24 * 60))
    }

    func test_fastingWindowToday_targetReachedEndedOrNoFast_isNil() {
        let open = fast(start: date(2026, 10, 20, 20), hours: nil)
        XCTAssertNil(FastingEngine.fastingWindowToday(open, now: date(2026, 10, 21, 13), calendar: stockholm))
        XCTAssertNil(FastingEngine.fastingWindowToday(nil, now: date(2026, 10, 21, 9), calendar: stockholm))
        let ended = fast(start: date(2026, 10, 20, 20), hours: 10)
        XCTAssertNil(FastingEngine.fastingWindowToday(ended, now: date(2026, 10, 21, 9), calendar: stockholm))
    }

    func test_isFasting_onlyBetweenStartAndTarget() {
        let open = fast(start: date(2026, 10, 20, 20), hours: nil)
        XCTAssertTrue(FastingEngine.isFasting(open, at: date(2026, 10, 21, 8)))
        XCTAssertFalse(FastingEngine.isFasting(open, at: date(2026, 10, 21, 12, 30)))
        XCTAssertFalse(FastingEngine.isFasting(open, at: date(2026, 10, 20, 19)))
    }

}

/// Store-level round trip against the in-memory SwiftData container.
@MainActor
final class FastingStoreTests: XCTestCase {

    private var store: FastingStore!
    private var repo: SwiftDataRepository!

    override func setUp() {
        super.setUp()
        repo = SwiftDataRepository.shared
        repo.configureForTesting()
        store = FastingStore.shared
        store.load()
    }

    override func tearDown() {
        repo.deleteAll()
        store.load()
        super.tearDown()
    }

    func test_deliveredAlertsStillTrue_activeFastPastItsGoal_keepsFastComplete() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let fast = FastSession(startedAt: start, targetHours: 16, plan: .sixteen, remindsAtEnd: true)

        let kept = FastingStore.deliveredAlertsStillTrue(for: fast, now: start.addingTimeInterval(16 * 3600 + 600))

        XCTAssertTrue(kept.complete)
        XCTAssertFalse(kept.overrun)
    }

    func test_deliveredAlertsStillTrue_endedOrBeforeGoal_withdrawsThem() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var fast = FastSession(startedAt: start, targetHours: 16, plan: .sixteen, remindsAtEnd: true)

        XCTAssertFalse(FastingStore.deliveredAlertsStillTrue(for: fast, now: start.addingTimeInterval(3600)).complete)
        fast.endedAt = start.addingTimeInterval(17 * 3600)
        XCTAssertFalse(FastingStore.deliveredAlertsStillTrue(for: fast, now: start.addingTimeInterval(18 * 3600)).complete)
        XCTAssertFalse(FastingStore.deliveredAlertsStillTrue(for: nil, now: start).complete)
    }

    func test_startThenEnd_persistsOneEndedFast() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        store.start(plan: .eighteen, targetHours: 18, remindsAtEnd: false, at: start)
        XCTAssertNotNil(store.active)

        store.end(at: start.addingTimeInterval(18 * 3600))
        store.load()

        XCTAssertNil(store.active)
        XCTAssertEqual(store.ended.count, 1)
        XCTAssertEqual(store.ended.first?.plan, .eighteen)
        XCTAssertTrue(store.ended.first.map(FastingEngine.metGoal) ?? false)
    }

    func test_resume_afterEnd_reopensTheSameFast() {
        let fast = store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false,
                               at: Date().addingTimeInterval(-3600))
        store.end()

        store.resume(id: fast.id)
        store.load()

        XCTAssertEqual(store.active?.id, fast.id)
        XCTAssertEqual(store.active?.startedAt, fast.startedAt)
        XCTAssertEqual(repo.loadFasts().count, 1)
    }

    func test_resume_olderFast_isIgnored() {
        let older = store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false,
                                at: Date().addingTimeInterval(-7200))
        store.end(at: Date().addingTimeInterval(-5400))
        store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false, at: Date().addingTimeInterval(-3600))
        store.end()

        store.resume(id: older.id)

        XCTAssertNil(store.active)
    }

    func test_start_whileFasting_keepsTheOpenFast() {
        let first = store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false)
        let second = store.start(plan: .twenty, targetHours: 20, remindsAtEnd: false)
        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(repo.loadFasts().count, 1)
    }

    func test_updateStart_neverMovesIntoTheFuture() {
        let now = Date()
        store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false, at: now.addingTimeInterval(-3600))
        store.updateStart(now.addingTimeInterval(3600), now: now)
        XCTAssertEqual(store.active?.startedAt, now)
    }

    func test_updateStart_beforePreviousFastEnded_clampsToThatEnd() {
        let now = Date()
        let previousEnd = now.addingTimeInterval(-5 * 3600)
        store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false, at: now.addingTimeInterval(-20 * 3600))
        store.end(at: previousEnd)
        store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false, at: now.addingTimeInterval(-3600))
        store.updateStart(now.addingTimeInterval(-10 * 3600), now: now)
        XCTAssertEqual(store.active?.startedAt, previousEnd)
    }

    func test_updateStart_daysBack_clampsToElapsedCeiling() {
        let now = Date()
        store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false, at: now.addingTimeInterval(-3600))
        store.updateStart(now.addingTimeInterval(-30 * 24 * 3600), now: now)
        XCTAssertEqual(store.active?.startedAt, now.addingTimeInterval(-FastingWindow.elapsedCeiling))
    }

    func test_delete_removesFromHistory() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false, at: start)
        store.end(at: start.addingTimeInterval(3600))
        guard let id = store.ended.first?.id else { return XCTFail("Expected an ended fast") }
        store.delete(id: id)
        XCTAssertTrue(repo.loadFasts().isEmpty)
    }

    func test_load_twoOpenFastsFromSync_keepsOnlyTheNewestRunning() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let older = FastSession(startedAt: start, targetHours: 16, plan: .sixteen)
        let newer = FastSession(startedAt: start.addingTimeInterval(3600), targetHours: 16, plan: .sixteen)
        repo.upsertFast(older)
        repo.upsertFast(newer)

        store.load()
        store.end(at: start.addingTimeInterval(5 * 3600))

        XCTAssertNil(store.active, "Ending the newest fast must not resurrect the older one")
        XCTAssertEqual(store.ended.count, 2)
    }

    func test_lastPlan_defaultsToSixteenEight() {
        XCTAssertEqual(store.lastPlan.plan, .sixteen)
        XCTAssertEqual(store.lastPlan.hours, 16)
    }

    func test_mealDuringFast_offersEndWithoutEnding_thenEndsAtMealTime() {
        let fast = store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false,
                               at: Date().addingTimeInterval(-12 * 3600))
        let ate = Date().addingTimeInterval(-2 * 3600)
        let breakfast = MealEntry(date: ate, category: .breakfast, name: "Oats", calories: 450,
                                  proteinG: 15, carbsG: 60, fatG: 10, source: .manual)

        store.noteMealsLogged([breakfast])

        XCTAssertEqual(store.active?.id, fast.id, "Logging a meal never ends the fast by itself")
        XCTAssertEqual(store.activeMealOffer?.mealAt, ate)
        XCTAssertEqual(store.activeMealOffer?.fastStartedAt, fast.startedAt)

        store.acceptMealOffer()

        XCTAssertNil(store.active)
        XCTAssertEqual(store.ended.first?.endedAt, ate)
        XCTAssertNil(store.activeMealOffer)
    }

    func test_mealOffer_dismissed_leavesFastRunning() {
        store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false,
                    at: Date().addingTimeInterval(-12 * 3600))
        let snack = MealEntry(date: Date().addingTimeInterval(-600), category: .snack, name: "Bar", calories: 200,
                              proteinG: 10, carbsG: 20, fatG: 8, source: .manual)
        store.noteMealsLogged([snack])

        store.dismissMealOffer()

        XCTAssertNil(store.activeMealOffer)
        XCTAssertNotNil(store.active)
    }

    func test_endAtEarlierTime_savesTheRealLength() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false, at: start)
        let ate = start.addingTimeInterval(12 * 3600)
        store.end(at: ate, now: start.addingTimeInterval(18 * 3600))

        XCTAssertEqual(store.ended.first?.endedAt, ate)
        XCTAssertFalse(store.ended.first.map(FastingEngine.metGoal) ?? true)
    }

    func test_updateEnded_movesEndEarlier() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false, at: start)
        store.end(at: start.addingTimeInterval(22 * 3600))
        guard let id = store.ended.first?.id else { return XCTFail("Expected an ended fast") }

        store.updateEnded(id: id, startedAt: start, endedAt: start.addingTimeInterval(14 * 3600))

        XCTAssertEqual(store.ended.first?.endedAt, start.addingTimeInterval(14 * 3600))
    }

    func test_updateEnded_pastNextFastStart_clampsToThatStart() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false, at: start)
        store.end(at: start.addingTimeInterval(16 * 3600))
        guard let id = store.ended.first?.id else { return XCTFail("Expected an ended fast") }
        let nextStart = start.addingTimeInterval(20 * 3600)
        store.start(plan: .sixteen, targetHours: 16, remindsAtEnd: false, at: nextStart)

        store.updateEnded(id: id, startedAt: start, endedAt: start.addingTimeInterval(30 * 3600))

        XCTAssertEqual(store.sessions.first { $0.id == id }?.endedAt, nextStart)
    }
}
