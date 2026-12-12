import XCTest
@testable import Peptide

final class IllnessWatchEngineTests: XCTestCase {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2025-10-10 00:00 UTC.
    private let dayZero = Date(timeIntervalSince1970: 1_760_054_400)

    private func day(_ index: Int) -> Date {
        dayZero.addingTimeInterval(Double(index) * 86_400)
    }

    private func vital(_ metric: NightlyVitalsEngine.Metric, _ value: Double, median: Double?) -> NightlyVitalsEngine.Vital {
        NightlyVitalsEngine.Vital(metric: metric, value: value, range: nil, median: median, status: .typical)
    }

    // MARK: - signals

    func test_risesAtTheirThresholds_allCount() {
        let signals = IllnessWatchEngine.signals([
            vital(.restingHeartRate, 57, median: 52),
            vital(.wristTemperature, 0.5, median: 0),
            vital(.respiratoryRate, 15.5, median: 14),
        ])

        XCTAssertEqual(signals, [.restingHeartRate, .wristTemperature, .respiratoryRate])
    }

    func test_risesJustUnderThresholds_noneCount() {
        let signals = IllnessWatchEngine.signals([
            vital(.restingHeartRate, 56.4, median: 52),
            vital(.wristTemperature, 0.4, median: 0),
            vital(.respiratoryRate, 15.4, median: 14),
        ])

        XCTAssertTrue(signals.isEmpty)
    }

    func test_calibratingVital_neverCounts() {
        XCTAssertTrue(IllnessWatchEngine.signals([vital(.restingHeartRate, 70, median: nil)]).isEmpty)
    }

    func test_coolerWristAndLowHRV_neverCount() {
        let signals = IllnessWatchEngine.signals([
            vital(.wristTemperature, -0.8, median: 0),
            vital(.hrv, 20, median: 50),
        ])

        XCTAssertTrue(signals.isEmpty)
    }

    // MARK: - nights

    func test_oneSignalLastNight_isNil() {
        let summary = NightlyVitalsEngine.Summary(night: day(1), isLastNight: true, vitals: [vital(.restingHeartRate, 60, median: 52)])

        XCTAssertNil(IllnessWatchEngine.nights(summary))
    }

    func test_twoSignalsYesterdaysNight_isNil() {
        let summary = NightlyVitalsEngine.Summary(night: day(1), isLastNight: false, vitals: [
            vital(.restingHeartRate, 60, median: 52), vital(.wristTemperature, 0.7, median: 0),
        ])

        XCTAssertNil(IllnessWatchEngine.nights(summary))
    }

    func test_summaryReadsTheNightBeforeAgainstItsOwnBaseline() {
        var resting: [Date: Double] = [:]
        var temperature: [Date: Double] = [:]
        for index in 0..<10 {
            resting[day(index)] = 52
            temperature[day(index)] = 0
        }
        for index in 10...11 {
            resting[day(index)] = 58
            temperature[day(index)] = 0.6
        }
        let summary = NightlyVitalsEngine.summary(
            nightly: [.restingHeartRate: resting, .wristTemperature: temperature],
            now: day(11).addingTimeInterval(8 * 3600),
            calendar: utc
        )

        let nights = IllnessWatchEngine.nights(summary)

        XCTAssertEqual(nights?.lastNight, [.restingHeartRate, .wristTemperature])
        XCTAssertEqual(nights?.nightBefore, [.restingHeartRate, .wristTemperature])
    }

    // MARK: - watch

    func test_twoNightsUp_isTwoNights() {
        let watch = IllnessWatchEngine.watch(
            .init(lastNight: [.respiratoryRate, .restingHeartRate], nightBefore: [.restingHeartRate, .wristTemperature]),
            afterNightShift: false
        )

        XCTAssertEqual(watch, .init(signals: [.restingHeartRate, .respiratoryRate], twoNights: true))
    }

    func test_nightBeforeWithOneSignal_isOneNight() {
        let watch = IllnessWatchEngine.watch(
            .init(lastNight: [.respiratoryRate, .restingHeartRate], nightBefore: [.restingHeartRate]),
            afterNightShift: false
        )

        XCTAssertEqual(watch?.twoNights, false)
    }

    func test_afterNightShiftWithoutTemperature_isNil() {
        XCTAssertNil(IllnessWatchEngine.watch(.init(lastNight: [.respiratoryRate, .restingHeartRate]), afterNightShift: true))
    }
}
