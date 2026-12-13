import XCTest
@testable import Peptide

/// When the Now card offers to count days away as paused.
final class WelcomeBackEngineTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }()

    /// 2026-12-`day` at `hour`, Stockholm. Today is the 17th.
    private func date(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func missed(
        logged: [Date],
        paused: Set<String> = [],
        pauseRunning: Bool = false,
        now: Date? = nil
    ) -> [Date] {
        WelcomeBackEngine.missedDays(
            activeDays: logged, pausedDayKeys: paused, pauseRunning: pauseRunning,
            now: now ?? date(17, hour: 9), calendar: calendar
        )
    }

    func test_threeEmptyDays_areOffered() {
        XCTAssertEqual(missed(logged: [date(13)]), [date(14, hour: 0), date(15, hour: 0), date(16, hour: 0)])
    }

    func test_oneEmptyDay_isNotAnAbsence() {
        XCTAssertTrue(missed(logged: [date(15)]).isEmpty)
    }

    func test_nothingLoggedBefore_offersNothing() {
        XCTAssertTrue(missed(logged: []).isEmpty)
    }

    func test_loggedToday_stillOffersTheDaysBefore() {
        XCTAssertEqual(missed(logged: [date(13), date(17, hour: 8)]).count, 3)
    }

    func test_runningPause_offersNothing() {
        XCTAssertTrue(missed(logged: [date(13)], pauseRunning: true).isEmpty)
    }

    func test_longAbsence_offersTheFourteenDaysBeforeToday() {
        let days = missed(logged: [date(1)])
        XCTAssertEqual(days.count, PauseEngine.maxDays)
        XCTAssertEqual(days.first, date(3, hour: 0))
        XCTAssertEqual(days.last, date(16, hour: 0))
    }

    func test_daysAlreadyPaused_areLeftOut() {
        let paused: Set<String> = [DayKey.compact(date(14), calendar: calendar)]
        XCTAssertEqual(missed(logged: [date(13)], paused: paused), [date(15, hour: 0), date(16, hour: 0)])
    }

    func test_onlyOneDayLeftUnpaused_offersNothing() {
        let paused: Set<String> = [DayKey.compact(date(14), calendar: calendar), DayKey.compact(date(15), calendar: calendar)]
        XCTAssertTrue(missed(logged: [date(13)], paused: paused).isEmpty)
    }

    func test_notNow_hidesTheLineForADay() {
        XCTAssertTrue(WelcomeBackEngine.isDismissed(at: date(17, hour: 9), dismissedAt: date(16, hour: 20)))
        XCTAssertFalse(WelcomeBackEngine.isDismissed(at: date(17, hour: 21), dismissedAt: date(16, hour: 20)))
    }
}
