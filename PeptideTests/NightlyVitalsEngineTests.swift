import XCTest
@testable import Peptide

final class NightlyVitalsEngineTests: XCTestCase {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2025-10-10 00:00 UTC.
    private let dayZero = Date(timeIntervalSince1970: 1_760_054_400)

    private func day(_ index: Int, hour: Double = 0) -> Date {
        dayZero.addingTimeInterval(Double(index) * 86_400 + hour * 3600)
    }

    /// One value per wake-up day for `days` days, then `last` on the day after.
    private func series(_ values: [Double], last: Double) -> [Date: Double] {
        var result: [Date: Double] = [:]
        for (index, value) in values.enumerated() { result[day(index)] = value }
        result[day(values.count)] = last
        return result
    }

    // MARK: - vital

    func test_vital_fewerThanAWeekOfNights_isCalibrating() {
        let vital = NightlyVitalsEngine.vital(.restingHeartRate, value: 60, baseline: [50, 51, 52])

        XCTAssertEqual(vital.status, .calibrating(nights: 3))
        XCTAssertNil(vital.range)
    }

    func test_vital_restingHeartRateWellAboveNormal_isHigh() {
        let vital = NightlyVitalsEngine.vital(.restingHeartRate, value: 60, baseline: [50, 51, 52, 50, 51, 52, 51])

        XCTAssertEqual(vital.status, .high)
        XCTAssertEqual(vital.median, 51)
    }

    func test_vital_lowRestingHeartRate_isNeverFlagged() {
        let vital = NightlyVitalsEngine.vital(.restingHeartRate, value: 40, baseline: [50, 51, 52, 50, 51, 52, 51])

        XCTAssertEqual(vital.status, .typical)
    }

    func test_vital_highHRV_isNeverFlaggedButLowIs() {
        let baseline: [Double] = [60, 62, 58, 61, 59, 60, 63]

        XCTAssertEqual(NightlyVitalsEngine.vital(.hrv, value: 95, baseline: baseline).status, .typical)
        XCTAssertEqual(NightlyVitalsEngine.vital(.hrv, value: 40, baseline: baseline).status, .low)
    }

    func test_vital_flatBaseline_usesNoiseFloorSoATinyWobbleIsTypical() throws {
        // Seven identical nights give zero spread; without the floor any
        // change at all would be flagged.
        let vital = NightlyVitalsEngine.vital(.respiratoryRate, value: 14.8, baseline: Array(repeating: 14, count: 7))

        XCTAssertEqual(vital.status, .typical)
        let range = try XCTUnwrap(vital.range)
        XCTAssertEqual(range.lowerBound, 13, accuracy: 0.0001)
        XCTAssertEqual(range.upperBound, 15, accuracy: 0.0001)
    }

    func test_vital_oneOddNightInBaseline_doesNotWidenRange() throws {
        // Median absolute deviation ignores the single 30 br/min night.
        let baseline: [Double] = [14, 14.2, 13.8, 14.1, 13.9, 14, 30]
        let vital = NightlyVitalsEngine.vital(.respiratoryRate, value: 16, baseline: baseline)

        XCTAssertEqual(vital.status, .high)
        XCTAssertLessThan(try XCTUnwrap(vital.range).upperBound, 16)
    }

    func test_vital_wristTemperatureFlagsBothDirections() {
        let baseline: [Double] = [35.1, 35.2, 35.0, 35.1, 35.2, 35.0, 35.1]

        XCTAssertEqual(NightlyVitalsEngine.vital(.wristTemperature, value: 35.9, baseline: baseline).status, .high)
        XCTAssertEqual(NightlyVitalsEngine.vital(.wristTemperature, value: 34.4, baseline: baseline).status, .low)
    }

    func test_vital_wristTemperature_judgedOnTheShiftAsShown() throws {
        let baseline = Array(repeating: 35.03, count: 7)

        let edge = NightlyVitalsEngine.vital(.wristTemperature, value: 35.56, baseline: baseline)
        XCTAssertEqual(edge.status, .typical, "+0.53 shows as +0.5 against ±0.5, so it sits inside")
        XCTAssertEqual(NightlyVitalsEngine.vital(.wristTemperature, value: 35.6, baseline: baseline).status, .high,
                       "+0.57 shows as +0.6 against ±0.5")
        let range = try XCTUnwrap(edge.range)
        XCTAssertEqual(NightlyVitalsEngine.roundedTemperatureDelta(range.upperBound - 35.03), 0.5, accuracy: 0.0001)
    }

    func test_vital_lowBloodOxygen_isLowButHighIsTypical() {
        let baseline: [Double] = [96, 97, 96, 95, 96, 97, 96]

        XCTAssertEqual(NightlyVitalsEngine.vital(.oxygenSaturation, value: 92, baseline: baseline).status, .low)
        XCTAssertEqual(NightlyVitalsEngine.vital(.oxygenSaturation, value: 100, baseline: baseline).status, .typical)
    }

    // MARK: - summary

    func test_summary_usesTodaysNightAndOnlyEarlierNightsAsBaseline() throws {
        let nightly: [NightlyVitalsEngine.Metric: [Date: Double]] = [
            .restingHeartRate: series([50, 51, 52, 50, 51, 52, 51], last: 60),
            .hrv: series([60, 62, 58, 61, 59, 60, 63], last: 61),
        ]

        let summary = try XCTUnwrap(NightlyVitalsEngine.summary(nightly: nightly, now: day(7, hour: 9), calendar: utc))

        XCTAssertEqual(summary.night, day(7))
        XCTAssertTrue(summary.isLastNight)
        XCTAssertEqual(summary.vitals.map(\.metric), [.restingHeartRate, .hrv])
        XCTAssertEqual(summary.outOfRange.map(\.metric), [.restingHeartRate])
        XCTAssertFalse(summary.isCalibrating)
    }

    func test_summary_noReadingThisMorning_fallsBackToYesterday() throws {
        let nightly: [NightlyVitalsEngine.Metric: [Date: Double]] = [
            .restingHeartRate: series([50, 51, 52, 50, 51, 52, 51], last: 51),
        ]

        let summary = try XCTUnwrap(NightlyVitalsEngine.summary(nightly: nightly, now: day(8, hour: 9), calendar: utc))

        XCTAssertEqual(summary.night, day(7))
        XCTAssertFalse(summary.isLastNight)
    }

    func test_summary_newestNightOlderThanYesterday_isNil() {
        let nightly: [NightlyVitalsEngine.Metric: [Date: Double]] = [
            .restingHeartRate: series([50, 51, 52], last: 51),
        ]

        XCTAssertNil(NightlyVitalsEngine.summary(nightly: nightly, now: day(6, hour: 9), calendar: utc))
    }

    func test_summary_metricMissingLastNight_isLeftOut() throws {
        var breathing = series([14, 14, 14, 14, 14, 14, 14], last: 14)
        breathing[day(7)] = nil
        let nightly: [NightlyVitalsEngine.Metric: [Date: Double]] = [
            .restingHeartRate: series([50, 51, 52, 50, 51, 52, 51], last: 51),
            .respiratoryRate: breathing,
        ]

        let summary = try XCTUnwrap(NightlyVitalsEngine.summary(nightly: nightly, now: day(7, hour: 9), calendar: utc))

        XCTAssertEqual(summary.vitals.map(\.metric), [.restingHeartRate])
    }

    func test_summary_allMetricsThin_isCalibrating() throws {
        let nightly: [NightlyVitalsEngine.Metric: [Date: Double]] = [
            .restingHeartRate: series([50, 51], last: 51),
            .hrv: series([60], last: 61),
        ]

        let summary = try XCTUnwrap(NightlyVitalsEngine.summary(nightly: nightly, now: day(2, hour: 9), calendar: utc))

        XCTAssertTrue(summary.isCalibrating)
        XCTAssertTrue(summary.outOfRange.isEmpty)
    }

    // MARK: - Bucketing

    func test_duringSleep_keepsOnlySamplesInsideTheNight_keyedByWakeDay() {
        let night = SleepScoreEngine.Night(
            start: day(0, hour: -1),
            end: day(0, hour: 7),
            deep: 3600, core: 4 * 3600, rem: 7200, unspecified: 0, awake: 600
        )
        let readings = [
            NightlyVitalsEngine.Reading(date: day(0, hour: 2), value: 14),
            NightlyVitalsEngine.Reading(date: day(0, hour: 5), value: 16),
            NightlyVitalsEngine.Reading(date: day(0, hour: 12), value: 30),
        ]

        let nightly = NightlyVitalsEngine.duringSleep(readings, nights: [night], calendar: utc)

        XCTAssertEqual(nightly, [day(0): 15])
    }

    func test_perWakeDay_averagesSplitSamples() {
        let readings = [
            NightlyVitalsEngine.Reading(date: day(3, hour: 4), value: 35.0),
            NightlyVitalsEngine.Reading(date: day(3, hour: 7), value: 35.4),
        ]

        XCTAssertEqual(NightlyVitalsEngine.perWakeDay(readings, calendar: utc)[day(3)] ?? 0, 35.2, accuracy: 0.0001)
    }

    func test_displayDelta_fahrenheitScalesWithoutOffset() {
        XCTAssertEqual(NightlyVitalsEngine.displayDelta(0.5, unit: .imperial), 0.9, accuracy: 0.0001)
        XCTAssertEqual(NightlyVitalsEngine.displayDelta(-0.5, unit: .metric), -0.5, accuracy: 0.0001)
    }

    // MARK: - strainSignals

    func test_strainSignals_skipHeartMetricsAndOlderNights() {
        let vitals: [NightlyVitalsEngine.Vital] = [
            .init(metric: .restingHeartRate, value: 60, range: 48...56, median: 52, status: .high),
            .init(metric: .respiratoryRate, value: 17, range: 13...15, median: 14, status: .high),
            .init(metric: .oxygenSaturation, value: 96, range: 94...99, median: 96, status: .typical),
        ]
        let lastNight = NightlyVitalsEngine.Summary(night: day(1), isLastNight: true, vitals: vitals)
        let nightBefore = NightlyVitalsEngine.Summary(night: day(0), isLastNight: false, vitals: vitals)

        XCTAssertEqual(lastNight.strainSignals, [.respiratoryRate])
        XCTAssertEqual(nightBefore.strainSignals, [])
    }

    func test_strainSignals_coolWristIsShownButNotCounted() {
        let vitals: [NightlyVitalsEngine.Vital] = [
            .init(metric: .wristTemperature, value: 34.4, range: 34.6...35.6, median: 35.1, status: .low),
        ]
        let summary = NightlyVitalsEngine.Summary(night: day(1), isLastNight: true, vitals: vitals)

        XCTAssertEqual(summary.outOfRange.count, 1)
        XCTAssertEqual(summary.strainSignals, [])
    }

    func test_vital_judgedAtTheShownPrecision() throws {
        // A baseline whose range starts just above 94 %: 93.6 % shows as
        // "94 %", so it must not be flagged next to a normal that reads 94.
        let baseline: [Double] = [96.1, 96.1, 96.1, 96.1, 96.1, 96.1, 96.1]
        let vital = NightlyVitalsEngine.vital(.oxygenSaturation, value: 93.6, baseline: baseline)

        XCTAssertEqual(try XCTUnwrap(vital.range).lowerBound, 94, accuracy: 0.0001)
        XCTAssertEqual(vital.status, .typical)
    }

    func test_duringSleep_tooFewSamples_leavesTheNightOut() {
        let night = SleepScoreEngine.Night(
            start: day(0, hour: -1),
            end: day(0, hour: 7),
            deep: 3600, core: 4 * 3600, rem: 7200, unspecified: 0, awake: 600
        )
        let one = [NightlyVitalsEngine.Reading(date: day(0, hour: 3), value: 89)]
        let three = [2.0, 3.0, 4.0].map { NightlyVitalsEngine.Reading(date: day(0, hour: $0), value: 95) }

        XCTAssertEqual(NightlyVitalsEngine.duringSleep(one, nights: [night], calendar: utc, minimumSamples: 3), [:])
        XCTAssertEqual(NightlyVitalsEngine.duringSleep(three, nights: [night], calendar: utc, minimumSamples: 3), [day(0): 95])
    }
}

final class VitalsRhythmTests: XCTestCase {

    func test_beat_peaksEarlyThenRestsForMostOfTheCycle() {
        XCTAssertGreaterThan(VitalsRhythm.beat(phase: 0.08), 0.99)
        XCTAssertGreaterThan(VitalsRhythm.beat(phase: 0.24), 0.55)
        XCTAssertLessThan(VitalsRhythm.beat(phase: 0.7), 0.01)
    }

    func test_beat_repeatsEveryCycle() {
        XCTAssertEqual(VitalsRhythm.beat(phase: 3.08), VitalsRhythm.beat(phase: 0.08), accuracy: 1e-9)
    }

    func test_breath_restsAtCycleStartAndPeaksHalfway() {
        XCTAssertEqual(VitalsRhythm.breath(phase: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(VitalsRhythm.breath(phase: 0.5), 1, accuracy: 1e-9)
        XCTAssertEqual(VitalsRhythm.breath(phase: 2.25), 0.5, accuracy: 1e-9)
    }
}
