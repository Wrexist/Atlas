import XCTest
@testable import Peptide

final class LighterDayEngineTests: XCTestCase {

    private func shift(_ start: Int, _ end: Int) -> WorkSchedule.Shift {
        WorkSchedule.Shift(start: start * 60, end: end * 60, breakStart: nil, breakMinutes: 0)
    }

    private func reason(
        yesterday: WorkSchedule.Shift? = nil,
        commute: Int = 0,
        asleep: Int? = nil,
        energy: Int? = nil,
        readiness: ReadinessEngine.Assessment = .unknown
    ) -> LighterDayEngine.Reason? {
        LighterDayEngine.reason(
            yesterday: yesterday, commuteMinutes: commute, asleepMinutes: asleep, energy: energy, readiness: readiness
        )
    }

    func test_usualDay_isNotLighter() {
        XCTAssertNil(reason(yesterday: shift(8, 17), commute: 30, asleep: 7 * 60, energy: 4))
    }

    func test_eveningShiftHomeAfterTen_isLateShift() {
        XCTAssertEqual(reason(yesterday: shift(14, 22), commute: 20), .lateShift)
    }

    func test_eveningShiftHomeAtTen_isNotLate() {
        XCTAssertNil(reason(yesterday: shift(13, 21), commute: 60))
    }

    func test_nightShiftEndingThisMorning_isLateShift() {
        XCTAssertEqual(reason(yesterday: shift(22, 6)), .lateShift)
    }

    func test_nightUnderSixHours_isShortSleep() {
        XCTAssertEqual(reason(asleep: 5 * 60 + 30), .shortSleep)
    }

    func test_sixHourNight_isNotShort() {
        XCTAssertNil(reason(asleep: 6 * 60))
    }

    func test_shortNight_usesReadinessThreshold() {
        XCTAssertEqual(Double(LighterDayEngine.shortSleepMinutes), ReadinessEngine.shortSleepHours * 60)
    }

    func test_lowHRVReadiness_isLowRecovery() {
        let low = ReadinessEngine.Assessment(level: .low, reason: .hrvBelowBaseline)
        XCTAssertEqual(reason(asleep: 8 * 60, energy: 4, readiness: low), .lowRecovery)
    }

    func test_lowVitalsReadiness_isLowRecovery() {
        let low = ReadinessEngine.Assessment(level: .low, reason: .vitalsOutsideRange)
        XCTAssertEqual(reason(readiness: low), .lowRecovery)
    }

    func test_shortSleepReadinessWithoutNightData_isShortSleep() {
        let low = ReadinessEngine.Assessment(level: .low, reason: .shortSleep)
        XCTAssertEqual(reason(readiness: low), .shortSleep)
    }

    func test_normalOrReadyReadiness_isNotLighter() {
        XCTAssertNil(reason(readiness: ReadinessEngine.Assessment(level: .normal, reason: .typical)))
        XCTAssertNil(reason(readiness: ReadinessEngine.Assessment(level: .ready, reason: .hrvAboveBaseline)))
    }

    func test_lowRecoveryAndLowEnergy_namesRecovery() {
        let low = ReadinessEngine.Assessment(level: .low, reason: .restingHeartRateAboveBaseline)
        XCTAssertEqual(reason(energy: 1, readiness: low), .lowRecovery)
    }

    func test_nightWithNoAsleepData_isNotShort() {
        XCTAssertNil(reason(asleep: 0))
    }

    func test_lowCheckInEnergy_isLowEnergy() {
        XCTAssertEqual(reason(energy: 2), .lowEnergy)
        XCTAssertEqual(reason(energy: 1), .lowEnergy)
        XCTAssertNil(reason(energy: 3))
    }

    func test_lateShiftAndShortNight_namesTheShift() {
        XCTAssertEqual(reason(yesterday: shift(15, 23), asleep: 4 * 60, energy: 1), .lateShift)
    }

    // MARK: - Session builder length

    func test_lighterDay_buildsTheShortestLength() {
        let fit = WorkFit.today(schedule: nil, lighterDay: .shortSleep, options: [30, 45, 60, 75])
        XCTAssertEqual(fit?.minutes, 30)
    }

    func test_lowRecoveryDay_buildsTheShortestLength() {
        let fit = WorkFit.today(schedule: nil, lighterDay: .lowRecovery, options: [30, 45, 60, 75])
        XCTAssertEqual(fit?.minutes, 30)
    }

    func test_usualDayWithoutWork_keepsTheSavedLength() {
        XCTAssertNil(WorkFit.today(schedule: nil, lighterDay: nil, options: [30, 45, 60, 75]))
    }
}
