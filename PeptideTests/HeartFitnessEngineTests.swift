import XCTest
@testable import Peptide

final class HeartFitnessEngineTests: XCTestCase {

    /// 2025-10-10 00:00 UTC.
    private let dayZero = Date(timeIntervalSince1970: 1_760_054_400)

    private func daily(_ values: [Double]) -> HeartFitnessEngine.Daily {
        values.enumerated().map { (date: dayZero.addingTimeInterval(Double($0.offset) * 86_400), value: $0.element) }
    }

    func test_summary_noData_isNil() {
        XCTAssertNil(HeartFitnessEngine.summary(vo2Max: [], recoveryDrops: [], walkingHeartRate: [], age: 30, sex: .male))
    }

    func test_cardioFitness_latestAndChangeAgainstOldest() throws {
        let fitness = try XCTUnwrap(HeartFitnessEngine.cardioFitness(daily([44, 45.5, 46]), age: nil, sex: .male))

        XCTAssertEqual(fitness.latest, 46)
        XCTAssertEqual(try XCTUnwrap(fitness.change), 2, accuracy: 0.0001)
        XCTAssertEqual(fitness.changeSince, dayZero, "The change is measured from the oldest estimate")
        XCTAssertNil(fitness.betterThan)
    }

    func test_cardioFitness_singleEstimate_hasNoChange() throws {
        let fitness = try XCTUnwrap(HeartFitnessEngine.cardioFitness(daily([44]), age: 30, sex: .male))

        XCTAssertNil(fitness.change)
        XCTAssertNil(fitness.changeSince)
        XCTAssertNotNil(fitness.betterThan)
    }

    func test_recovery_isMedianOfTheLastFiveWorkouts() throws {
        // The first (oldest) drop falls outside the five; one bad cool-down doesn't drag the median.
        let recovery = try XCTUnwrap(HeartFitnessEngine.recovery(daily([5, 22, 25, 8, 24, 23])))

        XCTAssertEqual(recovery.typicalDrop, 23)
        XCTAssertEqual(recovery.workouts, 5)
    }

    func test_walking_recentWeekAgainstTheDaysBefore() throws {
        let values = Array(repeating: 100.0, count: 10) + Array(repeating: 96.0, count: 7)
        let walking = try XCTUnwrap(HeartFitnessEngine.walking(daily(values)))

        XCTAssertEqual(walking.recent, 96, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(walking.change), -4, accuracy: 0.0001)
    }

    func test_walking_onlyRecentDays_hasNoChange() throws {
        let walking = try XCTUnwrap(HeartFitnessEngine.walking(daily([98, 99])))

        XCTAssertNil(walking.change)
    }
}
