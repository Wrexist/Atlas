import XCTest
@testable import Peptide

final class HabitReminderSlotTests: XCTestCase {
    func test_slotHoursOnTheHour_readAsSlots() {
        XCTAssertTrue(HabitReminderSlot.isSlotTime(hour: 8, minute: 0))
        XCTAssertTrue(HabitReminderSlot.isSlotTime(hour: 13, minute: 0))
        XCTAssertTrue(HabitReminderSlot.isSlotTime(hour: 20, minute: 0))
    }

    func test_otherMinutes_readAsExactTimes() {
        XCTAssertFalse(HabitReminderSlot.isSlotTime(hour: 21, minute: 45))
        XCTAssertFalse(HabitReminderSlot.isSlotTime(hour: 20, minute: 30))
        XCTAssertFalse(HabitReminderSlot.isSlotTime(hour: 7, minute: 0))
    }

    func test_fixtureHabits_coverEveryScheduleKind() {
        let habits = HabitsFixture.habits()
        XCTAssertTrue(habits.contains { $0.schedule == .daily })
        XCTAssertTrue(habits.contains { if case .weekdays = $0.schedule { return true } else { return false } })
        XCTAssertTrue(habits.contains { if case .timesPerWeek = $0.schedule { return true } else { return false } })
        XCTAssertTrue(habits.contains { $0.isCountable })
    }
}
