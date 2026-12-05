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

    /// The items for `date`'s own day, without the next morning.
    private func todayItems(on date: Date, _ input: NowActionEngine.Input? = nil) -> [NowWidgetSnapshot.Item] {
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
        return make(on: date, input).items.filter { $0.startsAt < midnight }
    }

    private func dec2(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: hour, minute: minute)) ?? Date()
    }

    func test_firstItemStartsAtTheDayStart() {
        XCTAssertEqual(make(on: dec1(11, 7)).items.first?.startsAt, calendar.startOfDay(for: dec1(11)))
    }

    func test_sameInputLaterTheSameDay_givesTheSameSnapshot() {
        XCTAssertEqual(make(on: dec1(11, 7)), make(on: dec1(15, 30)))
    }

    func test_itemsChangeOnlyWhenTheTopActionDoes() {
        let items = todayItems(on: dec1(11, 7))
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

    func test_laterItem_namesItsTimeInTheCalendarsZone() {
        let detail = make(on: dec1(11)).item(at: dec1(11))?.detail ?? ""
        XCTAssertTrue(detail.contains("12:30"), detail)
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
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: spring)) ?? spring
        XCTAssertEqual(items.filter { $0.startsAt < midnight }.count, 6)
    }

    func test_expiresAtNextNoon() {
        let result = make(on: dec1(22))
        XCTAssertEqual(result.validUntil, dec2(12))
        XCTAssertNil(result.item(at: result.validUntil))
    }

    func test_springForwardMorning_stillExpiresAtLocalNoon() {
        let saturday = calendar.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 20)) ?? Date()
        let noon = calendar.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 12)) ?? Date()
        XCTAssertEqual(NowWidgetPublisher.snapshot(for: lunchDay, on: saturday, calendar: calendar).validUntil, noon)
    }

    func test_nextMorning_weighInComesDueWithoutTheApp() {
        let result = make(on: dec1(22))
        let early = result.item(at: dec2(6))
        XCTAssertEqual(early?.title, NowActionEngine.Kind.weighIn(beforeBreakfast: true).title)
        XCTAssertEqual(early?.isDue, false)
        let due = result.item(at: dec2(7, 5))
        XCTAssertEqual(due?.title, NowActionEngine.Kind.weighIn(beforeBreakfast: true).title)
        XCTAssertEqual(due?.isDue, true)
    }

    func test_nextMorning_keepsNoDosesOrBoxes() {
        var input = lunchDay
        input.box = "Kycklinggryta"
        input.openDoses = [NowActionEngine.Dose(name: "Magnesium", entryID: UUID(), minute: 21 * 60)]
        let morning = NowWidgetPublisher.nextMorning(after: input)
        XCTAssertTrue(morning.openDoses.isEmpty)
        XCTAssertNil(morning.box)
        XCTAssertEqual(morning.weighInMinute, input.weighInMinute)
    }

    func test_nextMorning_lateWake_startsBackOnTheClock() {
        var input = lunchDay
        input.weighInMinute = 10 * 60 + 10
        input.mealMinutes[.breakfast] = 10 * 60 + 55
        input.clockMorning = NowActionEngine.Morning(weighIn: 7 * 60 + 30, breakfast: 8 * 60 + 30)
        let morning = NowWidgetPublisher.nextMorning(after: input)
        XCTAssertEqual(morning.weighInMinute, 7 * 60 + 30)
        XCTAssertEqual(morning.mealMinutes[.breakfast], 8 * 60 + 30)
    }

    func test_breakfastBeforeDose_isSensitive() {
        var input = lunchDay
        input.loggedMeals = []
        input.openDoses = [NowActionEngine.Dose(name: "Elvanse", entryID: UUID(), minute: 7 * 60)]
        let breakfast = make(on: dec1(9), input).items.first { $0.systemImage == "sunrise.fill" }
        XCTAssertEqual(breakfast?.isSensitive, true)
    }

    func test_dayDone_singleDoneItem() {
        var input = lunchDay
        input.loggedMeals = [.breakfast, .lunch, .dinner]
        let items = todayItems(on: dec1(21), input)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.systemImage, "checkmark")
        XCTAssertEqual(items.first?.isDone, true)
    }

    func test_bedtimeAfterMidnight_stillShowsAfterTheDayTurns() {
        var input = lunchDay
        input.loggedMeals = [.breakfast, .lunch, .dinner]
        input.bedtimeMinute = 24 * 60 + 30
        XCTAssertEqual(NowWidgetPublisher.nextMorning(after: input).bedtimeMinute, 30)
        let item = make(on: dec1(21), input).item(at: dec2(0, 10))
        XCTAssertEqual(item?.title, NowActionEngine.Kind.bedtime(minute: 30).title)
        XCTAssertEqual(item?.isDone, false)
    }

    func test_bedtimeBeforeMidnight_isNotCarriedIntoTheNextMorning() {
        var input = lunchDay
        input.bedtimeMinute = 23 * 60
        XCTAssertNil(NowWidgetPublisher.nextMorning(after: input).bedtimeMinute)
    }

    func test_itemWrittenBeforeIsDone_decodesAsNotDone() throws {
        let json = #"{"items":[{"isDue":true,"isSensitive":false,"startsAt":"2026-12-01T10:00:00Z","systemImage":"checkmark","title":"Log lunch"}],"validUntil":"2026-12-02T11:00:00Z"}"#
        let snapshot = try NowWidgetSnapshot.decoded(from: Data(json.utf8))
        XCTAssertEqual(snapshot.items.first?.isDone, false)
    }

    func test_snapshotRoundTrips() throws {
        let result = make(on: dec1(11))
        XCTAssertEqual(try NowWidgetSnapshot.decoded(from: result.encoded()), result)
    }
}
