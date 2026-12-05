import XCTest
@testable import Peptide

final class RecoveryDriversEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Wednesday 2025-11-05 12:00 UTC.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2025, month: 11, day: 5, hour: 12))!
    }

    /// Start of the day `daysAgo` days before today: a night's key.
    private func day(_ daysAgo: Int) -> Date {
        calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now))!
    }

    /// The newest `with` nights at `withHRV` and exposed, then `without`
    /// nights at `withoutHRV` and not.
    private func split(
        with: Int, withHRV: Double,
        without: Int, withoutHRV: Double
    ) -> (hrv: [Date: Double], exposure: [Date: Bool]) {
        var hrv: [Date: Double] = [:]
        var exposure: [Date: Bool] = [:]
        for index in 0..<(with + without) {
            let key = day(index)
            let exposed = index < with
            hrv[key] = exposed ? withHRV : withoutHRV
            exposure[key] = exposed
        }
        return (hrv, exposure)
    }

    private func result(
        hrv: [Date: Double], exposures: [RecoveryDriversEngine.Factor: [Date: Bool]]
    ) -> RecoveryDriversEngine.Result? {
        RecoveryDriversEngine.result(hrv: hrv, exposures: exposures, now: now, calendar: calendar)
    }

    // MARK: - Result

    func test_noHRV_returnsNil() {
        XCTAssertNil(result(hrv: [:], exposures: [.lateMeal: [day(1): true]]))
    }

    func test_tooFewNightsOnOneSide_isLearningWithClosestCount() {
        let data = split(with: 5, withHRV: 40, without: 20, withoutHRV: 50)

        XCTAssertEqual(result(hrv: data.hrv, exposures: [.lateMeal: data.exposure]),
                       .learning(nights: 5, needed: RecoveryDriversEngine.minimumNights))
    }

    func test_effectBelowFivePercent_isDropped() {
        // 48 vs 50 ms against a 50 ms median: 4%.
        let data = split(with: 8, withHRV: 48, without: 12, withoutHRV: 50)

        XCTAssertEqual(result(hrv: data.hrv, exposures: [.lateMeal: data.exposure]),
                       .noClearPattern(baseline: 50, compared: [.lateMeal]))
    }

    func test_oneFactorComparedOneLearning_noClearPatternNamesOnlyTheCompared() {
        let compared = split(with: 8, withHRV: 49, without: 12, withoutHRV: 50)
        let learning = split(with: 3, withHRV: 30, without: 12, withoutHRV: 50)

        XCTAssertEqual(result(hrv: compared.hrv, exposures: [.lateMeal: compared.exposure, .shortSleep: learning.exposure]),
                       .noClearPattern(baseline: 50, compared: [.lateMeal]))
    }

    func test_lowerHRVWithFactor_isNegativeEffect() {
        let data = split(with: 8, withHRV: 40, without: 12, withoutHRV: 50)

        guard case .patterns(let effects, let baseline)? = result(hrv: data.hrv, exposures: [.lateMeal: data.exposure]) else {
            return XCTFail("Expected a pattern")
        }
        XCTAssertEqual(baseline, 50)
        XCTAssertEqual(effects.count, 1)
        XCTAssertEqual(effects[0].factor, .lateMeal)
        XCTAssertEqual(effects[0].deltaMs, -10, accuracy: 0.001)
        XCTAssertEqual(effects[0].percent, -20, accuracy: 0.001)
        XCTAssertEqual(effects[0].withNights, 8)
        XCTAssertEqual(effects[0].withoutNights, 12)
    }

    func test_higherHRVWithFactor_isPositiveEffect() {
        let data = split(with: 8, withHRV: 56, without: 12, withoutHRV: 50)

        guard case .patterns(let effects, _)? = result(hrv: data.hrv, exposures: [.lateMeal: data.exposure]) else {
            return XCTFail("Expected a pattern")
        }
        XCTAssertGreaterThan(effects[0].percent, 0)
    }

    func test_severalFactors_sortedByAbsoluteSizeAtMostThree() {
        // One HRV map; each factor exposes a different block of 8 nights.
        var hrv: [Date: Double] = [:]
        for index in 0..<40 { hrv[day(index)] = 50 }
        // Nights 0–7 at 30, 8–15 at 44, 16–23 at 60.
        for index in 0..<8 { hrv[day(index)] = 30 }
        for index in 8..<16 { hrv[day(index)] = 44 }
        for index in 16..<24 { hrv[day(index)] = 60 }
        func exposure(_ range: Range<Int>) -> [Date: Bool] {
            Dictionary(uniqueKeysWithValues: (0..<40).map { (day($0), range.contains($0)) })
        }
        let exposures: [RecoveryDriversEngine.Factor: [Date: Bool]] = [
            .hardTraining: exposure(8..<16),
            .lateMeal: exposure(0..<8),
            .shortSleep: exposure(16..<24),
        ]

        guard case .patterns(let effects, _)? = result(hrv: hrv, exposures: exposures) else {
            return XCTFail("Expected patterns")
        }
        XCTAssertEqual(effects.map(\.factor), [.lateMeal, .shortSleep, .hardTraining])
        let sizes = effects.map { abs($0.percent) }
        XCTAssertEqual(sizes, sizes.sorted(by: >))
        XCTAssertLessThanOrEqual(effects.count, RecoveryDriversEngine.maxEffects)
    }

    func test_oneOutlierNight_doesNotFlipTheMedian() {
        // Late-meal nights sit at 40 ms but one reads 400: a mean would
        // put them above the 50 ms nights.
        var data = split(with: 9, withHRV: 40, without: 12, withoutHRV: 50)
        data.hrv[day(0)] = 400

        guard case .patterns(let effects, _)? = result(hrv: data.hrv, exposures: [.lateMeal: data.exposure]) else {
            return XCTFail("Expected a pattern")
        }
        XCTAssertLessThan(effects[0].percent, 0)
    }

    func test_nightsOutsideSixtyNightWindow_areIgnored() {
        var data = split(with: 8, withHRV: 40, without: 12, withoutHRV: 50)
        for index in 61..<80 {
            data.hrv[day(index)] = 40
            data.exposure[day(index)] = false
        }

        guard case .patterns(let effects, _)? = result(hrv: data.hrv, exposures: [.lateMeal: data.exposure]) else {
            return XCTFail("Expected a pattern")
        }
        XCTAssertEqual(effects[0].withoutNights, 12)
    }

    // MARK: - Exposures

    func test_hardTraining_topThirdIsWithAndRestDaysAreWithout() {
        // Workouts on days 9, 8, 7 (light, middle, hard); days 6 and 5 rest.
        func workout(_ daysAgo: Int, minutes: Double) -> TrainingLoadEngine.Workout {
            .init(start: day(daysAgo).addingTimeInterval(18 * 3600), minutes: minutes, effort: 5)
        }
        let workouts = [workout(9, minutes: 20), workout(8, minutes: 40), workout(7, minutes: 90)]
        let wakeDays = (4...8).map { day($0) }

        let nights = RecoveryDriversEngine.hardTrainingNights(workouts: workouts, wakeDays: wakeDays, calendar: calendar)

        XCTAssertEqual(nights[day(6)], true, "The night after the hardest day")
        XCTAssertNil(nights[day(7)], "The night after a middle day is left out")
        XCTAssertNil(nights[day(8)], "The night after a light day is left out")
        XCTAssertEqual(nights[day(5)], false, "The night after a rest day")
        XCTAssertEqual(nights[day(4)], false)
    }

    func test_hardTraining_noWorkouts_isEmpty() {
        XCTAssertTrue(RecoveryDriversEngine.hardTrainingNights(workouts: [], wakeDays: [day(1)], calendar: calendar).isEmpty)
    }

    func test_shortSleep_isFortyFiveMinutesUnderMedian() {
        func night(_ daysAgo: Int, hours: Double) -> SleepScoreEngine.Night {
            let end = day(daysAgo).addingTimeInterval(7 * 3600)
            return .init(start: end.addingTimeInterval(-hours * 3600), end: end,
                         deep: 0, core: hours * 3600, rem: 0, unspecified: 0, awake: 0)
        }
        let nights = [night(1, hours: 7), night(2, hours: 7), night(3, hours: 6.5), night(4, hours: 5.5)]

        let short = RecoveryDriversEngine.shortSleepNights(nights: nights, calendar: calendar)

        XCTAssertEqual(short[day(4)], true)
        XCTAssertEqual(short[day(3)], false, "30 min under the 6 h 45 median is not short")
        XCTAssertEqual(short[day(1)], false)
    }
}
