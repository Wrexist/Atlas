import XCTest
@testable import Peptide

final class NutritionDayEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? .current
        return c
    }()

    private typealias Shift = WorkSchedule.Shift

    /// 2026-10-`day` at the given time; the 19th is a Monday.
    private func october(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute)) ?? Date()
    }

    /// Monday to Friday on `shift`, switched on.
    private func weekdays(_ shift: Shift) -> WorkSchedule {
        WorkSchedule(
            isEnabled: true,
            weekly: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, shift) }),
            extraShifts: [:],
            daysOff: [],
            commuteMinutes: 0,
            updatedAt: october(1)
        )
    }

    private let night = Shift(start: 22 * 60, end: 7 * 60, breakStart: 2 * 60, breakMinutes: 30)

    /// The day the live totals count for at `now`.
    private func effectiveDay(_ now: Date, _ schedule: WorkSchedule?) -> Date {
        NutritionDayEngine.carryOver(at: now, schedule: schedule, calendar: calendar)?.day ?? calendar.startOfDay(for: now)
    }

    func test_eveningOnShiftDay_isSameDay() {
        XCTAssertEqual(effectiveDay(october(19, 23, 30), weekdays(night)), october(19))
    }

    func test_twoAMDuringNightShift_isPreviousDay() {
        XCTAssertEqual(effectiveDay(october(20, 2), weekdays(night)), october(19))
    }

    func test_withinHourAfterShiftEnds_isPreviousDay() {
        XCTAssertEqual(effectiveDay(october(20, 7, 59), weekdays(night)), october(19))
    }

    func test_hourAfterShiftEnds_isToday() {
        XCTAssertEqual(effectiveDay(october(20, 8), weekdays(night)), october(20))
    }

    func test_nineAMAfterShiftEndedAtSeven_isToday() {
        XCTAssertEqual(effectiveDay(october(20, 9), weekdays(night)), october(20))
    }

    func test_lateEndingShift_holdsUntilTenAtMost() {
        let long = Shift(start: 23 * 60, end: 9 * 60 + 30, breakStart: nil, breakMinutes: 0)
        XCTAssertEqual(effectiveDay(october(20, 9, 59), weekdays(long)), october(19))
        XCTAssertEqual(effectiveDay(october(20, 10), weekdays(long)), october(20))
    }

    func test_noSchedule_isCalendarDay() {
        XCTAssertEqual(effectiveDay(october(20, 2), nil), october(20))
    }

    func test_scheduleSwitchedOff_isCalendarDay() {
        var schedule = weekdays(night)
        schedule.isEnabled = false
        XCTAssertEqual(effectiveDay(october(20, 2), schedule), october(20))
    }

    func test_dayShift_isCalendarDay() {
        XCTAssertEqual(effectiveDay(october(20, 2), weekdays(.standard)), october(20))
        XCTAssertEqual(effectiveDay(october(20, 12), weekdays(.standard)), october(20))
    }

    func test_noShiftLastNight_isCalendarDay() {
        // Sunday 18th has no shift, so Monday 02:00 is Monday.
        XCTAssertEqual(effectiveDay(october(19, 2), weekdays(night)), october(19))
    }

    func test_carryOver_endsAnHourAfterTheShift() {
        let carry = NutritionDayEngine.carryOver(at: october(20, 2), schedule: weekdays(night), calendar: calendar)
        XCTAssertEqual(carry?.end, october(20, 8))
    }

    func test_yesterdayTakenOff_isCalendarDay() {
        var schedule = weekdays(night)
        schedule.daysOff = [DayKey.dashed(october(19), calendar: calendar)]
        XCTAssertEqual(effectiveDay(october(20, 2), schedule), october(20))
    }

    func test_extraNightShiftOnDayOff_carriesOver() {
        // Sunday 18th is off in the usual week; an extra night shift that
        // evening still holds Monday 02:00 on Sunday.
        var schedule = weekdays(.standard)
        schedule.extraShifts = [DayKey.dashed(october(18), calendar: calendar): night]
        XCTAssertEqual(effectiveDay(october(19, 2), schedule), october(18))
        XCTAssertEqual(effectiveDay(october(19, 8), schedule), october(19))
    }

    func test_twentyFourHourShift_carriesUntilAnHourAfter() {
        let allDay = Shift(start: 8 * 60, end: 8 * 60, breakStart: nil, breakMinutes: 0)
        XCTAssertEqual(effectiveDay(october(20, 8, 59), weekdays(allDay)), october(19))
        XCTAssertEqual(effectiveDay(october(20, 9), weekdays(allDay)), october(20))
    }

    func test_runningTotal_addsMacrosKeepsTodaysWater() {
        let day = DailyConsumption(date: october(19), caloriesKcal: 1500, proteinG: 90, carbsG: 150, fatG: 50, waterOz: 40)
        let since = DailyConsumption(date: october(20), caloriesKcal: 400, proteinG: 30, carbsG: 40, fatG: 10, waterOz: 8)
        let total = NutritionDayEngine.runningTotal(day, plus: since)
        XCTAssertEqual(total.date, october(20))
        XCTAssertEqual(total.caloriesKcal, 1900)
        XCTAssertEqual(total.proteinG, 120)
        XCTAssertEqual(total.carbsG, 190)
        XCTAssertEqual(total.fatG, 60)
        XCTAssertEqual(total.waterFluidOunces, 8, accuracy: 1e-9)
    }
}
