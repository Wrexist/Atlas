import XCTest
@testable import Peptide

@MainActor
final class NowWidgetPublisherTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private func dec1(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: hour, minute: minute)) ?? Date()
    }

    /// Breakfast and check-in done, lunch open, a rest day.
    private var lunchDay: NowActionEngine.Input {
        NowActionEngine.Input(
            checkedIn: true,
            weighedIn: true,
            loggedMeals: [.breakfast],
            mealMinutes: [.breakfast: 8 * 60 + 30, .lunch: 12 * 60 + 30, .dinner: 19 * 60],
            weighInMinute: 7 * 60 + 30,
            isTrainingDay: false,
            waterDone: true
        )
    }

    private func make(on date: Date, _ input: NowActionEngine.Input? = nil) -> NowWidgetSnapshot {
        NowWidgetPublisher.snapshot(for: input ?? lunchDay, on: date, calendar: calendar)
    }

    func test_firstItemStartsAtTheDayStart() {
        XCTAssertEqual(make(on: dec1(11, 7)).items.first?.startsAt, calendar.startOfDay(for: dec1(11)))
    }

    func test_sameInputLaterTheSameDay_givesTheSameSnapshot() {
        XCTAssertEqual(make(on: dec1(11, 7)), make(on: dec1(15, 30)))
    }

    func test_itemsChangeOnlyWhenTheTopActionDoes() {
        let items = make(on: dec1(11, 7)).items
        XCTAssertEqual(items.map(\.isDue), [false, true, true, false, true, true])
        for (lhs, rhs) in zip(items, items.dropFirst()) {
            XCTAssertTrue(lhs.title != rhs.title || lhs.detail != rhs.detail || lhs.isDue != rhs.isDue)
        }
    }

    func test_lunchTurnsIntoEatNowAtTwo() {
        let result = make(on: dec1(11))
        XCTAssertEqual(result.item(at: dec1(14, 1))?.systemImage, NowActionEngine.Kind.eatNow(box: nil).systemImage)
        XCTAssertEqual(
            result.item(at: dec1(13, 59))?.systemImage,
            NowActionEngine.Kind.meal(.lunch, box: nil, beforeDose: false).systemImage
        )
    }

    func test_dueItemsStartOnTheirLeadTime() {
        XCTAssertEqual(make(on: dec1(11)).items.first { $0.isDue }?.startsAt, dec1(12))
    }

    func test_offGridDose_flipsOnItsOwnMinute() {
        var input = lunchDay
        input.openDoses = [NowActionEngine.Dose(name: "Magnesium", entryID: UUID(), minute: 21 * 60 + 7)]
        input.loggedMeals = [.breakfast, .lunch, .dinner]
        let dose = make(on: dec1(9), input).items.first { $0.isSensitive && $0.isDue }
        XCTAssertEqual(dose?.startsAt, dec1(20, 37))
    }

    func test_doseAndBox_areSensitive_plainMealIsNot() {
        var input = lunchDay
        input.box = "Kycklinggryta"
        let items = make(on: dec1(9), input).items
        XCTAssertTrue(items.first { $0.systemImage == "fork.knife" }?.isSensitive ?? false)
        XCTAssertFalse(make(on: dec1(9)).items.contains { $0.isSensitive })
    }

    func test_springForwardDay_staysInTimeOrder() {
        let spring = calendar.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 12)) ?? Date()
        let items = NowWidgetPublisher.snapshot(for: lunchDay, on: spring, calendar: calendar).items
        XCTAssertEqual(items.map(\.startsAt), items.map(\.startsAt).sorted())
        XCTAssertEqual(items.count, 6)
    }

    func test_expiresAtMidnight() {
        let result = make(on: dec1(22))
        XCTAssertEqual(result.validUntil, calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: dec1(22))))
        XCTAssertNil(result.item(at: result.validUntil))
    }

    func test_dayDone_singleDoneItem() {
        var input = lunchDay
        input.loggedMeals = [.breakfast, .lunch, .dinner]
        let items = make(on: dec1(21), input).items
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.systemImage, "checkmark")
    }

    func test_snapshotRoundTrips() throws {
        let result = make(on: dec1(11))
        XCTAssertEqual(try NowWidgetSnapshot.decoded(from: result.encoded()), result)
    }
}
