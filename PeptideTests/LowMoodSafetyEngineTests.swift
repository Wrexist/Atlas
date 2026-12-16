import XCTest
@testable import Peptide

final class LowMoodSafetyEngineTests: XCTestCase {

    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    /// 16 December 2026, 09:00 Stockholm.
    private var now: Date {
        stockholm.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 9))!
    }

    private func daysAgo(_ days: Int, hour: Int = 20) -> Date {
        let day = stockholm.date(byAdding: .day, value: -days, to: stockholm.startOfDay(for: now))!
        return stockholm.date(byAdding: .hour, value: hour, to: day)!
    }

    /// One check-in a day, today first going back.
    private func checkIns(_ moods: [Int]) -> [LowMoodSafetyEngine.MoodLog] {
        moods.enumerated().map { LowMoodSafetyEngine.MoodLog(date: daysAgo($0.offset), mood: $0.element) }
    }

    private func shows(
        _ checkIns: [LowMoodSafetyEngine.MoodLog],
        health: [HealthMood] = [],
        dismissedAt: Date? = nil
    ) -> Bool {
        LowMoodSafetyEngine.shouldShow(checkIns: checkIns, health: health, now: now, calendar: stockholm, dismissedAt: dismissedAt)
    }

    // MARK: - Thresholds

    func test_shouldShow_fourLowLogs_isFalse() {
        XCTAssertFalse(shows(checkIns([1, 2, 2, 1])))
    }

    func test_shouldShow_fiveLogsThreeLow_isTrue() {
        XCTAssertTrue(shows(checkIns([2, 4, 1, 3, 2])))
    }

    func test_shouldShow_fiveLogsTwoLow_isFalse() {
        XCTAssertFalse(shows(checkIns([2, 4, 1, 3, 4])))
    }

    func test_shouldShow_moodThree_isNotLow() {
        XCTAssertFalse(shows(checkIns([3, 3, 3, 3, 3, 3])))
    }

    func test_shouldShow_lowDaysOlderThanFourteenDays_areLeftOut() {
        let old = (14...18).map { LowMoodSafetyEngine.MoodLog(date: daysAgo($0), mood: 1) }
        XCTAssertFalse(shows(old))
    }

    func test_shouldShow_twoCheckInsOnOneDay_countOnce() {
        let sameDay = (0..<5).map { LowMoodSafetyEngine.MoodLog(date: daysAgo(2, hour: 8 + $0), mood: 1) }
        XCTAssertFalse(shows(sameDay))
    }

    // MARK: - State of Mind

    func test_shouldShow_unpleasantHealthDaysFillTheGaps_isTrue() {
        let health = (3...5).map { HealthMood(date: daysAgo($0), kind: .daily, valence: -0.7, labels: []) }
        XCTAssertTrue(shows(checkIns([2, 4, 2]), health: health))
    }

    func test_dailyMoods_checkInWinsOverHealthOnTheSameDay() {
        let health = [HealthMood(date: daysAgo(0, hour: 10), kind: .daily, valence: -0.9, labels: [])]
        let moods = LowMoodSafetyEngine.dailyMoods(checkIns: checkIns([4]), health: health, now: now, calendar: stockholm)
        XCTAssertEqual(moods[stockholm.startOfDay(for: now)], 4)
    }

    func test_dailyMoods_neutralHealthMood_isNotLow() {
        let health = [HealthMood(date: daysAgo(1), kind: .momentary, valence: 0.1, labels: [])]
        let moods = LowMoodSafetyEngine.dailyMoods(checkIns: [], health: health, now: now, calendar: stockholm)
        XCTAssertEqual(moods.values.first, 3)
    }

    // MARK: - Dismissal

    func test_shouldShow_dismissedThirteenDaysAgo_isFalse() {
        XCTAssertFalse(shows(checkIns([1, 1, 1, 1, 1]), dismissedAt: daysAgo(13, hour: 9)))
    }

    func test_shouldShow_dismissedFourteenDaysAgo_showsAgain() {
        XCTAssertTrue(shows(checkIns([1, 1, 1, 1, 1]), dismissedAt: daysAgo(14, hour: 9)))
    }
}
