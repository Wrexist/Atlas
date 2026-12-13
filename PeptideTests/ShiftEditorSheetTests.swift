import XCTest
@testable import Peptide

@MainActor
final class ShiftEditorSheetTests: XCTestCase {

    func test_keepingBreakInside_shiftMovedToNight_recentresTheBreak() {
        let night = WorkSchedule.Shift(start: 22 * 60, end: 6 * 60, breakStart: 12 * 60, breakMinutes: 30)

        let kept = ShiftEditorSheet.keepingBreakInside(night)

        XCTAssertEqual(kept.breakStart, 2 * 60)
        XCTAssertNotNil(kept.pause)
    }

    func test_keepingBreakInside_breakAlreadyInside_isLeftAlone() {
        XCTAssertEqual(ShiftEditorSheet.keepingBreakInside(.standard), .standard)
    }

    func test_workMinutes_breakOutsideShift_isNotSubtracted() {
        let night = WorkSchedule.Shift(start: 22 * 60, end: 6 * 60, breakStart: 12 * 60, breakMinutes: 30)
        XCTAssertEqual(night.workMinutes, 8 * 60)
    }
}
