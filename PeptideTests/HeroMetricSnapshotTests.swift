import XCTest
@testable import Peptide

final class HeroMetricSnapshotTests: XCTestCase {

    func test_build_healthNotConnected_leavesBothRingsUnavailableAndAsksToConnect() async {
        let snapshot = await HeroMetricSnapshot.build(healthConnected: false)
        XCTAssertFalse(snapshot.recovery.isAvailable)
        XCTAssertFalse(snapshot.sleep.isAvailable)
        XCTAssertTrue(snapshot.needsHealthConnection)
        XCTAssertFalse(snapshot.awaitsHealthData)
    }

    func test_accessibilityLabel_unavailableRing_saysNoData() {
        XCTAssertEqual(HeroMetricValue.unavailable.accessibilityLabel(for: .sleep), "Sleep, no data")
    }

    func test_percent_clampsAboveTarget() {
        XCTAssertEqual(HeroMetricValue.percent(1.4).displayPercent, 100)
    }
}
