import XCTest
@testable import Peptide

final class WeeklyBodyEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    /// Monday 2025-11-03 00:00 UTC.
    private var weekStart: Date {
        calendar.date(from: DateComponents(year: 2025, month: 11, day: 3))!
    }

    /// A wake-up day key, `offset` days from the week's Monday (negative = earlier).
    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: weekStart)!
    }

    /// A night that ends at 07:00 on day `offset` after `hours` asleep.
    private func night(_ offset: Int, hours: Double) -> SleepScoreEngine.Night {
        let end = day(offset).addingTimeInterval(7 * 3600)
        return SleepScoreEngine.Night(
            start: end.addingTimeInterval(-hours * 3600),
            end: end,
            deep: 0, core: hours * 3600, rem: 0, unspecified: 0,
            awake: 0
        )
    }

    /// `thisWeek` nights at `thisHours` and `lastWeek` nights before them at `lastHours`.
    private func nights(thisWeek: Int = 5, thisHours: Double, lastWeek: Int = 5, lastHours: Double) -> [SleepScoreEngine.Night] {
        (0..<thisWeek).map { night($0, hours: thisHours) } + (0..<lastWeek).map { night(-($0 + 1), hours: lastHours) }
    }

    /// `thisWeek` days at `value` and 20 baseline days before the week at `normal`.
    private func vitals(value: Double, normal: Double, thisWeek: Int = 5) -> [Date: Double] {
        var series: [Date: Double] = [:]
        for offset in 0..<thisWeek { series[day(offset)] = value }
        for offset in 1...20 { series[day(-offset)] = normal }
        return series
    }

    /// Usual week 950; `thisWeek` is the recap week.
    private func load(trend: TrainingLoadEngine.Trend = .steady, thisWeek: Double = 1_000, lastWeek: Double = 900) -> TrainingLoadEngine.Summary {
        TrainingLoadEngine.Summary(
            weeks: [
                .init(start: day(-7), load: lastWeek, minutes: 120, workouts: 3),
                .init(start: day(0), load: thisWeek, minutes: 150, workouts: 3),
            ],
            usual: 950,
            trend: trend,
            estimatedEfforts: 0
        )
    }

    private let pattern = RecoveryDriversEngine.Result.patterns([
        .init(factor: .lateMeal, deltaMs: -5, percent: -11, withNights: 12, withoutNights: 30),
        .init(factor: .shortSleep, deltaMs: 3, percent: 7, withNights: 9, withoutNights: 40),
    ], baseline: 46)

    private func facts(_ inputs: WeeklyBodyEngine.Inputs) -> [WeeklyBodyEngine.Fact] {
        WeeklyBodyEngine.facts(inputs, weekStart: weekStart, calendar: calendar)
    }

    private func fact(_ kind: WeeklyBodyEngine.Fact.Kind, in inputs: WeeklyBodyEngine.Inputs) -> WeeklyBodyEngine.Fact? {
        facts(inputs).first { $0.kind == kind }
    }

    // MARK: - Only with data

    func test_noData_returnsNoFacts() {
        XCTAssertEqual(facts(.init()), [])
    }

    func test_sleepOnly_returnsOnlySleep() {
        let result = facts(.init(nights: nights(thisHours: 7.5, lastHours: 7)))
        XCTAssertEqual(result.map(\.kind), [.sleep])
    }

    func test_sleepWithoutPreviousWeek_isLeftOut() {
        XCTAssertNil(fact(.sleep, in: .init(nights: nights(thisHours: 7.5, lastWeek: 0, lastHours: 7))))
    }

    func test_sleepWithTooFewNightsThisWeek_isLeftOut() {
        let inputs = WeeklyBodyEngine.Inputs(nights: nights(thisWeek: 2, thisHours: 7.5, lastHours: 7))
        XCTAssertNil(fact(.sleep, in: inputs))
    }

    func test_hrvWithoutBaseline_isLeftOut() {
        var series: [Date: Double] = [:]
        for offset in 0..<5 { series[day(offset)] = 60 }
        XCTAssertNil(fact(.hrv, in: .init(hrv: series)))
    }

    func test_trainingLoadStillLearning_isLeftOut() {
        XCTAssertNil(fact(.trainingLoad, in: .init(trainingLoad: load(trend: .learning))))
    }

    func test_recoveryPatternWithoutFinding_isLeftOut() {
        XCTAssertNil(fact(.recoveryPattern, in: .init(recoveryPatterns: .noClearPattern(baseline: 46, compared: [.lateMeal]))))
        XCTAssertNil(fact(.recoveryPattern, in: .init(recoveryPatterns: .learning(nights: 3, needed: 8))))
    }

    func test_recoveryPatternFound_usesTheLargestEffect() {
        let found = fact(.recoveryPattern, in: .init(recoveryPatterns: pattern))
        XCTAssertEqual(found?.factor, .lateMeal)
        XCTAssertEqual(found?.value, -11)
        XCTAssertEqual(found?.direction, .down)
    }

    // MARK: - Steady under threshold

    func test_sleepChangeUnderFifteenMinutes_isSteady() {
        let sleep = fact(.sleep, in: .init(nights: nights(thisHours: 7.2, lastHours: 7)))
        XCTAssertEqual(sleep?.direction, .steady)
        XCTAssertEqual(sleep?.value ?? 0, 7.2 * 3600, accuracy: 0.001)
        XCTAssertEqual(sleep?.reference ?? 0, 7 * 3600, accuracy: 0.001)
    }

    func test_hrvChangeUnderFivePercent_isSteady() {
        XCTAssertEqual(fact(.hrv, in: .init(hrv: vitals(value: 52, normal: 50))).map(\.direction), .steady)
    }

    func test_restingHeartRateChangeUnderTwoBpm_isSteady() {
        let resting = fact(.restingHeartRate, in: .init(restingHeartRate: vitals(value: 59, normal: 60)))
        XCTAssertEqual(resting?.direction, .steady)
    }

    func test_trainingLoadSteadyTrend_isSteady() {
        XCTAssertEqual(fact(.trainingLoad, in: .init(trainingLoad: load(trend: .steady))).map(\.direction), .steady)
    }

    // MARK: - Direction signs

    func test_moreSleepThanLastWeek_isUp() {
        XCTAssertEqual(fact(.sleep, in: .init(nights: nights(thisHours: 7.5, lastHours: 7))).map(\.direction), .up)
    }

    func test_lessSleepThanLastWeek_isDown() {
        XCTAssertEqual(fact(.sleep, in: .init(nights: nights(thisHours: 6.5, lastHours: 7))).map(\.direction), .down)
    }

    func test_hrvAboveNormal_isUpWithNormalAsReference() {
        let hrv = fact(.hrv, in: .init(hrv: vitals(value: 60, normal: 50)))
        XCTAssertEqual(hrv?.direction, .up)
        XCTAssertEqual(hrv?.value, 60)
        XCTAssertEqual(hrv?.reference, 50)
    }

    func test_hrvBelowNormal_isDown() {
        XCTAssertEqual(fact(.hrv, in: .init(hrv: vitals(value: 44, normal: 50))).map(\.direction), .down)
    }

    func test_restingHeartRateAboveNormal_isUp() {
        XCTAssertEqual(fact(.restingHeartRate, in: .init(restingHeartRate: vitals(value: 63, normal: 60))).map(\.direction), .up)
    }

    func test_restingHeartRateBelowNormal_isDown() {
        XCTAssertEqual(fact(.restingHeartRate, in: .init(restingHeartRate: vitals(value: 57, normal: 60))).map(\.direction), .down)
    }

    func test_trainingLoadHigherTrend_isUpWithThisWeeksLoad() {
        let training = fact(.trainingLoad, in: .init(trainingLoad: load(trend: .higher, thisWeek: 1_400)))
        XCTAssertEqual(training?.direction, .up)
        XCTAssertEqual(training?.value, 1_400)
        XCTAssertEqual(training?.reference, 950)
    }

    func test_trainingLoadLightRecapWeekThatEnded_isDownWithItsOwnLoad() {
        // The card's trend judges the week before; the recap judges its own week.
        let training = fact(.trainingLoad, in: .init(trainingLoad: load(trend: .steady, thisWeek: 500, lastWeek: 1_000), weekIsOver: true))
        XCTAssertEqual(training?.direction, .down)
        XCTAssertEqual(training?.value, 500)
    }

    func test_trainingLoadLightWeekStillRunning_isSteady() {
        let training = fact(.trainingLoad, in: .init(trainingLoad: load(thisWeek: 500)))
        XCTAssertEqual(training?.direction, .steady)
    }

    func test_trainingLoadNormalRecapWeekAfterALightOne_isSteady() {
        let training = fact(.trainingLoad, in: .init(trainingLoad: load(trend: .lower, thisWeek: 1_000, lastWeek: 400), weekIsOver: true))
        XCTAssertEqual(training?.direction, .steady)
        XCTAssertEqual(training?.value, 1_000)
    }

    func test_trainingLoadWithoutTheRecapWeek_isLeftOut() {
        let summary = TrainingLoadEngine.Summary(
            weeks: [.init(start: day(-7), load: 900, minutes: 120, workouts: 3)],
            usual: 950, trend: .steady, estimatedEfforts: 0
        )
        XCTAssertNil(fact(.trainingLoad, in: .init(trainingLoad: summary)))
    }

    func test_recoveryPatternHigherHRV_isUp() {
        let higher = RecoveryDriversEngine.Result.patterns([
            .init(factor: .hardTraining, deltaMs: 4, percent: 8, withNights: 10, withoutNights: 20),
        ], baseline: 50)
        XCTAssertEqual(fact(.recoveryPattern, in: .init(recoveryPatterns: higher)).map(\.direction), .up)
    }

    // MARK: - Stress

    private func stressDays(this: Int, before: Int, count: Int = 5) -> [StressTrendEngine.DaySummary] {
        (0..<count).map { StressTrendEngine.DaySummary(date: day($0), average: this, highMinutes: 0) }
            + (0..<count).map { StressTrendEngine.DaySummary(date: day(-($0 + 1)), average: before, highMinutes: 0) }
    }

    func test_stressHigherThanTheWeekBefore_isUp() {
        let stress = fact(.stress, in: .init(stressDays: stressDays(this: 50, before: 40)))
        XCTAssertEqual(stress?.direction, .up)
        XCTAssertEqual(stress?.value, 50)
        XCTAssertEqual(stress?.reference, 40)
    }

    func test_stressWithinFivePoints_isSteady() {
        XCTAssertEqual(fact(.stress, in: .init(stressDays: stressDays(this: 44, before: 41)))?.direction, .steady)
    }

    func test_stressWithTwoDaysThisWeek_isLeftOut() {
        XCTAssertNil(fact(.stress, in: .init(stressDays: stressDays(this: 50, before: 40, count: 2))))
    }

    func test_allSixKinds_dropsRestingHeartRateThenStress() {
        let inputs = WeeklyBodyEngine.Inputs(
            nights: nights(thisHours: 7.5, lastHours: 7),
            hrv: vitals(value: 60, normal: 50),
            restingHeartRate: vitals(value: 57, normal: 60),
            trainingLoad: load(trend: .steady),
            recoveryPatterns: pattern,
            stressDays: stressDays(this: 50, before: 40)
        )
        XCTAssertEqual(facts(inputs).map(\.kind), [.sleep, .hrv, .trainingLoad, .recoveryPattern])
    }

    // MARK: - Max four

    func test_allFiveKinds_returnsFourWithoutRestingHeartRate() {
        let inputs = WeeklyBodyEngine.Inputs(
            nights: nights(thisHours: 7.5, lastHours: 7),
            hrv: vitals(value: 60, normal: 50),
            restingHeartRate: vitals(value: 57, normal: 60),
            trainingLoad: load(trend: .steady),
            recoveryPatterns: pattern
        )
        XCTAssertEqual(facts(inputs).map(\.kind), [.sleep, .hrv, .trainingLoad, .recoveryPattern])
    }

    func test_restingHeartRateWithoutHRV_keepsItsSlot() {
        let inputs = WeeklyBodyEngine.Inputs(
            nights: nights(thisHours: 7.5, lastHours: 7),
            restingHeartRate: vitals(value: 57, normal: 60),
            trainingLoad: load(trend: .steady),
            recoveryPatterns: pattern
        )
        XCTAssertEqual(facts(inputs).map(\.kind), [.sleep, .restingHeartRate, .trainingLoad, .recoveryPattern])
    }

    func test_daysOutsideTheWeekAndBaseline_areIgnored() {
        var series = vitals(value: 50, normal: 50)
        series[day(7)] = 90
        series[day(8)] = 90
        series[day(9)] = 90
        XCTAssertEqual(fact(.hrv, in: .init(hrv: series)).map(\.direction), .steady)
    }
}
