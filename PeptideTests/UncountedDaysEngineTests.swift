import XCTest
@testable import Peptide

final class UncountedDaysEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    // MARK: - Weigh-ins

    func test_pausedDay_keepsNextThreeWeighInsOut() {
        let keys = UncountedDaysEngine.weighInDayKeys(paused: ["20261210"], calendar: calendar)
        XCTAssertEqual(keys, ["20261210", "20261211", "20261212", "20261213"])
    }

    func test_pauseAcrossMonthEnd_settlesIntoNextMonth() {
        let keys = UncountedDaysEngine.weighInDayKeys(paused: ["20261130", "20261201"], calendar: calendar)
        XCTAssertEqual(keys, ["20261130", "20261201", "20261202", "20261203", "20261204"])
    }

    func test_noPause_leavesEveryWeighIn() {
        XCTAssertTrue(UncountedDaysEngine.weighInDayKeys(paused: [], calendar: calendar).isEmpty)
    }

    // MARK: - Intake

    func test_intake_leavesOutIncompleteAndPausedDays() {
        var profile = UserProfile.fresh
        profile.incompleteDays = ["20261201"]
        profile.routinePause = RoutinePause(
            reason: .sick,
            start: Date(timeIntervalSince1970: 0),
            resumeAt: Date(timeIntervalSince1970: 0),
            dayKeys: ["20261205"],
            updatedAt: Date(timeIntervalSince1970: 0)
        )
        XCTAssertEqual(UncountedDaysEngine.intakeDayKeys(of: profile), ["20261201", "20261205"])
    }

    func test_contains_matchesTheLocalDay() {
        let lateEvening = Date(timeIntervalSince1970: 1_796_250_600) // 2026-12-02 22:30 UTC
        XCTAssertTrue(UncountedDaysEngine.contains(["20261202"], lateEvening, calendar: calendar))
        XCTAssertFalse(UncountedDaysEngine.contains(["20261203"], lateEvening, calendar: calendar))
    }

    // MARK: - The evening question

    func test_lowLoggedDay_asksIfComplete() {
        XCTAssertTrue(UncountedDaysEngine.asksIfComplete(caloriesKcal: 900, targetKcal: 2_200, fasting: false))
    }

    func test_dayNearTarget_doesNotAsk() {
        XCTAssertFalse(UncountedDaysEngine.asksIfComplete(caloriesKcal: 1_400, targetKcal: 2_200, fasting: false))
    }

    func test_nothingLogged_doesNotAsk() {
        XCTAssertFalse(UncountedDaysEngine.asksIfComplete(caloriesKcal: 0, targetKcal: 2_200, fasting: false))
    }

    func test_activeFast_doesNotAsk() {
        XCTAssertFalse(UncountedDaysEngine.asksIfComplete(caloriesKcal: 500, targetKcal: 2_200, fasting: true))
    }

    func test_noTarget_doesNotAsk() {
        XCTAssertFalse(UncountedDaysEngine.asksIfComplete(caloriesKcal: 500, targetKcal: nil, fasting: false))
    }
}
