import XCTest
@testable import Peptide

/// Why the next routine fits today: the big muscle it trains that is
/// furthest under this week's target, else the rotation's turn.
final class TrainingWhyEngineTests: XCTestCase {
    private typealias Target = SessionBuilderEngine.Target

    private func state(fraction: Double, weeklySets: Double = 0) -> SessionBuilderEngine.State {
        SessionBuilderEngine.State(recovery: .init(fraction: fraction, lastTrained: nil), weeklySets: weeklySets)
    }

    /// Every muscle recovered with this week's target met, so only the
    /// overrides decide.
    private func states(_ overrides: [Target: SessionBuilderEngine.State]) -> [Target: SessionBuilderEngine.State] {
        var all = Dictionary(uniqueKeysWithValues: Target.allCases.map { ($0, state(fraction: 1, weeklySets: 12)) })
        all.merge(overrides) { _, new in new }
        return all
    }

    private let push: Set<Target> = [.chest, .shoulders, .triceps]

    func test_routineFit_trainedMuscleBehind_namesTheGap() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: false,
            states: states([.chest: state(fraction: 1, weeklySets: 4)]),
            experience: .beginner,
            hasHistory: true
        )
        // Beginner target starts at 10 sets: 6 left.
        XCTAssertEqual(fit, .behind(.chest, setsLeft: 6))
    }

    func test_routineFit_widestGapAmongTrainedMusclesWins() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: false,
            states: states([
                .chest: state(fraction: 1, weeklySets: 6),
                .shoulders: state(fraction: 1, weeklySets: 2),
                .quads: state(fraction: 1, weeklySets: 0),
            ]),
            experience: .beginner,
            hasHistory: true
        )
        XCTAssertEqual(fit, .behind(.shoulders, setsLeft: 8))
    }

    func test_routineFit_smallGap_fallsBackToTheRotation() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: false,
            states: states([.chest: state(fraction: 1, weeklySets: 8)]),
            experience: .beginner,
            hasHistory: true
        )
        XCTAssertEqual(fit, .rotation)
    }

    func test_routineFit_restingMuscle_isNotNamed() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: true,
            states: states([.chest: state(fraction: 0.4, weeklySets: 0)]),
            experience: .beginner,
            hasHistory: true
        )
        XCTAssertEqual(fit, .planned)
    }

    func test_routineFit_smallMuscleGap_isNotNamed() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: false,
            states: states([.triceps: state(fraction: 1, weeklySets: 0)]),
            experience: .beginner,
            hasHistory: true
        )
        XCTAssertEqual(fit, .rotation)
    }

    func test_routineFit_noHistory_explainsTheRotation() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: false,
            states: states([.chest: state(fraction: 1, weeklySets: 0)]),
            experience: .beginner,
            hasHistory: false
        )
        XCTAssertEqual(fit, .rotation)
    }

    func test_routineFit_deloadOrCut_doesNotChaseSets() {
        let behind = states([.chest: state(fraction: 1, weeklySets: 0)])
        XCTAssertEqual(
            TrainingWhyEngine.routineFit(trains: push, isPlanned: false, states: behind, experience: .beginner, hasHistory: true, isDeload: true),
            .rotation
        )
        XCTAssertEqual(
            TrainingWhyEngine.routineFit(trains: push, isPlanned: true, states: behind, experience: .beginner, hasHistory: true, inCut: true),
            .planned
        )
    }
}
