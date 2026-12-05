import XCTest
@testable import Peptide

final class DiveEngineTests: XCTestCase {

    /// 2025-10-10 00:00 UTC.
    private let start = Date(timeIntervalSince1970: 1_760_054_400)

    private func points(_ meters: [Double]) -> [DiveEngine.Point] {
        meters.enumerated().map { DiveEngine.Point(date: start.addingTimeInterval(Double($0.offset) * 60), meters: $0.element) }
    }

    func test_profile_readsDeepestAndAverageBelowTheSurface() throws {
        let profile = try XCTUnwrap(DiveEngine.profile(depths: points([0, 0.2, 6, 12, 18, 12, 0.1]), waterTemperatures: [14, 12.5, 13]))

        XCTAssertEqual(profile.maxDepth, 18)
        XCTAssertEqual(profile.averageDepth, 13, accuracy: 0.001)   // minute spans at 9, 15 and 15 m
        XCTAssertEqual(profile.timeUnderwater, 180)   // minutes 2 to 5
        XCTAssertEqual(profile.coldestWater, 12.5)
        XCTAssertEqual(profile.points.count, 7)
    }

    func test_profile_onlySurfaceReadings_isNil() {
        XCTAssertNil(DiveEngine.profile(depths: points([0, 0.3, 0.1]), waterTemperatures: [15]))
    }

    func test_timeUnderwater_surfaceInterval_doesntCount() {
        XCTAssertEqual(DiveEngine.timeUnderwater(points([5, 5, 0, 0, 5, 5])), 120)
    }

    func test_timeUnderwater_sparseReadingsAtDepth_stillCount() {
        let minutes: [Double] = [0, 5, 30, 35]
        let readings = minutes.map { DiveEngine.Point(date: start.addingTimeInterval($0 * 60), meters: $0 == 0 ? 0 : 12) }

        XCTAssertEqual(DiveEngine.timeUnderwater(readings), 30 * 60)
    }

    func test_averageDepth_weighsALongThinBottomByItsTime() throws {
        // Dense descent to 20 m, then one reading 30 minutes later still at 20 m.
        let dense = points([2, 4, 6, 8, 10, 12, 14, 16, 18, 20])
        let bottom = DiveEngine.Point(date: start.addingTimeInterval(39 * 60), meters: 20)

        let average = try XCTUnwrap(DiveEngine.averageDepth(dense + [bottom]))

        XCTAssertGreaterThan(average, 17)   // per-sample mean would be about 12.7
    }

    func test_thinned_keepsTheDeepestPoint() {
        var meters = Array(repeating: 5.0, count: 1_000)
        meters[501] = 31
        let thinned = DiveEngine.thinned(points(meters))

        XCTAssertLessThanOrEqual(thinned.count, DiveEngine.maxChartPoints + 1)
        XCTAssertEqual(thinned.map(\.meters).max(), 31)
        XCTAssertEqual(thinned.map(\.date), thinned.map(\.date).sorted())
    }

    func test_labels_followTheUnit() {
        XCTAssertEqual(DiveEngine.depthLabel(18, unit: .imperial), "59 ft")
        XCTAssertEqual(DiveEngine.temperatureLabel(10, unit: .imperial), "50 °F")
    }
}
