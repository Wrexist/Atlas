import XCTest
@testable import Peptide

@MainActor
final class WatchBiologicalAgeTests: XCTestCase {

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private let now = Date(timeIntervalSince1970: 1_760_166_000)

    // MARK: - Wire format

    /// A phone on an older build never writes `biologicalAge`; the Watch
    /// must still decode the rest of the push.
    func test_decode_payloadWithoutBiologicalAge_decodesWithNil() throws {
        let json = #"{"todayEntries":[],"completedToday":0,"totalToday":0,"lastUpdated":"2025-10-11T07:00:00Z","atlasScore":142}"#
        let decoded = try decoder.decode(WatchData.self, from: Data(json.utf8))
        XCTAssertNil(decoded.biologicalAge)
        XCTAssertEqual(decoded.atlasScore, 142)
    }

    func test_encode_notReady_omitsTheField() throws {
        let data = WatchData(todayEntries: [], completedToday: 0, totalToday: 0, lastUpdated: now)
        let json = try XCTUnwrap(String(data: encoder.encode(data), encoding: .utf8))
        XCTAssertFalse(json.contains("biologicalAge"))
    }

    func test_roundTrip_withBiologicalAge_preservesIt() throws {
        let age = WatchBiologicalAgeSnapshot(value: 31.4, chronologicalAge: 33)
        let data = WatchData(todayEntries: [], completedToday: 0, totalToday: 0, lastUpdated: now, biologicalAge: age)
        let decoded = try decoder.decode(WatchData.self, from: encoder.encode(data))
        XCTAssertEqual(decoded.biologicalAge, age)
    }

    func test_changesComplications_newBiologicalAge_isTrue() {
        let before = WatchData(todayEntries: [], completedToday: 0, totalToday: 0, lastUpdated: now)
        let after = WatchData(todayEntries: [], completedToday: 0, totalToday: 0, lastUpdated: now,
                              biologicalAge: WatchBiologicalAgeSnapshot(value: 31.4, chronologicalAge: 33))
        XCTAssertTrue(after.changesComplications(from: before))
    }

    // MARK: - Value and delta

    func test_snapshot_valueAndDelta_roundToOneDecimal() {
        let age = WatchBiologicalAgeSnapshot(value: 31.44, chronologicalAge: 33)
        XCTAssertEqual(age.value, 31.4)
        XCTAssertEqual(age.delta, -1.6, accuracy: 1e-9)
    }

    func test_comparison_deltaUnderThreshold_readsSameAsYourAge() {
        XCTAssertEqual(BiologicalAgeComparison(delta: -0.04), .same)
        XCTAssertEqual(BiologicalAgeComparison(delta: -0.04).label, "Matching your age")
    }

    func test_comparison_negativeDelta_readsYoungerToOneDecimal() {
        XCTAssertEqual(BiologicalAgeComparison(delta: -1.64).label, "1.6 years younger")
    }

    func test_comparison_positiveDelta_readsOlderToOneDecimal() {
        XCTAssertEqual(BiologicalAgeComparison(delta: 0.36).label, "0.4 years older")
    }

    func test_comparison_deltaRoundingToThreshold_isNotSame() {
        XCTAssertEqual(BiologicalAgeComparison(delta: BiologicalAgeComparison.sameAgeThreshold), .older(years: 0.1))
    }

    // MARK: - Phone states

    func test_watchSnapshot_notReadyStates_sendNothing() {
        let states: [BioAgeHeroSection.BioAgeState] = [.locked, .needsAge, .building(days: 4, requiredDays: 14)]
        for state in states {
            let resolved = BioAgeStateResolver.Resolved(state: state, chronologicalAge: 33)
            XCTAssertNil(BioAgeStateResolver.watchSnapshot(for: resolved), "\(state)")
        }
    }

    func test_watchSnapshot_unlocked_carriesEstimateAndAge() {
        let estimate = BiologicalAgeEngine.Estimate(biologicalAge: 31.44, confidence: 0.8, drivers: [])
        let resolved = BioAgeStateResolver.Resolved(state: .unlocked(estimate: estimate), chronologicalAge: 33)
        XCTAssertEqual(BioAgeStateResolver.watchSnapshot(for: resolved),
                       WatchBiologicalAgeSnapshot(value: 31.4, chronologicalAge: 33))
    }
}
