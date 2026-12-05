import XCTest
@testable import Peptide

final class HeartRateZoneEngineTests: XCTestCase {

    private let start: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: 2025, month: 10, day: 10, hour: 7))!
    }()

    /// Readings every `step` seconds from the start.
    private func samples(_ bpms: [Double], step: TimeInterval = 10) -> [HeartRateZoneEngine.Sample] {
        bpms.enumerated().map { HeartRateZoneEngine.Sample(date: start.addingTimeInterval(Double($0.offset) * step), bpm: $0.element) }
    }

    private func seconds(_ summary: HeartRateZoneEngine.Summary, zone: Int) -> TimeInterval {
        summary.zones[zone - 1].seconds
    }

    func test_readingExactlyOnABound_goesToTheZoneAbove() {
        XCTAssertEqual(HeartRateZoneEngine.zoneIndex(bpm: 120, maxHeartRate: 200), 1)   // 60% → Z2
        XCTAssertEqual(HeartRateZoneEngine.zoneIndex(bpm: 119.9, maxHeartRate: 200), 0)
        XCTAssertEqual(HeartRateZoneEngine.zoneIndex(bpm: 140, maxHeartRate: 200), 2)   // 70% → Z3
        XCTAssertEqual(HeartRateZoneEngine.zoneIndex(bpm: 180, maxHeartRate: 200), 4)   // 90% → Z5
    }

    func test_tenReadingsAtSixtyPercent_allCountInZoneTwo() throws {
        let readings = samples(Array(repeating: 120, count: 10))
        let end = start.addingTimeInterval(100)

        let summary = try XCTUnwrap(HeartRateZoneEngine.summary(samples: readings, start: start, end: end, maxHeartRate: 200))

        XCTAssertEqual(seconds(summary, zone: 2), 100)
        XCTAssertEqual(summary.totalCounted, 100)
        XCTAssertEqual(summary.zones.map(\.lowerBPM), [100, 120, 140, 160, 180])
        XCTAssertEqual(summary.zones.map(\.upperBPM), [120, 140, 160, 180, nil])
    }

    func test_gapLongerThanMaxGap_isCreditedOnlyUpToTheCap() throws {
        // Nine readings 10 s apart, then a 10-minute gap before the tenth.
        var readings = samples(Array(repeating: 150, count: 9))
        readings.append(HeartRateZoneEngine.Sample(date: start.addingTimeInterval(80 + 600), bpm: 150))
        let end = start.addingTimeInterval(80 + 600 + 10)

        let summary = try XCTUnwrap(HeartRateZoneEngine.summary(samples: readings, start: start, end: end, maxHeartRate: 200))

        // 8 × 10 s, the gap capped at 60 s, the last reading's 10 s to the end.
        XCTAssertEqual(seconds(summary, zone: 3), 80 + HeartRateZoneEngine.maxGap + 10)
    }

    func test_lastReading_ownsTheTimeToTheWorkoutEnd() throws {
        let readings = samples(Array(repeating: 110, count: 9) + [170])
        let end = start.addingTimeInterval(90 + 30)

        let summary = try XCTUnwrap(HeartRateZoneEngine.summary(samples: readings, start: start, end: end, maxHeartRate: 200))

        XCTAssertEqual(seconds(summary, zone: 1), 90)
        XCTAssertEqual(seconds(summary, zone: 4), 30)
        XCTAssertEqual(summary.maxBPM, 170)
        XCTAssertEqual(summary.averageBPM, 116)
    }

    func test_readingsUnderHalfOfMax_countInNoZone() throws {
        let readings = samples(Array(repeating: 80, count: 6) + Array(repeating: 130, count: 4))
        let end = start.addingTimeInterval(100)

        let summary = try XCTUnwrap(HeartRateZoneEngine.summary(samples: readings, start: start, end: end, maxHeartRate: 200))

        XCTAssertEqual(summary.totalCounted, 40)
        XCTAssertEqual(seconds(summary, zone: 2), 40)
        XCTAssertEqual(summary.share(of: summary.zones[1]), 1)
    }

    func test_onlyReadingsUnderHalfOfMax_isNil() {
        let readings = samples(Array(repeating: 70, count: 20))

        XCTAssertNil(HeartRateZoneEngine.summary(samples: readings, start: start, end: start.addingTimeInterval(200), maxHeartRate: 200))
    }

    func test_fewerThanTenReadings_isNil() {
        let readings = samples(Array(repeating: 150, count: 9))

        XCTAssertNil(HeartRateZoneEngine.summary(samples: readings, start: start, end: start.addingTimeInterval(90), maxHeartRate: 200))
    }

    func test_readingsOutsideTheWorkout_areLeftOut() {
        // Ten readings, but two fall before the workout starts.
        let readings = samples(Array(repeating: 150, count: 10))
        let lateStart = start.addingTimeInterval(20)

        XCTAssertNil(HeartRateZoneEngine.summary(samples: readings, start: lateStart, end: start.addingTimeInterval(100), maxHeartRate: 200))
    }

    func test_tanakaEstimate_usesAge() {
        XCTAssertEqual(HeartRateZoneEngine.estimatedMaxHeartRate(age: 40), 180)   // 208 − 28
        XCTAssertEqual(HeartRateZoneEngine.estimatedMaxHeartRate(age: 25), 191)   // 208 − 17.5, rounded
    }

    func test_tanakaEstimate_withoutAge_fallsBackTo190() {
        XCTAssertEqual(HeartRateZoneEngine.estimatedMaxHeartRate(age: nil), 190)
        XCTAssertEqual(HeartRateZoneEngine.estimatedMaxHeartRate(age: 0), 190)
    }
}
