import XCTest
@testable import Peptide

final class EveningCloseTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "EveningCloseTests"

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func dec(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)) ?? Date()
    }

    private func close(on day: Int, bedtime: Int = 23 * 60) -> EveningClose {
        EveningClose(closedOn: dec(day), routineID: nil, isRestDay: true, boxBatchID: nil, bedtimeMinute: bedtime)
    }

    func test_lastNightsClose_isTodaysPlan() {
        close(on: 1).save(calendar: calendar, defaults: defaults)
        XCTAssertEqual(EveningClose.plan(for: dec(2, 9), calendar: calendar, defaults: defaults)?.closedOn, dec(1))
        XCTAssertNil(EveningClose.closed(on: dec(2, 9), calendar: calendar, defaults: defaults))
    }

    func test_closingAgainTheSameEvening_replacesIt() {
        close(on: 1).save(calendar: calendar, defaults: defaults)
        close(on: 1, bedtime: 22 * 60).save(calendar: calendar, defaults: defaults)
        let stored = EveningClose.stored(defaults: defaults)
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored.first?.bedtimeMinute, 22 * 60)
    }

    func test_keepsOnlyTonightAndLastNight() {
        close(on: 1).save(calendar: calendar, defaults: defaults)
        close(on: 2).save(calendar: calendar, defaults: defaults)
        close(on: 3).save(calendar: calendar, defaults: defaults)
        XCTAssertEqual(EveningClose.stored(defaults: defaults).map(\.closedOn), [dec(2), dec(3)])
    }

    // MARK: - Not today

    func test_notToday_makesTodayAPlannedRestDay() {
        SkippedTraining.skip(on: dec(2, 15), calendar: calendar, defaults: defaults)
        XCTAssertEqual(EveningClose.plannedRest(for: dec(2, 18), calendar: calendar, defaults: defaults), true)
    }

    func test_notToday_beatsLastNightsTrainPick() {
        EveningClose(closedOn: dec(1), routineID: nil, isRestDay: false, boxBatchID: nil, bedtimeMinute: 23 * 60)
            .save(calendar: calendar, defaults: defaults)
        SkippedTraining.skip(on: dec(2, 15), calendar: calendar, defaults: defaults)
        XCTAssertEqual(EveningClose.plannedRest(for: dec(2, 18), calendar: calendar, defaults: defaults), true)
    }

    func test_notToday_endsWithTheDay() {
        SkippedTraining.skip(on: dec(2, 15), calendar: calendar, defaults: defaults)
        XCTAssertNil(EveningClose.plannedRest(for: dec(3, 9), calendar: calendar, defaults: defaults))
    }

    func test_notTodayUndone_readsLastNightsPickAgain() {
        close(on: 1).save(calendar: calendar, defaults: defaults)
        SkippedTraining.skip(on: dec(2, 15), calendar: calendar, defaults: defaults)
        SkippedTraining.undo(on: dec(2, 16), calendar: calendar, defaults: defaults)
        XCTAssertFalse(SkippedTraining.isSkipped(on: dec(2, 16), calendar: calendar, defaults: defaults))
        XCTAssertEqual(EveningClose.plannedRest(for: dec(2, 18), calendar: calendar, defaults: defaults), true)
    }

    func test_eraseAll_removesEveryClose() {
        close(on: 1).save(calendar: calendar, defaults: defaults)
        EveningClose.eraseAll(defaults: defaults)
        XCTAssertTrue(EveningClose.stored(defaults: defaults).isEmpty)
    }

    func test_aCloseDatedLater_isDroppedOnSave() {
        close(on: 5).save(calendar: calendar, defaults: defaults)
        close(on: 2).save(calendar: calendar, defaults: defaults)
        XCTAssertEqual(EveningClose.stored(defaults: defaults).map(\.closedOn), [dec(2)])
    }

    func test_bedtimeLabel_afterMidnight_readsAsTheNextDaysClock() {
        let label = CloseDaySheet.label(24 * 60 + 30, on: dec(1, 21), calendar: calendar)
        XCTAssertTrue(label.contains("12:30") || label.contains("00:30"), label)
    }
}
