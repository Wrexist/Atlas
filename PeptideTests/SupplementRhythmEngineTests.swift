import XCTest
@testable import Peptide

final class SupplementRhythmEngineTests: XCTestCase {

    private let times = SupplementPlanEngine.Times(breakfast: 8 * 60, lunch: 12 * 60 + 30, dinner: 19 * 60, workout: 17 * 60)

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private func supplement(minutes: [Int], minuteOfDay: Int? = 8 * 60, moment: SupplementMoment? = nil) -> Supplement {
        Supplement(name: "Creatine", minuteOfDay: minuteOfDay, reminderEnabled: true, moment: moment, takenMinutes: minutes)
    }

    func test_recording_keepsTheLatestSamplesOnly() {
        var item = Supplement(name: "Creatine")
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9, minute: 15)) ?? Date()
        for _ in 0..<20 {
            item = SupplementRhythmEngine.recording(item, at: start, calendar: calendar)
        }
        XCTAssertEqual(item.takenMinutes?.count, SupplementRhythmEngine.sampleLimit)
        XCTAssertEqual(item.takenMinutes?.last, 9 * 60 + 15)
    }

    func test_tooFewCheckOffs_noSuggestion() {
        let item = supplement(minutes: [600, 610, 620])
        XCTAssertNil(SupplementRhythmEngine.suggestion(for: item, times: times))
    }

    func test_fixedTime_movesToUsualTimeRoundedToFive() {
        let item = supplement(minutes: [590, 600, 602, 605, 640])
        let suggestion = SupplementRhythmEngine.suggestion(for: item, times: times)
        XCTAssertEqual(suggestion?.usualMinute, 602)
        XCTAssertEqual(suggestion?.minute, 600)
    }

    func test_smallGap_noSuggestion() {
        let item = supplement(minutes: [490, 495, 500, 505, 500])
        XCTAssertNil(SupplementRhythmEngine.suggestion(for: item, times: times))
    }

    func test_notTakenInTwoWeeks_noSuggestion() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        var item = supplement(minutes: [600, 600, 600, 600, 600])
        let stale = calendar.date(byAdding: .day, value: -20, to: now) ?? now
        item.takenDays = [SupplementEngine.dayKey(for: stale, calendar: calendar)]
        XCTAssertTrue(SupplementRhythmEngine.suggestions([item], times: times, kept: [:], now: now, calendar: calendar).isEmpty)
    }

    func test_catalogTiming_limitsWhereAReminderCanMove() {
        let caffeine = Supplement(
            name: "Caffeine", minuteOfDay: 8 * 60, reminderEnabled: true, catalogID: "caffeine",
            moment: .preWorkout, takenMinutes: [1140, 1145, 1150, 1135, 1140]
        )
        XCTAssertNil(SupplementRhythmEngine.suggestion(for: caffeine, times: times))
    }

    func test_mealReminder_movesToTheMealItIsTakenWith() {
        let item = supplement(minutes: [745, 750, 760, 755, 770], moment: .breakfast)
        let suggestion = SupplementRhythmEngine.suggestion(for: item, times: times)
        XCTAssertEqual(suggestion?.moment, .lunch)
        let moved = suggestion.map { SupplementRhythmEngine.applying($0, times: times) }
        XCTAssertEqual(moved?.moment, .lunch)
        XCTAssertEqual(moved?.minuteOfDay, 12 * 60 + 30)
        XCTAssertEqual(moved?.takenMinutes, [])
    }

    func test_reminderOff_noSuggestion() {
        var item = supplement(minutes: [600, 600, 600, 600, 600])
        item.reminderEnabled = false
        XCTAssertNil(SupplementRhythmEngine.suggestion(for: item, times: times))
    }

    func test_keptRecently_isLeftOut_untilItExpires() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        var item = supplement(minutes: [600, 600, 600, 600, 600])
        item.takenDays = [SupplementEngine.dayKey(for: now, calendar: calendar)]
        let kept = [item.id.uuidString: now.addingTimeInterval(-10 * 86_400)]
        XCTAssertTrue(SupplementRhythmEngine.suggestions([item], times: times, kept: kept, now: now, calendar: calendar).isEmpty)
        let old = [item.id.uuidString: now.addingTimeInterval(-90 * 86_400)]
        XCTAssertEqual(SupplementRhythmEngine.suggestions([item], times: times, kept: old, now: now, calendar: calendar).count, 1)
    }

    func test_droppingToday_undoesOnlyTodaysCheckOff() {
        let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9)) ?? Date()
        let checked = SupplementRhythmEngine.recording(supplement(minutes: [600, 610]), at: morning, calendar: calendar)
        XCTAssertEqual(SupplementRhythmEngine.droppingToday(checked, on: morning, calendar: calendar).takenMinutes, [600, 610])
        let nextDay = morning.addingTimeInterval(86_400)
        XCTAssertEqual(SupplementRhythmEngine.droppingToday(checked, on: nextDay, calendar: calendar).takenMinutes, [600, 610, 540])
    }

    func test_droppingToday_keepsEarlierSamplesWhenTodayWasNeverRecorded() {
        let item = supplement(minutes: [600, 610, 620])
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9)) ?? Date()
        XCTAssertEqual(SupplementRhythmEngine.droppingToday(item, on: now, calendar: calendar).takenMinutes, [600, 610, 620])
    }

    func test_bedtimeSamplesAcrossMidnight_medianStaysNearMidnight() {
        let item = supplement(minutes: [1420, 1425, 1430, 5, 10, 15])
        let usual = SupplementRhythmEngine.usualMinute(item) ?? -1
        XCTAssertTrue(usual >= 1420 || usual <= 15, "got \(usual)")
    }
}
