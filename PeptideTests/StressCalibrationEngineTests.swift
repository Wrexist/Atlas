import XCTest
@testable import Peptide

final class StressCalibrationEngineTests: XCTestCase {
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private let start = Date(timeIntervalSince1970: 1_760_140_800) // 2025-10-11 00:00 UTC

    private func day(_ index: Int) -> Date { start.addingTimeInterval(Double(index) * 86_400) }

    private func days(_ levels: [Int]) -> [StressTrendEngine.DaySummary] {
        levels.enumerated().map { StressTrendEngine.DaySummary(date: day($0.offset), average: $0.element, highMinutes: 0) }
    }

    func test_check_fewPairs_isLearning() {
        let result = StressCalibrationEngine.check(days: days([40, 50]), felt: [day(0): 3, day(1): 2], calendar: utc)
        XCTAssertEqual(result, .learning(pairs: 2))
    }

    func test_check_higherStressOnLowMoodDays_agrees() {
        let levels = (0..<16).map { 30 + $0 * 3 }
        let felt = Dictionary(uniqueKeysWithValues: (0..<16).map { (day($0), Double(5 - $0 / 4)) })
        XCTAssertEqual(StressCalibrationEngine.check(days: days(levels), felt: felt, calendar: utc), .agrees(pairs: 16))
    }

    func test_check_moodUnrelatedToStress_isUnclear() {
        let levels = (0..<16).map { 30 + $0 * 3 }
        let felt = Dictionary(uniqueKeysWithValues: (0..<16).map { (day($0), Double(1 + $0 / 4)) })
        XCTAssertEqual(StressCalibrationEngine.check(days: days(levels), felt: felt, calendar: utc), .unclear(pairs: 16))
    }

    func test_spearman_ties_useAverageRanks() {
        XCTAssertEqual(StressCalibrationEngine.spearman([1, 2, 2, 3], [1, 2, 2, 3]) ?? 0, 1, accuracy: 1e-9)
        XCTAssertNil(StressCalibrationEngine.spearman([1, 1, 1], [1, 2, 3]))
    }

    func test_feltByDay_checkInBeatsHealthMood_andStressedCapsAtTwo() {
        let checkIn = OutcomeEntry(date: day(0), energy: 3, sleepQuality: 3, recovery: 3, mood: 4, focus: 3)
        let moods = [
            HealthMood(date: day(0).addingTimeInterval(3600), kind: .daily, valence: -1, labels: [], feelsStressed: false),
            HealthMood(date: day(1).addingTimeInterval(3600), kind: .daily, valence: 0.5, labels: [], feelsStressed: true),
        ]
        let felt = StressCalibrationEngine.feltByDay(checkIns: [checkIn], moods: moods, calendar: utc)
        XCTAssertEqual(felt[day(0)], 4)
        XCTAssertEqual(felt[day(1)], 2)
    }
}
