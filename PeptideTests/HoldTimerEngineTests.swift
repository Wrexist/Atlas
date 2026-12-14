import XCTest
@testable import Peptide

/// The hold timer's get-ready count, the hold clock after it and the cues
/// that carry both to someone who can't see the screen.
final class HoldTimerEngineTests: XCTestCase {
    private let tap = Date(timeIntervalSince1970: 1_000)

    private func phase(after seconds: TimeInterval) -> HoldTimerEngine.Phase {
        HoldTimerEngine.phase(tappedAt: tap, now: tap.addingTimeInterval(seconds))
    }

    func test_phase_justAfterTheTap_countsDownFromFive() {
        XCTAssertEqual(phase(after: 0), .getReady(remaining: 5))
        XCTAssertEqual(phase(after: 0.9), .getReady(remaining: 5))
    }

    func test_phase_lastGetReadySecond_showsOne() {
        XCTAssertEqual(phase(after: 4), .getReady(remaining: 1))
        XCTAssertEqual(phase(after: 4.99), .getReady(remaining: 1))
    }

    func test_phase_afterTheCount_holdStartsAtZero() {
        XCTAssertEqual(phase(after: 5), .holding(seconds: 0))
        XCTAssertEqual(phase(after: 5.9), .holding(seconds: 0))
        XCTAssertEqual(phase(after: 25), .holding(seconds: 20))
    }

    func test_phase_clockBeforeTheTap_staysAtTheStartOfTheCount() {
        XCTAssertEqual(phase(after: -3), .getReady(remaining: 5))
    }

    func test_phase_hourLongHold_capsAtTheLongestLoggableHold() {
        let cap = SetEntryLimits.holdSeconds.upperBound
        XCTAssertEqual(phase(after: 5 + Double(cap) + 600), .holding(seconds: cap))
    }

    func test_cues_twentySecondTarget_tickGoWarnThenTarget() {
        XCTAssertEqual(HoldTimerEngine.cues(targetSeconds: 20), [
            .init(kind: .tick, offset: 1),
            .init(kind: .tick, offset: 2),
            .init(kind: .tick, offset: 3),
            .init(kind: .tick, offset: 4),
            .init(kind: .go, offset: 5),
            .init(kind: .warning, offset: 22),
            .init(kind: .target, offset: 25),
        ])
    }

    func test_cues_noTarget_endWhenTheHoldStarts() {
        XCTAssertEqual(HoldTimerEngine.cues(targetSeconds: 0).last, .init(kind: .go, offset: 5))
    }

    func test_cues_shortTarget_skipTheWarning() {
        let kinds = HoldTimerEngine.cues(targetSeconds: 6).map(\.kind)
        XCTAssertFalse(kinds.contains(.warning))
        XCTAssertEqual(kinds.last, .target)
    }

    func test_cues_sevenSecondTarget_comeInOrder() {
        let offsets = HoldTimerEngine.cues(targetSeconds: 7).map(\.offset)
        XCTAssertEqual(offsets, offsets.sorted())
    }
}
