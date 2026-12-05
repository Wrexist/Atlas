import XCTest
@testable import Peptide

final class TrainingLoadEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    /// Monday 2025-11-03 00:00 UTC, the start of the current week.
    private let thisMonday = Date(timeIntervalSince1970: 1_762_128_000)
    /// Wednesday noon of the current week.
    private var now: Date { thisMonday.addingTimeInterval(2 * 86_400 + 12 * 3600) }

    /// A workout `weeksAgo` weeks before this one, `day` days into its week.
    private func workout(weeksAgo: Int, day: Int = 0, minutes: Double = 60, effort: Double? = 5) -> TrainingLoadEngine.Workout {
        let start = thisMonday.addingTimeInterval(Double(-weeksAgo * 7 + day) * 86_400 + 8 * 3600)
        return TrainingLoadEngine.Workout(start: start, minutes: minutes, effort: effort)
    }

    private func summary(_ workouts: [TrainingLoadEngine.Workout]) throws -> TrainingLoadEngine.Summary {
        try XCTUnwrap(TrainingLoadEngine.summary(workouts: workouts, now: now, calendar: calendar))
    }

    func test_summary_sumsMinutesTimesEffortPerMondayWeek() throws {
        let result = try summary([
            workout(weeksAgo: 1, day: 0, minutes: 60, effort: 5),
            workout(weeksAgo: 1, day: 6, minutes: 30, effort: 8),
            workout(weeksAgo: 3, day: 2, minutes: 45, effort: 4),
        ])

        XCTAssertEqual(result.weeks.count, TrainingLoadEngine.fullWeeks + 1)
        XCTAssertEqual(result.weeks.first?.start, thisMonday.addingTimeInterval(-8 * 7 * 86_400))
        let lastWeek = result.weeks[result.weeks.count - 2]
        XCTAssertEqual(lastWeek.start, thisMonday.addingTimeInterval(-7 * 86_400))
        XCTAssertEqual(lastWeek.load, 540, accuracy: 0.001)
        XCTAssertEqual(lastWeek.minutes, 90, accuracy: 0.001)
        XCTAssertEqual(lastWeek.workouts, 2)
        XCTAssertEqual(result.weeks[result.weeks.count - 4].load, 180, accuracy: 0.001)
    }

    func test_summary_includesCurrentPartialWeekAsLast() throws {
        let result = try summary([workout(weeksAgo: 0, day: 1, minutes: 40, effort: 6)])

        XCTAssertEqual(result.thisWeek?.start, thisMonday)
        XCTAssertEqual(try XCTUnwrap(result.thisWeek?.load), 240, accuracy: 0.001)
    }

    func test_summary_ignoresWorkoutsOutsideTheWindow() throws {
        let result = try summary([
            workout(weeksAgo: 9, minutes: 600),
            workout(weeksAgo: 2, minutes: 10, effort: 1),
        ])

        XCTAssertEqual(result.weeks.reduce(0) { $0 + $1.workouts }, 1)
    }

    func test_usual_oneWeekWithWorkouts_isLearning() throws {
        let result = try summary([workout(weeksAgo: 1), workout(weeksAgo: 0)])

        XCTAssertNil(result.usual)
        XCTAssertEqual(result.trend, .learning)
    }

    func test_usual_meansTheLastFourWeeksWithWorkouts_skippingRestWeeks() throws {
        // Weeks 1, 3, 5 and 6 back count; 2 and 4 were rest weeks; week 7 is a fifth active week, too old.
        let result = try summary([
            workout(weeksAgo: 1, minutes: 60),
            workout(weeksAgo: 3, minutes: 80),
            workout(weeksAgo: 5, minutes: 100),
            workout(weeksAgo: 6, minutes: 120),
            workout(weeksAgo: 7, minutes: 600),
        ])

        XCTAssertEqual(try XCTUnwrap(result.usual), 450, accuracy: 0.001, "(300 + 400 + 500 + 600) / 4")
    }

    func test_usual_recentRestWeeks_stillUseOlderActiveWeeks() throws {
        let result = try summary([
            workout(weeksAgo: 5, minutes: 60),
            workout(weeksAgo: 6, minutes: 60),
        ])

        XCTAssertEqual(try XCTUnwrap(result.usual), 300, accuracy: 0.001)
        XCTAssertNotEqual(result.trend, .learning)
    }

    func test_trend_thisWeekPastHigherThreshold_isHigher() throws {
        // Usual 300; this week 400 > 300 × 1.3.
        let result = try summary(usualWeeks() + [workout(weeksAgo: 0, minutes: 80, effort: 5)])

        XCTAssertEqual(result.trend, .higher)
    }

    func test_trend_thisWeekJustUnderHigherThreshold_isSteady() throws {
        // 385 < 390.
        let result = try summary(usualWeeks() + [workout(weeksAgo: 0, minutes: 77, effort: 5)])

        XCTAssertEqual(result.trend, .steady)
    }

    func test_trend_lastFullWeekUnderLowerThreshold_isLower() throws {
        // Usual (300 + 300 + 300 + 100) / 4 = 250; last week 100 < 175.
        let result = try summary([
            workout(weeksAgo: 4), workout(weeksAgo: 3), workout(weeksAgo: 2),
            workout(weeksAgo: 1, minutes: 20, effort: 5),
        ])

        XCTAssertEqual(result.trend, .lower)
    }

    func test_trend_lastFullWeekNearUsual_isSteady() throws {
        let result = try summary(usualWeeks())

        XCTAssertEqual(result.trend, .steady)
    }

    func test_missingEffort_usesOwnMeanAndIsCounted() throws {
        let result = try summary([
            workout(weeksAgo: 2, minutes: 10, effort: 4),
            workout(weeksAgo: 2, minutes: 10, effort: 8),
            workout(weeksAgo: 1, minutes: 30, effort: nil),
        ])

        XCTAssertEqual(result.estimatedEfforts, 1)
        XCTAssertFalse(result.noRatedEfforts)
        XCTAssertEqual(result.weeks[result.weeks.count - 2].load, 180, accuracy: 0.001, "30 min at the mean effort of 6")
    }

    func test_missingEffort_noRatedWorkouts_usesFallback() throws {
        let result = try summary([workout(weeksAgo: 1, minutes: 30, effort: nil)])

        XCTAssertEqual(result.estimatedEfforts, 1)
        XCTAssertTrue(result.noRatedEfforts)
        XCTAssertEqual(result.weeks[result.weeks.count - 2].load, 30 * TrainingLoadEngine.fallbackEffort, accuracy: 0.001)
    }

    func test_summary_noWorkouts_isNil() {
        XCTAssertNil(TrainingLoadEngine.summary(workouts: [], now: now, calendar: calendar))
    }

    /// Four full weeks of one 60 min session at effort 5: a usual week of 300.
    private func usualWeeks() -> [TrainingLoadEngine.Workout] {
        (1...4).map { workout(weeksAgo: $0) }
    }
}
