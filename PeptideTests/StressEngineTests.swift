import XCTest
@testable import Peptide

final class StressEngineTests: XCTestCase {

    /// 2025-10-11 07:00 UTC, on the 5-minute grid.
    private let wake = Date(timeIntervalSince1970: 1_760_166_000)

    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func at(minutes: Double) -> Date { wake.addingTimeInterval(minutes * 60) }

    /// One bucket per slot from `from` to `to` minutes after waking.
    private func buckets(_ value: Double, from: Double, to: Double) -> [StressEngine.Bucket] {
        stride(from: from, to: to, by: 5).map { StressEngine.Bucket(start: at(minutes: $0), value: value) }
    }

    /// Still days before `wake`: 09:00–17:00 alternating 58/62 bpm.
    private func history(days: Int) -> [StressEngine.Bucket] {
        (1...days).flatMap { day -> [StressEngine.Bucket] in
            let start = wake.addingTimeInterval(Double(-day) * 86_400 + 2 * 3600)
            return (0..<96).map { slot in
                StressEngine.Bucket(start: start.addingTimeInterval(Double(slot) * 300), value: slot.isMultiple(of: 2) ? 58 : 62)
            }
        }
    }

    private let ready = StressEngine.Baseline(
        stillHeartRate: 60, heartRateScale: 5, lnHRV: log(50), lnHRVScale: 0.2, days: 14, slots: 1000
    )

    private func day(minutes: Double, configure: (inout StressEngine.Inputs) -> Void) -> StressEngine.Day {
        var inputs = StressEngine.Inputs(wake: wake, now: at(minutes: minutes))
        inputs.calendar = utc
        inputs.baseline = ready
        configure(&inputs)
        return StressEngine.day(inputs)
    }

    // MARK: - Baseline

    func test_baseline_stillHistory_isMedianWithScaleFloor() throws {
        let baseline = try XCTUnwrap(StressEngine.baseline(
            heartRate: history(days: 6), steps: [], activeEnergy: [], hrv: [], workouts: [], sleep: [], calendar: utc
        ))
        XCTAssertEqual(baseline.stillHeartRate, 60, accuracy: 0.01)
        XCTAssertEqual(baseline.heartRateScale, StressEngine.minimumHeartRateScale)
        XCTAssertEqual(baseline.days, 6)
        XCTAssertTrue(baseline.isReady)
        XCTAssertNil(baseline.lnHRV, "No HRV readings, so HRV stays out")
    }

    func test_baseline_fourDays_isCalibrating() throws {
        let baseline = try XCTUnwrap(StressEngine.baseline(
            heartRate: history(days: 4), steps: [], activeEnergy: [], hrv: [], workouts: [], sleep: [], calendar: utc
        ))
        XCTAssertFalse(baseline.isReady)
        var inputs = StressEngine.Inputs(wake: wake, now: at(minutes: 60))
        inputs.baseline = baseline
        XCTAssertEqual(StressEngine.day(inputs).status, .calibrating(days: 4))
    }

    func test_baseline_walkingSlots_areLeftOut() throws {
        let heartRate = history(days: 6)
        // 39 walking slots plus the one after (its previous slot walked) drop
        // an even run, so the 58/62 split stays balanced.
        let walking = heartRate.prefix(39).map { StressEngine.Bucket(start: $0.start, value: 100) }
        let steps = walking.map { StressEngine.Bucket(start: $0.start, value: 300) }
        let baseline = try XCTUnwrap(StressEngine.baseline(
            heartRate: walking + heartRate.dropFirst(39), steps: steps, activeEnergy: [], hrv: [], workouts: [], sleep: [], calendar: utc
        ))
        XCTAssertEqual(baseline.stillHeartRate, 60, accuracy: 0.01)
    }

    func test_baseline_hrvAsleep_isIgnored() throws {
        let night = DateInterval(start: wake.addingTimeInterval(-8 * 3600), end: wake)
        let asleep = (0..<10).map { NightlyVitalsEngine.Reading(date: night.start.addingTimeInterval(Double($0) * 600), value: 90) }
        let daytime = (0..<6).map { NightlyVitalsEngine.Reading(date: wake.addingTimeInterval(Double(-$0 - 1) * 86_400 + 4 * 3600), value: 40) }
        let baseline = try XCTUnwrap(StressEngine.baseline(
            heartRate: history(days: 6), steps: [], activeEnergy: [], hrv: asleep + daytime, workouts: [], sleep: [night], calendar: utc
        ))
        XCTAssertEqual(try XCTUnwrap(baseline.hrvMedian), 40, accuracy: 0.01)
    }

    // MARK: - Levels

    func test_day_stillAtNormal_isCalm() {
        let result = day(minutes: 60) { $0.heartRate = buckets(60, from: 0, to: 60) }
        XCTAssertEqual(result.current?.level, 35)
        XCTAssertEqual(result.current?.zone, .calm)
        XCTAssertEqual(result.minutes[.calm], 60)
    }

    func test_baseline_afternoonBlock_getsItsOwnMedian() throws {
        // 15:00–17:00 runs ten beats higher than the morning.
        let shifted = history(days: 6).map { bucket in
            utc.component(.hour, from: bucket.start) >= 15
                ? StressEngine.Bucket(start: bucket.start, value: bucket.value + 10)
                : bucket
        }
        let baseline = try XCTUnwrap(StressEngine.baseline(
            heartRate: shifted, steps: [], activeEnergy: [], hrv: [], workouts: [], sleep: [], calendar: utc
        ))
        XCTAssertEqual(baseline.byBlock[3] ?? 0, 60, accuracy: 0.01)
        XCTAssertEqual(baseline.byBlock[5] ?? 0, 70, accuracy: 0.01)
        XCTAssertNil(baseline.byBlock[2], "No history before 09:00")
    }

    func test_day_heartRateAtItsTimeOfDayNormal_isCalm() {
        var withBlock = ready
        withBlock.byBlock = [2: 68]
        var inputs = StressEngine.Inputs(wake: wake, now: at(minutes: 60))
        inputs.calendar = utc
        inputs.baseline = withBlock
        inputs.heartRate = buckets(68, from: 0, to: 60)
        XCTAssertEqual(StressEngine.day(inputs).current?.zone, .calm)

        inputs.baseline = ready
        XCTAssertEqual(StressEngine.day(inputs).current?.zone, .raised, "Against the all-day normal of 60 it reads raised")
    }

    func test_day_stillWellBelowNormal_isRest() {
        let result = day(minutes: 30) { $0.heartRate = buckets(54, from: 0, to: 30) }
        XCTAssertEqual(result.current?.zone, .rest)
    }

    func test_day_sustainedHighHeartRateWhileStill_isHigh() {
        let result = day(minutes: 60) { $0.heartRate = buckets(75, from: 0, to: 60) }
        XCTAssertEqual(result.current?.zone, .high)
        XCTAssertEqual(result.longestHigh, 60)
        XCTAssertEqual(result.current?.heartRateAbove, 15)
    }

    func test_sustainedHighSince_afterHalfAnHourOfHigh_isTheNewestSlot() {
        let long = day(minutes: 35) { $0.heartRate = buckets(75, from: 0, to: 35) }
        XCTAssertEqual(long.sustainedHighSince, at(minutes: 30))
        let short = day(minutes: 20) { $0.heartRate = buckets(75, from: 0, to: 20) }
        XCTAssertNil(short.sustainedHighSince)
    }

    func test_day_singleHighSlot_readsRaised() {
        let result = day(minutes: 60) {
            $0.heartRate = buckets(60, from: 0, to: 30) + buckets(85, from: 30, to: 35) + buckets(60, from: 35, to: 60)
            $0.baseline = StressEngine.Baseline(stillHeartRate: 60, heartRateScale: 5, lnHRV: nil, lnHRVScale: nil, days: 14, slots: 1000)
        }
        XCTAssertNil(result.minutes[.high], "One slot can't be High on its own")
        XCTAssertNotNil(result.minutes[.raised])
    }

    func test_day_lowHRVNearby_raisesTheLevel() {
        let hrOnly = day(minutes: 10) { $0.heartRate = buckets(65, from: 0, to: 10) }
        let withLowHRV = day(minutes: 10) {
            $0.heartRate = buckets(65, from: 0, to: 10)
            $0.hrv = [NightlyVitalsEngine.Reading(date: at(minutes: 5), value: 25)]
        }
        XCTAssertGreaterThan(try XCTUnwrap(withLowHRV.current?.level), try XCTUnwrap(hrOnly.current?.level))
    }

    func test_score_hrvFarOff_isCappedAtTwo() {
        let tiny = StressEngine.score(bpm: 60, hrv: 1, baseline: ready)
        XCTAssertEqual(tiny, StressEngine.hrvWeight * StressEngine.maximumHRVZ, accuracy: 0.0001)
    }

    // MARK: - Filters

    func test_day_walking_isActiveNotStress() {
        let result = day(minutes: 30) {
            $0.heartRate = buckets(95, from: 0, to: 30)
            $0.steps = buckets(400, from: 0, to: 30)
        }
        XCTAssertTrue(result.slots.allSatisfy { $0.state == .active })
        XCTAssertNil(result.current)
    }

    func test_day_cyclingWithoutSteps_isActiveFromEnergy() {
        let result = day(minutes: 30) {
            $0.heartRate = buckets(80, from: 0, to: 30)
            $0.activeEnergy = buckets(6, from: 0, to: 30)
        }
        XCTAssertTrue(result.slots.allSatisfy { $0.state == .active })
    }

    func test_day_heartRateFarAboveNormal_isActivity() {
        let result = day(minutes: 15) { $0.heartRate = buckets(95, from: 0, to: 15) }
        XCTAssertTrue(result.slots.allSatisfy { $0.state == .active })
    }

    func test_day_afterHardWorkout_isRecoveringFor90Minutes() {
        let result = day(minutes: 160) {
            $0.workouts = [StressEngine.Workout(start: at(minutes: 0), end: at(minutes: 60), effort: 8)]
            $0.heartRate = buckets(72, from: 60, to: 160)
        }
        let afterglow = result.slots.filter { $0.start >= at(minutes: 60) && $0.start < at(minutes: 150) }
        XCTAssertTrue(afterglow.allSatisfy { $0.state == .recovering })
        XCTAssertNotNil(result.slots.last?.level, "Scored again once settled")
    }

    func test_day_afterEasyWorkout_isRecoveringFor30Minutes() {
        let result = day(minutes: 60) {
            $0.workouts = [StressEngine.Workout(start: at(minutes: 0), end: at(minutes: 20), effort: 3)]
            $0.heartRate = buckets(60, from: 20, to: 60)
        }
        XCTAssertEqual(result.slots.first { $0.start == at(minutes: 45) }?.state, .recovering)
        XCTAssertNotNil(result.slots.first { $0.start == at(minutes: 50) }?.level)
    }

    func test_day_nap_isAsleep() {
        let result = day(minutes: 60) {
            $0.heartRate = buckets(55, from: 0, to: 60)
            $0.sleep = [DateInterval(start: at(minutes: 20), end: at(minutes: 40))]
        }
        XCTAssertEqual(result.slots.filter { $0.state == .asleep }.count, 4)
    }

    func test_day_gap_isMissingAndNotInterpolated() {
        let result = day(minutes: 120) { $0.heartRate = buckets(60, from: 0, to: 30) }
        XCTAssertEqual(result.minutes[.calm], 30)
        XCTAssertNil(result.current, "Newest reading is over 30 minutes old")
        XCTAssertTrue(result.slots.contains { $0.state == .missing })
    }

    func test_slotStarts_offGridWake_startsOnTheGrid() {
        let starts = StressEngine.slotStarts(from: at(minutes: 2), to: at(minutes: 12))
        XCTAssertEqual(starts, [at(minutes: 0), at(minutes: 5), at(minutes: 10)])
    }

    // MARK: - Felt vs measured

    func test_mismatch_highHourButFeltFine_isBodyStressed() {
        let result = day(minutes: 70) { $0.heartRate = buckets(75, from: 0, to: 70) }
        XCTAssertEqual(StressEngine.mismatch(result, feltMood: 4), .bodyStressedFeltFine)
        XCTAssertNil(StressEngine.mismatch(result, feltMood: 3))
    }

    func test_mismatch_calmDayButFeltBad_isFeltStressed() {
        let result = day(minutes: 60) { $0.heartRate = buckets(60, from: 0, to: 60) }
        XCTAssertEqual(StressEngine.mismatch(result, feltMood: 2), .feltStressedBodyCalm)
        XCTAssertNil(StressEngine.mismatch(result, feltMood: nil))
    }

    @MainActor
    func test_demo_hasAStretchOfHigh_soScreenshotsShowTheTodayLine() {
        let demo = StressEngine.demo(now: Date(timeIntervalSince1970: 1_797_300_000))
        XCTAssertGreaterThanOrEqual(demo.minutes[.high] ?? 0, HeroMetricTrio.highMinutesWorthShowing)
        XCTAssertNotNil(HeroMetricTrio.stressText(demo))
    }

    @MainActor
    func test_todayLine_calmDayWithoutHigh_isHidden() {
        let result = day(minutes: 60) { $0.heartRate = buckets(60, from: 0, to: 60) }
        XCTAssertNil(HeroMetricTrio.stressText(result))
    }

    func test_explanations_bigMeal_leavesTheNext90MinutesUnscored() {
        let explained = StressEngine.explanations(
            meals: [(date: at(minutes: 30), calories: 800), (date: wake, calories: 200)],
            alcohol: []
        )
        XCTAssertEqual(explained.count, 1)
        let result = day(minutes: 180) {
            $0.heartRate = buckets(75, from: 0, to: 180)
            $0.explained = explained
        }
        XCTAssertEqual(result.slots.filter { $0.state == .explained(.meal) }.count, 18)
        XCTAssertEqual(result.explainedCauses, [.meal])
        XCTAssertTrue(result.slots.contains { $0.level != nil })
    }

    func test_explanations_twoDrinks_reachIntoTheNextMorning() {
        let evening = wake.addingTimeInterval(-10 * 3600)
        let one = StressEngine.explanations(meals: [], alcohol: [AlcoholEngine.Dose(date: evening, grams: 12)])
        let two = StressEngine.explanations(meals: [], alcohol: [
            AlcoholEngine.Dose(date: evening, grams: 12),
            AlcoholEngine.Dose(date: evening.addingTimeInterval(1800), grams: 12),
        ])
        XCTAssertFalse(one[0].interval.contains(wake))
        XCTAssertTrue(two[0].interval.contains(wake))
        XCTAssertEqual(two[0].cause, .alcohol)
    }

    func test_heatExplanations_saunaOrHotWorkout_coverTheHourAfter() {
        let sauna = StressEngine.HeatCandidate(
            interval: DateInterval(start: at(minutes: 60), end: at(minutes: 80)),
            names: ["Sauna Timer"], celsius: nil
        )
        let hotRun = StressEngine.HeatCandidate(
            interval: DateInterval(start: at(minutes: 120), end: at(minutes: 150)),
            names: ["Apple Watch"], celsius: 31
        )
        let coolRun = StressEngine.HeatCandidate(
            interval: DateInterval(start: at(minutes: 200), end: at(minutes: 230)),
            names: ["Apple Watch"], celsius: 12
        )
        let explained = StressEngine.heatExplanations([sauna, hotRun, coolRun])
        XCTAssertEqual(explained.count, 2)
        XCTAssertTrue(explained.allSatisfy { $0.cause == .heat })
        XCTAssertEqual(explained[0].interval.end, at(minutes: 140))
        XCTAssertEqual(explained[1].interval.end, at(minutes: 210))
    }

    func test_heatExplanations_matchSwedishNameIgnoringCase() {
        let bastu = StressEngine.HeatCandidate(
            interval: DateInterval(start: wake, duration: 900), names: ["Kvällsbastu"], celsius: nil
        )
        XCTAssertEqual(StressEngine.heatExplanations([bastu]).count, 1)
    }

    func test_healthExplanations_onlyUseThatDaysDrinksAndHeat() {
        let dayStart = wake
        let dayEnd = wake.addingTimeInterval(86_400)
        let lastWeek = AlcoholEngine.Dose(date: dayStart.addingTimeInterval(-5 * 86_400), grams: 36)
        let lastNight = AlcoholEngine.Dose(date: dayStart.addingTimeInterval(-4 * 3600), grams: 36)
        let oldSauna = StressEngine.HeatCandidate(
            interval: DateInterval(start: dayStart.addingTimeInterval(-3 * 86_400), duration: 900), names: ["Sauna"], celsius: nil
        )
        let explained = StressEngine.healthExplanations(
            heat: [oldSauna], drinks: [lastWeek, lastNight], from: dayStart, to: dayEnd
        )
        XCTAssertEqual(explained.map(\.cause), [.alcohol])
        XCTAssertEqual(explained.first?.interval.start, lastNight.date)
    }

    func test_baseline_scaleIgnoresTheTimeOfDaySwing() {
        // One part of the day sits at 55 and another at 70, each steady:
        // the spread around each block's own normal is zero, so the scale
        // stays at its floor instead of the ~11 bpm the swing would give.
        var mornings: [StressEngine.Bucket] = []
        var afternoons: [StressEngine.Bucket] = []
        for dayIndex in 0..<10 {
            let dayStart = Double(dayIndex * 1440)
            mornings += buckets(55, from: dayStart + 360, to: dayStart + 540)
            afternoons += buckets(70, from: dayStart + 900, to: dayStart + 1080)
        }
        let baseline = StressEngine.baseline(
            heartRate: mornings + afternoons, steps: [], activeEnergy: [], hrv: [],
            workouts: [], sleep: [], calendar: utc
        )
        XCTAssertEqual(baseline?.heartRateScale, StressEngine.minimumHeartRateScale)
    }

    func test_rmssd_steadyAlternatingBeats_isTheSuccessiveDifference() throws {
        // Intervals alternate 800 / 850 ms: every successive difference is 50 ms.
        var time = 0.0
        var beats = [StressEngine.Beat(time: 0, afterGap: false)]
        for index in 0..<20 {
            time += index.isMultiple(of: 2) ? 0.8 : 0.85
            beats.append(StressEngine.Beat(time: time, afterGap: false))
        }
        XCTAssertEqual(try XCTUnwrap(StressEngine.rmssd(beats: beats)), 50, accuracy: 0.001)
    }

    func test_rmssd_tooFewBeats_isNil() {
        let beats = (0..<5).map { StressEngine.Beat(time: Double($0) * 0.8, afterGap: false) }
        XCTAssertNil(StressEngine.rmssd(beats: beats))
    }

    func test_day_singleReadingSlots_moveTheLevelLessThanFullOnes() {
        let full = day(minutes: 30) {
            $0.heartRate = buckets(60, from: 0, to: 15) + buckets(72, from: 15, to: 30)
        }
        let thin = day(minutes: 30) {
            $0.heartRate = buckets(60, from: 0, to: 15) + buckets(72, from: 15, to: 30)
            $0.readingCounts = Dictionary(uniqueKeysWithValues: stride(from: 0.0, to: 30, by: 5).map {
                (StressEngine.key(self.at(minutes: $0)), $0 < 15 ? 3 : 1)
            })
        }
        XCTAssertLessThan(thin.slots.last?.level ?? 0, full.slots.last?.level ?? 0)
        XCTAssertEqual(thin.stillReadings, 12)
        XCTAssertNil(full.stillReadings)
    }

    func test_day_hrvDuringMindfulSession_isLeftOut() {
        let result = day(minutes: 30) {
            $0.heartRate = buckets(60, from: 0, to: 30)
            $0.hrv = [NightlyVitalsEngine.Reading(date: self.at(minutes: 20), value: 120)]
            $0.mindful = [DateInterval(start: self.at(minutes: 15), duration: 600)]
        }
        XCTAssertNil(result.latestHRV)
    }
}
