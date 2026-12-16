import XCTest
@testable import Peptide

final class BreathingEffectEngineTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_760_166_000)

    private func reading(_ minutes: Double, _ bpm: Double) -> NightlyVitalsEngine.Reading {
        NightlyVitalsEngine.Reading(date: start.addingTimeInterval(minutes * 60), value: bpm)
    }

    func test_sessions_medianBeforeAndAfter_giveTheDrop() {
        let session = DateInterval(start: start, duration: 180)
        let readings = [reading(-30, 90), reading(-15, 78), reading(-5, 76), reading(1, 70), reading(6, 69), reading(30, 60)]
        let result = BreathingEffectEngine.sessions([session], readings: readings)
        XCTAssertEqual(result.first?.before, 77)
        XCTAssertEqual(result.first?.after, 69)
        XCTAssertEqual(result.first?.drop, 8)
    }

    func test_sessions_noReadingAfterYet_hasNoDrop() {
        let session = DateInterval(start: start, duration: 60)
        let result = BreathingEffectEngine.sessions([session], readings: [reading(-5, 76)])
        XCTAssertNil(result.first?.after)
        XCTAssertNil(result.first?.drop)
    }

    func test_log_roundTripsSessions() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "BreathingEffectEngineTests"))
        defaults.removePersistentDomain(forName: "BreathingEffectEngineTests")
        BreathingLog.record(DateInterval(start: start, duration: 60), defaults: defaults)
        XCTAssertEqual(BreathingLog.sessions(defaults: defaults), [DateInterval(start: start, duration: 60)])
    }
}
