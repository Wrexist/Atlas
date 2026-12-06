import XCTest
@testable import Peptide

/// When Today asks whether the shifts changed.
final class ShiftChangeEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        c.firstWeekday = 2
        return c
    }()

    /// 2027-01-`day` at `hour:minute`; the 4th is a Monday.
    private func january(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute)) ?? Date()
    }

    /// Monday to Friday 07:00–16:00 with a 30-minute commute.
    private var weekdays: WorkSchedule {
        let shift = WorkSchedule.Shift(start: 7 * 60, end: 16 * 60, breakStart: 12 * 60, breakMinutes: 30)
        return WorkSchedule(
            isEnabled: true,
            weekly: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, shift) }),
            extraShifts: [:],
            daysOff: [],
            commuteMinutes: 30,
            updatedAt: january(1)
        )
    }

    private func woke(_ day: Int, _ hour: Int) -> SleepScoreEngine.Night {
        let end = january(day, hour)
        return SleepScoreEngine.Night(start: end.addingTimeInterval(-8 * 3600), end: end, deep: 0, core: 8 * 3600, rem: 0, unspecified: 0, awake: 0)
    }

    func test_sleptThroughTwoWorkdays_asks() {
        let nights = [woke(5, 9), woke(6, 10), woke(7, 6)]

        XCTAssertTrue(ShiftChangeEngine.shouldAsk(schedule: weekdays, nights: nights, workouts: [], now: january(8, 12), lastAsked: nil, calendar: calendar))
    }

    func test_trainedDuringTheShift_countsAsADayOffSchedule() {
        let workouts = [january(6, 10), january(7, 11)]

        XCTAssertEqual(ShiftChangeEngine.daysOffSchedule(schedule: weekdays, nights: [], workouts: workouts, now: january(8, 12), calendar: calendar), 2)
    }

    func test_afterAWeekend_looksBackToTheLastWorkdays() {
        let nights = [woke(7, 10), woke(8, 9), woke(9, 6), woke(10, 6)]

        XCTAssertEqual(ShiftChangeEngine.daysOffSchedule(schedule: weekdays, nights: nights, workouts: [], now: january(11, 12), calendar: calendar), 2)
    }

    func test_trainedAfterMidnightOnANightShift_counts() {
        let night = WorkSchedule.Shift(start: 22 * 60, end: 6 * 60, breakStart: 2 * 60, breakMinutes: 30)
        let nightShifts = WorkSchedule(
            isEnabled: true,
            weekly: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, night) }),
            extraShifts: [:],
            daysOff: [],
            commuteMinutes: 30,
            updatedAt: january(1)
        )
        let workouts = [january(7, 3), january(8, 2)]

        XCTAssertEqual(ShiftChangeEngine.daysOffSchedule(schedule: nightShifts, nights: [], workouts: workouts, now: january(8, 12), calendar: calendar), 2)
    }

    func test_usualWorkdays_doNotAsk() {
        let nights = [woke(5, 6), woke(6, 6), woke(7, 6)]
        let workouts = [january(6, 17)]

        XCTAssertFalse(ShiftChangeEngine.shouldAsk(schedule: weekdays, nights: nights, workouts: workouts, now: january(8, 12), lastAsked: nil, calendar: calendar))
    }

    func test_beforeTheNewYear_neverAsks() {
        let december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12)) ?? Date()
        let nights = [december.addingTimeInterval(-86_400), december.addingTimeInterval(-2 * 86_400)].map { day in
            let end = calendar.date(bySettingHour: 11, minute: 0, second: 0, of: day) ?? day
            return SleepScoreEngine.Night(start: end.addingTimeInterval(-8 * 3600), end: end, deep: 0, core: 8 * 3600, rem: 0, unspecified: 0, awake: 0)
        }

        XCTAssertFalse(ShiftChangeEngine.shouldAsk(schedule: weekdays, nights: nights, workouts: [], now: december, lastAsked: nil, calendar: calendar))
    }

    func test_answeredLastWeek_staysQuiet() {
        let nights = [woke(12, 9), woke(13, 10)]

        XCTAssertFalse(ShiftChangeEngine.shouldAsk(schedule: weekdays, nights: nights, workouts: [], now: january(14, 12), lastAsked: january(8), calendar: calendar))
    }
}
