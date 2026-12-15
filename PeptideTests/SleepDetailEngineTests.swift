import XCTest
@testable import Peptide

final class SleepDetailEngineTests: XCTestCase {

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2025-10-10 00:00 UTC.
    private let dayZero = Date(timeIntervalSince1970: 1_760_054_400)

    /// A night ending at 07:00 on `day` after `hours` asleep.
    private func night(day: Int, hours: Double) -> SleepScoreEngine.Night {
        let end = dayZero.addingTimeInterval(Double(day) * 86_400 + 7 * 3600)
        let asleep = hours * 3600
        return SleepScoreEngine.Night(
            start: end.addingTimeInterval(-asleep),
            end: end,
            deep: asleep * 0.2,
            core: asleep * 0.55,
            rem: asleep * 0.25,
            unspecified: 0,
            awake: 0
        )
    }

    private func at(day: Int, hour: Double) -> Date {
        dayZero.addingTimeInterval(Double(day) * 86_400 + hour * 3600)
    }

    func test_detail_noNights_returnsNil() {
        XCTAssertNil(SleepDetailEngine.detail(nights: [], targetHours: 8, now: at(day: 0, hour: 9), calendar: utc))
    }

    func test_detail_morningAfterNight_marksLastNightAndScoresIt() throws {
        let nights = (0...4).map { night(day: $0, hours: 7) }
        let detail = try XCTUnwrap(SleepDetailEngine.detail(nights: nights, targetHours: 8, now: at(day: 4, hour: 9), calendar: utc))
        XCTAssertEqual(detail.night, nights.last)
        XCTAssertNotNil(detail.score)
        XCTAssertEqual(detail.bars.filter(\.isLatest).count, 1)
        XCTAssertTrue(try XCTUnwrap(detail.bars.last).isLatest)
        XCTAssertEqual(detail.averageHours, 7, accuracy: 0.001)
        XCTAssertNotNil(detail.insights)
    }

    func test_detail_newestNightDaysOld_hasNoLastNightButKeepsTheChart() throws {
        let nights = (0...4).map { night(day: $0, hours: 7) }
        let detail = try XCTUnwrap(SleepDetailEngine.detail(nights: nights, targetHours: 8, now: at(day: 7, hour: 9), calendar: utc))
        XCTAssertNil(detail.night)
        XCTAssertNil(detail.score)
        XCTAssertEqual(detail.bars.count, 5)
        XCTAssertFalse(detail.bars.contains(where: \.isLatest))
    }

    func test_detail_nightsOlderThanTwoWeeks_leaveTheChart() throws {
        let nights = (0...19).map { night(day: $0, hours: Double(5 + $0 % 3)) }
        let detail = try XCTUnwrap(SleepDetailEngine.detail(nights: nights, targetHours: 8, now: at(day: 19, hour: 9), calendar: utc))
        XCTAssertEqual(detail.bars.count, SleepDetailEngine.chartDays)
        XCTAssertEqual(detail.bars.first?.day, utc.startOfDay(for: at(day: 6, hour: 0)))
    }

    func test_detail_fewerThanThreeNights_chartsWithoutInsights() throws {
        let nights = [night(day: 0, hours: 6), night(day: 1, hours: 8)]
        let detail = try XCTUnwrap(SleepDetailEngine.detail(nights: nights, targetHours: 8, now: at(day: 1, hour: 9), calendar: utc))
        XCTAssertEqual(detail.bars.map(\.hours), [6, 8])
        XCTAssertNil(detail.insights)
    }

    func test_demoNights_endBeforeNowWithLastNightHours() throws {
        let now = at(day: 20, hour: 2)
        let nights = SleepDetailEngine.demoNights(lastNightHours: 6.5, now: now, calendar: utc)
        let last = try XCTUnwrap(nights.last)
        XCTAssertLessThan(last.end, now)
        XCTAssertEqual(last.asleep / 3600, 6.5, accuracy: 0.001)
        let detail = try XCTUnwrap(SleepDetailEngine.detail(nights: nights, targetHours: 8, now: now, calendar: utc))
        XCTAssertNotNil(detail.night)
    }

    func test_demoNights_afternoonCapture_endsThisMorning() throws {
        let nights = SleepDetailEngine.demoNights(lastNightHours: 7, now: at(day: 20, hour: 17), calendar: utc)
        XCTAssertEqual(try XCTUnwrap(nights.last).end, at(day: 20, hour: 6.75))
    }
}
