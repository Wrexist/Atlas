import XCTest
@testable import Peptide

final class LateMealSleepEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Wednesday 2025-11-05 12:00 UTC.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2025, month: 11, day: 5, hour: 12))!
    }

    /// 23:00 UTC on the evening `daysAgo` days before today.
    private func onset(daysAgo: Int) -> Date {
        let today = calendar.startOfDay(for: now)
        let evening = calendar.date(byAdding: .day, value: -daysAgo, to: today)!
        return calendar.date(byAdding: .hour, value: 23, to: evening)!
    }

    /// A night falling asleep at `onset(daysAgo:)`, `awake` of it spent awake.
    private func night(daysAgo: Int, asleepHours: Double = 7, awakeMinutes: Double = 20) -> SleepScoreEngine.Night {
        let start = onset(daysAgo: daysAgo)
        let asleep = asleepHours * 3600
        let awake = awakeMinutes * 60
        return SleepScoreEngine.Night(
            start: start,
            end: start.addingTimeInterval(asleep + awake),
            deep: 0, core: asleep, rem: 0, unspecified: 0,
            awake: awake
        )
    }

    /// A meal `hoursBefore` hours before that night's onset.
    private func meal(daysAgo: Int, hoursBefore: Double) -> Date {
        onset(daysAgo: daysAgo).addingTimeInterval(-hoursBefore * 3600)
    }

    private func result(_ nights: [SleepScoreEngine.Night], meals: [Date]) -> LateMealSleepEngine.Result? {
        LateMealSleepEngine.result(nights: nights, meals: meals, now: now)
    }

    // MARK: - Classification

    func test_mealExactlyThreeHoursBeforeOnset_countsAsNotLate() {
        let nights = [night(daysAgo: 1), night(daysAgo: 2)]
        let meals = [meal(daysAgo: 1, hoursBefore: 3), meal(daysAgo: 2, hoursBefore: 2.99)]

        XCTAssertEqual(result(nights, meals: meals), .learning(lateNights: 1, otherNights: 1))
    }

    func test_mealAfterOnset_isIgnored() {
        let nights = [night(daysAgo: 1)]
        let meals = [meal(daysAgo: 1, hoursBefore: 5), meal(daysAgo: 1, hoursBefore: -1)]

        XCTAssertEqual(result(nights, meals: meals), .learning(lateNights: 0, otherNights: 1),
                       "The snack after falling asleep must not make the night late")
    }

    func test_nightWithoutMealInWindow_isExcluded() {
        let nights = [night(daysAgo: 1), night(daysAgo: 2), night(daysAgo: 3)]
        let meals = [meal(daysAgo: 1, hoursBefore: 1), meal(daysAgo: 2, hoursBefore: 9)]

        XCTAssertEqual(result(nights, meals: meals), .learning(lateNights: 1, otherNights: 0),
                       "A meal 9 h before onset and no meal at all both leave the night unknown, not early")
    }

    func test_noMealBeforeAnyNight_returnsNil() {
        XCTAssertNil(result([night(daysAgo: 1)], meals: []))
    }

    func test_onsetSkipsOpeningAwakeStretch() {
        let start = onset(daysAgo: 1)
        let night = SleepScoreEngine.Night(
            start: start, end: start.addingTimeInterval(8 * 3600),
            deep: 0, core: 7.5 * 3600, rem: 0, unspecified: 0, awake: 1800,
            awakeSpans: [DateInterval(start: start, duration: 1800)]
        )

        XCTAssertEqual(LateMealSleepEngine.onset(of: night), start.addingTimeInterval(1800))
    }

    // MARK: - Comparison

    func test_fourLateNights_isStillLearning() {
        let late = (1...4).map { night(daysAgo: $0) }
        let other = (5...12).map { night(daysAgo: $0) }
        let meals = (1...4).map { meal(daysAgo: $0, hoursBefore: 1) } + (5...12).map { meal(daysAgo: $0, hoursBefore: 4) }

        XCTAssertEqual(result(late + other, meals: meals), .learning(lateNights: 4, otherNights: 8))
    }

    func test_shorterNightsAfterLateMeals_foundWithNegativeDifference() {
        let late = (1...5).map { night(daysAgo: $0, asleepHours: 6) }
        let other = (6...11).map { night(daysAgo: $0, asleepHours: 7) }
        let meals = (1...5).map { meal(daysAgo: $0, hoursBefore: 2) } + (6...11).map { meal(daysAgo: $0, hoursBefore: 4) }

        guard case .found(let finding)? = result(late + other, meals: meals) else {
            return XCTFail("Expected a finding")
        }
        XCTAssertEqual(finding.metric, .asleep)
        XCTAssertEqual(finding.difference, -3600, accuracy: 0.001)
        XCTAssertEqual(finding.lateNights, 5)
        XCTAssertEqual(finding.otherNights, 6)
    }

    func test_lowerEfficiencyAfterLateMeals_foundAsEfficiency() {
        // Same time asleep, an hour awake after late meals instead of none.
        let late = (1...5).map { night(daysAgo: $0, awakeMinutes: 60) }
        let other = (6...10).map { night(daysAgo: $0, awakeMinutes: 0) }
        let meals = (1...5).map { meal(daysAgo: $0, hoursBefore: 1) } + (6...10).map { meal(daysAgo: $0, hoursBefore: 5) }

        guard case .found(let finding)? = result(late + other, meals: meals) else {
            return XCTFail("Expected a finding")
        }
        XCTAssertEqual(finding.metric, .efficiency)
        XCTAssertEqual(finding.otherMedian, 100, accuracy: 0.001)
        XCTAssertEqual(finding.difference, -12.5, accuracy: 0.001)
    }

    func test_differencesUnderThresholds_noClearDifference() {
        let late = (1...5).map { night(daysAgo: $0, asleepHours: 7, awakeMinutes: 20) }
        let other = (6...10).map { night(daysAgo: $0, asleepHours: 7.2, awakeMinutes: 15) }
        let meals = (1...5).map { meal(daysAgo: $0, hoursBefore: 1) } + (6...10).map { meal(daysAgo: $0, hoursBefore: 5) }

        XCTAssertEqual(result(late + other, meals: meals), .noClearDifference(lateNights: 5, otherNights: 5),
                       "12 min and under 1 point both sit inside the thresholds")
    }

    func test_nightsOlderThanWindow_areLeftOut() {
        let nights = [night(daysAgo: 1), night(daysAgo: 30)]
        let meals = [meal(daysAgo: 1, hoursBefore: 1), meal(daysAgo: 30, hoursBefore: 1)]

        XCTAssertEqual(result(nights, meals: meals), .learning(lateNights: 1, otherNights: 0))
    }
}
