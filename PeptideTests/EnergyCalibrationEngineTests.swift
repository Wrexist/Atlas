import XCTest
@testable import Peptide

final class EnergyCalibrationEngineTests: XCTestCase {

    private func pairs(_ count: Int, modelled: Double, rating: Int) -> [EnergyCalibrationEngine.Pair] {
        (0..<count).map { EnergyCalibrationEngine.Pair(day: "2026-12-\(String(format: "%02d", $0 + 1))", modelled: modelled, rating: rating) }
    }

    func test_offset_needsAWeekOfCheckIns() {
        XCTAssertEqual(EnergyCalibrationEngine.offset(pairs(6, modelled: 40, rating: 5)), 0)
        XCTAssertGreaterThan(EnergyCalibrationEngine.offset(pairs(7, modelled: 40, rating: 5)), 0)
    }

    func test_offset_modelRunsHigh_pullsDown() {
        // Rated 2 (30) while the model said 60: 30 too high.
        let offset = EnergyCalibrationEngine.offset(pairs(14, modelled: 60, rating: 2))
        XCTAssertLessThan(offset, -10)
        XCTAssertGreaterThanOrEqual(offset, -EnergyCalibrationEngine.maxOffset)
    }

    func test_offset_moreDays_trustMore() {
        let week = EnergyCalibrationEngine.offset(pairs(7, modelled: 45, rating: 4))
        let month = EnergyCalibrationEngine.offset(pairs(30, modelled: 45, rating: 4))
        XCTAssertGreaterThan(month, week)
    }

    func test_offset_agreeingDays_changeNothing() {
        XCTAssertEqual(EnergyCalibrationEngine.offset(pairs(20, modelled: 50, rating: 3)), 0, accuracy: 0.001)
    }

    func test_offset_isCapped() {
        XCTAssertEqual(EnergyCalibrationEngine.offset(pairs(60, modelled: 5, rating: 5)), EnergyCalibrationEngine.maxOffset)
    }

    func test_offset_recentDays_weighMore() {
        let oldHigh = pairs(30, modelled: 40, rating: 3) + pairs(10, modelled: 50, rating: 3).enumerated().map {
            EnergyCalibrationEngine.Pair(day: "2027-01-\(String(format: "%02d", $0.offset + 1))", modelled: $0.element.modelled, rating: $0.element.rating)
        }
        // Equal weights would give (30·10 + 10·0)/40 = 7.5, times 40/47:
        // under the cap, so only the weighting can bring it lower.
        XCTAssertLessThan(EnergyCalibrationEngine.offset(oldHigh), 7.5 * 40 / 47 - 0.5)
    }

    func test_recording_sameDay_keepsTheFirstModelValue() {
        var stored = pairs(EnergyCalibrationEngine.keep, modelled: 50, rating: 3)
        stored = EnergyCalibrationEngine.recording(.init(day: "2026-12-01", modelled: 70, rating: 4), into: stored)
        XCTAssertEqual(stored.count, EnergyCalibrationEngine.keep)
        XCTAssertEqual(stored.filter { $0.day == "2026-12-01" }, [.init(day: "2026-12-01", modelled: 50, rating: 4)])
        stored = EnergyCalibrationEngine.recording(.init(day: "2027-03-01", modelled: 70, rating: 4), into: stored)
        XCTAssertEqual(stored.count, EnergyCalibrationEngine.keep)
        XCTAssertEqual(stored.last?.day, "2027-03-01")
    }

    func test_ledger_roundTrips() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "EnergyCalibrationEngineTests"))
        defaults.removePersistentDomain(forName: "EnergyCalibrationEngineTests")
        EnergyCalibrationLedger.record(.init(day: "2026-12-14", modelled: 62, rating: 4), in: defaults)
        XCTAssertEqual(EnergyCalibrationLedger.pairs(in: defaults), [.init(day: "2026-12-14", modelled: 62, rating: 4)])
        defaults.removePersistentDomain(forName: "EnergyCalibrationEngineTests")
    }
}
