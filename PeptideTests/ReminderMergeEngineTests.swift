import XCTest
@testable import Peptide

final class ReminderMergeEngineTests: XCTestCase {
    private let lunch = ReminderMergeEngine.Anchor(minute: 12 * 60 + 30, thread: "daily-lunch")
    private let breakfast = ReminderMergeEngine.Anchor(minute: 8 * 60 + 30, thread: "daily-breakfast")

    func test_reminderNearAMealReminder_ringsWithIt() {
        let placed = ReminderMergeEngine.placements(for: [12 * 60 + 15], anchors: [lunch])
        XCTAssertEqual(placed[12 * 60 + 15], .init(minute: 12 * 60 + 30, joined: lunch))
    }

    func test_halfAnHourAway_ringsOnItsOwn() {
        let placed = ReminderMergeEngine.placements(for: [13 * 60], anchors: [lunch])
        XCTAssertEqual(placed[13 * 60], .init(minute: 13 * 60, joined: nil))
    }

    func test_betweenTwoAnchors_takesTheNearer() {
        let early = ReminderMergeEngine.Anchor(minute: 9 * 60, thread: "a")
        let placed = ReminderMergeEngine.placements(for: [8 * 60 + 50], anchors: [breakfast, early])
        XCTAssertEqual(placed[8 * 60 + 50]?.joined, early)
    }

    func test_closeLooseReminders_ringAtTheEarliest() {
        let placed = ReminderMergeEngine.placements(for: [20 * 60 + 20, 20 * 60, 20 * 60 + 10], anchors: [])
        XCTAssertEqual(Set(placed.values.map(\.minute)), [20 * 60])
    }

    func test_aGroupNeverSpansMoreThanTheWindow() {
        let placed = ReminderMergeEngine.placements(for: [20 * 60, 20 * 60 + 20, 20 * 60 + 40], anchors: [])
        XCTAssertEqual(placed[20 * 60 + 40]?.minute, 20 * 60 + 40)
        XCTAssertEqual(placed[20 * 60 + 20]?.minute, 20 * 60)
    }
}
