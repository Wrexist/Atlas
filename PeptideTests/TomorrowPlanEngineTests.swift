import XCTest
@testable import Peptide

/// Tomorrow at a glance in the evening close.
final class TomorrowPlanEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        c.firstWeekday = 2
        return c
    }()

    /// 2026-10-`day`; the 19th is a Monday.
    private func october(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day)) ?? Date()
    }

    private func weekdays(start: Int, end: Int, breakAt: Int?, commute: Int) -> WorkSchedule {
        let shift = WorkSchedule.Shift(start: start, end: end, breakStart: breakAt, breakMinutes: 30)
        return WorkSchedule(
            isEnabled: true,
            weekly: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, shift) }),
            extraShifts: [:],
            daysOff: [],
            commuteMinutes: commute,
            updatedAt: october(1)
        )
    }

    private let reminders = DailyReminderSettings(slots: [:])

    func test_noWork_mealsAndWorkoutAtTheirTimes() {
        let items = TomorrowPlanEngine.items(reminders: reminders, schedule: nil, on: october(20), calendar: calendar)

        XCTAssertEqual(items, [
            .init(kind: .meal(.breakfast), minute: 8 * 60 + 30),
            .init(kind: .meal(.lunch), minute: 12 * 60 + 30),
            .init(kind: .workout, minute: 17 * 60),
            .init(kind: .meal(.dinner), minute: 19 * 60),
        ])
    }

    func test_workday_showsLeavingAndHomeAndStepsBreakfastBeforeWork() {
        let work = weekdays(start: 7 * 60, end: 16 * 60, breakAt: 12 * 60, commute: 30)

        let items = TomorrowPlanEngine.items(reminders: reminders, schedule: work, on: october(20), calendar: calendar)
        let minute = Dictionary(uniqueKeysWithValues: items.map { ($0.kind, $0.minute) })

        XCTAssertEqual(minute[.leave], 6 * 60 + 30)
        XCTAssertEqual(minute[.home], 16 * 60 + 30)
        XCTAssertLessThan(minute[.meal(.breakfast)] ?? .max, 6 * 60 + 30)
        XCTAssertEqual(items.map(\.minute), items.map(\.minute).sorted())
    }

    func test_dayOff_hasNoLeavingOrHome() {
        let work = weekdays(start: 7 * 60, end: 16 * 60, breakAt: 12 * 60, commute: 30)

        let kinds = TomorrowPlanEngine.items(reminders: reminders, schedule: work, on: october(24), calendar: calendar).map(\.kind)

        XCTAssertFalse(kinds.contains(.leave))
        XCTAssertFalse(kinds.contains(.home))
    }

    func test_afterAnOvernightShift_homeShowsInTheMorning() {
        var work = weekdays(start: 7 * 60, end: 16 * 60, breakAt: nil, commute: 30)
        // Friday night 22:00 to Saturday 06:00.
        work.weekly[6] = WorkSchedule.Shift(start: 22 * 60, end: 6 * 60, breakStart: nil, breakMinutes: 0)

        let friday = TomorrowPlanEngine.items(reminders: reminders, schedule: work, on: october(23), calendar: calendar)
        let saturday = TomorrowPlanEngine.items(reminders: reminders, schedule: work, on: october(24), calendar: calendar)

        XCTAssertTrue(friday.contains(.init(kind: .leave, minute: 21 * 60 + 30)))
        XCTAssertFalse(friday.contains { $0.kind == .home }, "home is on Saturday's clock")
        XCTAssertEqual(saturday.first { $0.kind == .home }?.minute, 6 * 60 + 30)
        XCTAssertFalse(saturday.contains { $0.kind == .leave })
    }
}
