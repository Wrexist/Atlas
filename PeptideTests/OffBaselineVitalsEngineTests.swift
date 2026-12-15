import XCTest
@testable import Peptide

final class OffBaselineVitalsEngineTests: XCTestCase {

    private typealias Vital = NightlyVitalsEngine.Vital

    private func summary(_ vitals: [Vital], lastNight: Bool = true) -> NightlyVitalsEngine.Summary {
        NightlyVitalsEngine.Summary(night: .now, isLastNight: lastNight, vitals: vitals)
    }

    private let typicalHRV = Vital(metric: .hrv, value: 60, range: 46...74, median: 60, status: .typical)
    private let lowHRV = Vital(metric: .hrv, value: 30, range: 46...74, median: 60, status: .low)
    private let highBreathing = Vital(metric: .respiratoryRate, value: 15.94, range: 13.1...15.3, median: 14.2, status: .high, baselineNights: 28)
    private let typicalBreathing = Vital(metric: .respiratoryRate, value: 14.2, range: 13.1...15.3, median: 14.2, status: .typical)
    private let warmWrist = Vital(metric: .wristTemperature, value: 35.9, range: 34.8...35.6, median: 35.2, status: .high, baselineNights: 10)
    private let coolWrist = Vital(metric: .wristTemperature, value: 34.5, range: 34.8...35.6, median: 35.2, status: .low)
    private let lowOxygen = Vital(metric: .oxygenSaturation, value: 91, range: 94...99, median: 96.5, status: .low)

    func test_ordinaryMorning_showsNothingExtra() {
        XCTAssertTrue(OffBaselineVitalsEngine.shown(summary([typicalHRV, typicalBreathing])).isEmpty)
    }

    func test_noSummary_showsNothing() {
        XCTAssertTrue(OffBaselineVitalsEngine.shown(nil).isEmpty)
    }

    func test_highBreathingAndWarmWrist_areShown() {
        let shown = OffBaselineVitalsEngine.shown(summary([typicalHRV, highBreathing, warmWrist]))
        XCTAssertEqual(shown.map(\.metric), [.respiratoryRate, .wristTemperature])
    }

    func test_lowHRV_staysInItsOwnTile() {
        XCTAssertTrue(OffBaselineVitalsEngine.shown(summary([lowHRV])).isEmpty)
    }

    func test_coolWrist_isNotShown() {
        XCTAssertTrue(OffBaselineVitalsEngine.shown(summary([coolWrist])).isEmpty)
    }

    func test_yesterdaysNight_isNotShown() {
        XCTAssertTrue(OffBaselineVitalsEngine.shown(summary([highBreathing], lastNight: false)).isEmpty)
    }

    func test_breathingSample_readsHigher_atShownPrecision() {
        let sample = OffBaselineVitalsEngine.sample(highBreathing)
        XCTAssertEqual(sample?.latest, 15.9)
        XCTAssertEqual(sample?.status, .higher)
        XCTAssertEqual(sample?.direction, .lowerIsBetter)
        XCTAssertEqual(sample?.confidence, .establishedBaseline)
    }

    func test_wristSample_isAShiftFromTheMedian() {
        let sample = OffBaselineVitalsEngine.sample(warmWrist)
        XCTAssertEqual(sample?.latest ?? 0, 0.7, accuracy: 0.0001)
        XCTAssertEqual(sample?.p25 ?? 0, -0.4, accuracy: 0.0001)
        XCTAssertEqual(sample?.p75 ?? 0, 0.4, accuracy: 0.0001)
        XCTAssertEqual(sample?.status, .higher)
        XCTAssertEqual(sample?.confidence, .emergingBaseline)
    }

    func test_lowOxygen_readsLower_andHigherIsBetter() {
        let sample = OffBaselineVitalsEngine.sample(lowOxygen)
        XCTAssertEqual(sample?.status, .lower)
        XCTAssertEqual(sample?.direction, .higherIsBetter)
    }

    func test_calibratingVital_hasNoSample() {
        let calibrating = Vital(metric: .respiratoryRate, value: 16, range: nil, median: nil, status: .calibrating(nights: 3))
        XCTAssertNil(OffBaselineVitalsEngine.sample(calibrating))
    }
}
