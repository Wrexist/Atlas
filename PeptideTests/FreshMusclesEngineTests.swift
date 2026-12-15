import XCTest
@testable import Peptide

final class FreshMusclesEngineTests: XCTestCase {

    private typealias Target = SessionBuilderEngine.Target

    private func state(_ fraction: Double, sets: Double = 0) -> SessionBuilderEngine.State {
        .init(recovery: .init(fraction: fraction, lastTrained: nil), weeklySets: sets)
    }

    func test_summary_nothingRecovering_returnsNil() {
        XCTAssertNil(FreshMusclesEngine.summary(states: [:]))
    }

    func test_summary_splitsRecoveringFromFresh() {
        let summary = FreshMusclesEngine.summary(states: [.quads: state(0.5), .glutes: state(0.8)])
        XCTAssertEqual(summary?.recovering, [.glutes, .quads])
        XCTAssertFalse(summary?.fresh.contains(.quads) ?? true)
        XCTAssertEqual(summary?.fresh.count, FreshMusclesEngine.shown.count - 2)
    }

    func test_summary_freshOrderedByFewestSetsThisWeek() {
        let summary = FreshMusclesEngine.summary(states: [
            .quads: state(0.2),
            .chest: state(1, sets: 12),
            .back: state(1, sets: 4),
        ])
        XCTAssertEqual(summary?.fresh.prefix(1), [.shoulders])
        XCTAssertEqual(summary?.fresh.suffix(2), [.back, .chest])
    }

    func test_summary_everythingRecovering_hasNoFresh() {
        let states = Dictionary(uniqueKeysWithValues: FreshMusclesEngine.shown.map { ($0, state(0.3)) })
        XCTAssertEqual(FreshMusclesEngine.summary(states: states)?.fresh, [])
    }
}
