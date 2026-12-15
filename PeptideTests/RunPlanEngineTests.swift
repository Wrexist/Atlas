import XCTest
@testable import Peptide

/// The easy run sized from recent Health runs: the median distance, the
/// faster half's median pace plus 30 s/km, only runs that say something,
/// and no run while the legs rest from a long or hard one.
final class RunPlanEngineTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// 2026-12-12 08:00 UTC.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 8))!
    }

    private func run(
        daysAgo: Int,
        km: Double,
        paceSecondsPerKm: Double,
        activity: CardioActivity = .running,
        hoursAgo: Int = 0
    ) -> ImportedCardioWorkout {
        let start = calendar.date(byAdding: .day, value: -daysAgo, to: now)!.addingTimeInterval(TimeInterval(-hoursAgo * 3600))
        let seconds = km * paceSecondsPerKm
        return ImportedCardioWorkout(
            id: UUID(),
            activity: activity,
            start: start,
            end: start.addingTimeInterval(seconds),
            duration: seconds,
            distanceMeters: km * 1000,
            activeKilocalories: nil,
            averageHeartRate: nil,
            sourceName: "Apple Watch"
        )
    }

    private func suggestion(_ workouts: [ImportedCardioWorkout]) -> RunPlanEngine.Suggestion? {
        RunPlanEngine.suggestion(from: workouts, now: now, calendar: calendar)
    }

    func test_fewerThanThreeRuns_suggestsNothing() {
        XCTAssertNil(suggestion([run(daysAgo: 1, km: 8, paceSecondsPerKm: 330), run(daysAgo: 3, km: 6, paceSecondsPerKm: 330)]))
    }

    func test_threeRuns_takesTheMedianDistance() {
        let plan = suggestion([
            run(daysAgo: 1, km: 5, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 10, paceSecondsPerKm: 330),
            run(daysAgo: 5, km: 7, paceSecondsPerKm: 330),
        ])
        XCTAssertEqual(plan?.km, 7)
    }

    func test_evenCount_averagesTheTwoMiddleRuns() {
        let plan = suggestion([
            run(daysAgo: 1, km: 5, paceSecondsPerKm: 300),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 310),
            run(daysAgo: 5, km: 8, paceSecondsPerKm: 320),
            run(daysAgo: 7, km: 11, paceSecondsPerKm: 330),
        ])
        XCTAssertEqual(plan?.km, 7)
        // The faster half is 300 and 310.
        XCTAssertEqual(plan?.paceSecondsPerKm, 305 + 30)
    }

    func test_distance_roundsToTheNearestHalfKilometre() {
        let plan = suggestion([
            run(daysAgo: 1, km: 6.7, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 6.8, paceSecondsPerKm: 330),
            run(daysAgo: 5, km: 6.9, paceSecondsPerKm: 330),
        ])
        XCTAssertEqual(plan?.km, 7)

        let lower = suggestion([
            run(daysAgo: 1, km: 6.2, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 6.6, paceSecondsPerKm: 330),
            run(daysAgo: 5, km: 6.7, paceSecondsPerKm: 330),
        ])
        XCTAssertEqual(lower?.km, 6.5)
    }

    func test_shortUsualRuns_areRaisedToThreeKilometres() {
        let plan = suggestion([
            run(daysAgo: 1, km: 1.5, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 2, paceSecondsPerKm: 330),
            run(daysAgo: 5, km: 2.2, paceSecondsPerKm: 330),
        ])
        XCTAssertEqual(plan?.km, 3)
    }

    func test_longUsualRuns_areCappedAtTwelveKilometres() {
        let plan = suggestion([
            run(daysAgo: 1, km: 18, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 21, paceSecondsPerKm: 330),
            run(daysAgo: 5, km: 16, paceSecondsPerKm: 330),
        ])
        XCTAssertEqual(plan?.km, 12)
    }

    func test_longestRunEightKm_capsSuggestionAtEightPointEight() {
        let plan = suggestion([
            run(daysAgo: 2, km: 8, paceSecondsPerKm: 330),
            run(daysAgo: 33, km: 12, paceSecondsPerKm: 330),
            run(daysAgo: 35, km: 12, paceSecondsPerKm: 330),
        ])
        XCTAssertEqual(plan?.km, 8.8, "Older long runs don't lift the cap past 110 % of this month's longest")
    }

    func test_noRunsIn30Days_suggestsThreeKm() {
        let plan = suggestion([
            run(daysAgo: 31, km: 8, paceSecondsPerKm: 330),
            run(daysAgo: 35, km: 8, paceSecondsPerKm: 330),
            run(daysAgo: 40, km: 8, paceSecondsPerKm: 330),
        ])
        XCTAssertEqual(plan?.km, 3)
    }

    func test_usualRunWellUnderLongest_isNotCapped() {
        let plan = suggestion([
            run(daysAgo: 2, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 4, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 6, km: 10, paceSecondsPerKm: 330),
        ])
        XCTAssertEqual(plan?.km, 6)
    }

    func test_legsLikelyTomorrow_noHardRunToday() throws {
        let usual = try XCTUnwrap(suggestion([
            run(daysAgo: 2, km: 10, paceSecondsPerKm: 330),
            run(daysAgo: 4, km: 10, paceSecondsPerKm: 330),
            run(daysAgo: 6, km: 10, paceSecondsPerKm: 330),
        ]))
        let short = RunPlanEngine.beforeLegDay(usual)
        XCTAssertEqual(short.km, 7, "At 6:00 /km, 7 km is the longest half kilometre under 45 minutes")
        XCTAssertLessThan(short.km * Double(short.paceSecondsPerKm), Double(RunPlanEngine.beforeLegDayMaxSeconds))
        XCTAssertEqual(short.paceSecondsPerKm, usual.paceSecondsPerKm, "Still the easy pace, never a hard one")
    }

    func test_beforeLegDay_shortRun_isLeftAsItIs() {
        let run = RunPlanEngine.Suggestion(km: 5, paceSecondsPerKm: 360, recent: [])
        XCTAssertEqual(RunPlanEngine.beforeLegDay(run), run)
    }

    func test_easyPace_isTheFasterHalfsMedianPlusThirtySeconds() {
        let plan = suggestion([
            run(daysAgo: 1, km: 8, paceSecondsPerKm: 290),
            run(daysAgo: 3, km: 8, paceSecondsPerKm: 300),
            run(daysAgo: 5, km: 8, paceSecondsPerKm: 360),
        ])
        // The faster half is 290 and 300.
        XCTAssertEqual(plan?.paceSecondsPerKm, 325)
    }

    func test_easyPace_followingThePlan_doesNotDriftSlower() {
        let plan = suggestion([
            run(daysAgo: 1, km: 8, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 8, paceSecondsPerKm: 330),
            run(daysAgo: 5, km: 8, paceSecondsPerKm: 330),
            run(daysAgo: 8, km: 8, paceSecondsPerKm: 300),
            run(daysAgo: 10, km: 8, paceSecondsPerKm: 300),
        ])
        XCTAssertEqual(plan?.paceSecondsPerKm, 330, "Three easy runs at the suggested pace keep it where it was")
    }

    func test_dayAfterALongRun_suggestsNothing() {
        let plan = suggestion([
            run(daysAgo: 1, km: 10, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 5, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 7, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertNil(plan, "10 km is over 1.3x the usual 6 km")
    }

    func test_dayAfterAHardRun_suggestsNothing() {
        let plan = suggestion([
            run(daysAgo: 1, km: 6, paceSecondsPerKm: 300),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 5, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 7, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertNil(plan, "30 s/km faster than the usual pace was a hard run")
    }

    func test_afterTwoRunDaysInARow_suggestsNothing() {
        let plan = suggestion([
            run(daysAgo: 1, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 2, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 4, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertNil(plan)
    }

    func test_dayAfterAShortEasyRun_stillSuggests() {
        let plan = suggestion([
            run(daysAgo: 1, km: 5, paceSecondsPerKm: 340),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 5, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertEqual(plan?.km, 6)
    }

    func test_runEarlierToday_suggestsNothing() {
        let plan = suggestion([
            run(daysAgo: 0, km: 6, paceSecondsPerKm: 330, hoursAgo: 2),
            run(daysAgo: 2, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 4, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertNil(plan, "Today already has its run")
    }

    func test_runLateYesterday_stillSuggests() {
        let plan = suggestion([
            run(daysAgo: 0, km: 6, paceSecondsPerKm: 330, hoursAgo: 9),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 5, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertEqual(plan?.km, 6)
    }

    func test_implausiblePace_isIgnored() {
        let plan = suggestion([
            run(daysAgo: 1, km: 6, paceSecondsPerKm: 120),
            run(daysAgo: 2, km: 6, paceSecondsPerKm: 1000),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 4, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertNil(plan, "A car ride and a walk aren't runs to size from")
    }

    func test_zeroDurationRun_isIgnored() {
        let start = calendar.date(byAdding: .day, value: -1, to: now)!
        let instant = ImportedCardioWorkout(
            id: UUID(),
            activity: .running,
            start: start,
            end: start,
            duration: 0,
            distanceMeters: 6000,
            activeKilocalories: nil,
            averageHeartRate: nil,
            sourceName: "Apple Watch"
        )
        let plan = suggestion([
            instant,
            run(daysAgo: 2, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertNil(plan)
    }

    func test_runDatedInTheFuture_isIgnored() {
        let plan = suggestion([
            run(daysAgo: -2, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 2, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertNil(plan)
    }

    func test_runsUnderOneKilometre_areIgnored() {
        let plan = suggestion([
            run(daysAgo: 1, km: 0.6, paceSecondsPerKm: 240),
            run(daysAgo: 2, km: 0.8, paceSecondsPerKm: 240),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 4, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertNil(plan, "Two real runs are too few")
    }

    func test_runsOlderThanSixWeeks_areIgnored() {
        let plan = suggestion([
            run(daysAgo: 1, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 10, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 43, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertNil(plan)
    }

    func test_otherActivities_areIgnored() {
        let plan = suggestion([
            run(daysAgo: 1, km: 20, paceSecondsPerKm: 120, activity: .cycling),
            run(daysAgo: 2, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 330),
        ])
        XCTAssertNil(plan)
    }

    func test_recent_isTheLastThreeRunsNewestFirst() {
        let plan = suggestion([
            run(daysAgo: 9, km: 9, paceSecondsPerKm: 330),
            run(daysAgo: 2, km: 5, paceSecondsPerKm: 300),
            run(daysAgo: 6, km: 8, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 320),
        ])
        XCTAssertEqual(plan?.recent.map(\.km), [5, 6, 8])
        XCTAssertEqual(plan?.recent.first?.paceSecondsPerKm, 300)
    }

    func test_planKey_correctedRun_changesTheKey() {
        let runs = [
            run(daysAgo: 1, km: 5, paceSecondsPerKm: 330),
            run(daysAgo: 3, km: 6, paceSecondsPerKm: 330),
            run(daysAgo: 5, km: 7, paceSecondsPerKm: 330),
        ]
        var corrected = runs
        corrected[0] = ImportedCardioWorkout(
            id: runs[0].id,
            activity: .running,
            start: runs[0].start,
            end: runs[0].end,
            duration: runs[0].duration,
            distanceMeters: 5400,
            activeKilocalories: nil,
            averageHeartRate: nil,
            sourceName: "Apple Watch"
        )

        XCTAssertEqual(RunPlanEngine.planKey(suggestion(runs)), RunPlanEngine.planKey(suggestion(runs)))
        XCTAssertNotEqual(RunPlanEngine.planKey(suggestion(runs)), RunPlanEngine.planKey(suggestion(corrected)),
                          "A run Health corrects in place keeps its start, so the key must read its distance")
    }

    func test_planKey_noSuggestion_readsNone() {
        XCTAssertEqual(RunPlanEngine.planKey(nil), "none")
    }

    func test_paceLabel_readsMinutesAndSeconds() {
        XCTAssertEqual(RunPlanEngine.paceLabel(secondsPerKm: 330, unit: .metric), "5:30")
        XCTAssertEqual(RunPlanEngine.paceLabel(secondsPerKm: 305, unit: .metric), "5:05")
    }

    func test_paceLabel_imperial_readsPerMile() {
        // 330 s/km × 1.609344 = 531 s = 8:51 /mi.
        XCTAssertEqual(RunPlanEngine.paceLabel(secondsPerKm: 330, unit: .imperial), "8:51")
    }
}
