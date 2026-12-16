import XCTest
@testable import Peptide

final class StressTrendEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Day `offset` after 2025-11-01 00:00 UTC.
    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.date(from: DateComponents(year: 2025, month: 11, day: 1))!)!
    }

    private func days(_ levels: [Int]) -> [StressTrendEngine.DaySummary] {
        levels.enumerated().map { .init(date: day($0.offset), average: $0.element, highMinutes: 0) }
    }

    func test_twoDays_isNil() {
        XCTAssertNil(StressTrendEngine.summary(days([40, 50]), marks: .init()))
    }

    func test_monthOfDays_showsLastFourteenOldestFirst() {
        let levels = Array(20..<50)
        let summary = StressTrendEngine.summary(days(levels).shuffled(), marks: .init())
        XCTAssertEqual(summary?.days.count, StressTrendEngine.shownDays)
        XCTAssertEqual(summary?.days.first?.average, 36)
        XCTAssertEqual(summary?.days.last?.average, 49)
        XCTAssertEqual(summary?.average, 43)
    }

    func test_workdaysTenPointsHigher_namesWork() {
        let levels = (0..<24).map { $0.isMultiple(of: 2) ? 50 : 40 }
        var marks = StressTrendEngine.Marks()
        marks.workdays = Set((0..<24).filter { $0.isMultiple(of: 2) }.map(day))
        let comparisons = StressTrendEngine.summary(days(levels), marks: marks)?.comparisons
        XCTAssertEqual(comparisons, [.init(factor: .work, with: 50, without: 40)])
    }

    func test_differenceUnderFivePoints_isLeftOut() {
        let levels = (0..<24).map { $0.isMultiple(of: 2) ? 44 : 41 }
        var marks = StressTrendEngine.Marks()
        marks.workdays = Set((0..<24).filter { $0.isMultiple(of: 2) }.map(day))
        XCTAssertEqual(StressTrendEngine.summary(days(levels), marks: marks)?.comparisons, [])
    }

    func test_fewerThanTenDaysOnOneSide_isLeftOut() {
        let levels = (0..<24).map { $0 < 5 ? 60 : 40 }
        var marks = StressTrendEngine.Marks()
        marks.trainingDays = Set((0..<5).map(day))
        XCTAssertEqual(StressTrendEngine.summary(days(levels), marks: marks)?.comparisons, [])
    }

    func test_comparisons_biggestDifferenceFirst() {
        let levels = (0..<24).map { $0.isMultiple(of: 2) ? 55 : 40 }
        var marks = StressTrendEngine.Marks()
        marks.workdays = Set((0..<24).filter { $0.isMultiple(of: 2) }.map(day))
        // Well slept on the first twelve days: six work (55) and six off (40) → 48 vs 48, left out.
        marks.wellSlept = Set((0..<12).map(day))
        // Training on ten workdays and two days off: 53 vs 43.
        marks.trainingDays = Set(([0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 1, 3]).map(day))
        let factors = StressTrendEngine.summary(days(levels), marks: marks)?.comparisons.map(\.factor)
        XCTAssertEqual(factors, [.work, .training])
    }
}
