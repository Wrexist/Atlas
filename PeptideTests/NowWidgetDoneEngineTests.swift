import XCTest
@testable import Peptide

@MainActor
final class NowWidgetDoneEngineTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    private func dec15(_ hour: Int, _ minute: Int = 0, day: Int = 15) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    private let withUsualLunch = NowWidgetDoneEngine.Context(usualMeals: [.lunch])

    private func due(_ kind: NowActionEngine.Kind, minute: Int? = 12 * 60) -> NowActionEngine.Action {
        NowActionEngine.Action(kind: kind, isDue: true, minute: minute)
    }

    private func defaults(_ name: String) throws -> UserDefaults {
        let suite = "NowWidgetDoneEngineTests.\(name)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    // MARK: - Which items get a button

    func test_mealWithBox_eatsTheBoxAsThatMeal() {
        let action = NowWidgetDoneEngine.doneAction(
            for: due(.meal(.dinner, box: "Kycklinggryta", beforeDose: false)),
            context: NowWidgetDoneEngine.Context()
        )
        XCTAssertEqual(action, NowWidgetSnapshot.DoneAction(kind: .prepBox, entity: "dinner"))
    }

    func test_mealWithoutBox_logsTheUsualOnlyWhenThereIsOne() {
        let lunch = due(.meal(.lunch, box: nil, beforeDose: false))
        XCTAssertEqual(
            NowWidgetDoneEngine.doneAction(for: lunch, context: withUsualLunch),
            NowWidgetSnapshot.DoneAction(kind: .usualMeal, entity: "lunch")
        )
        XCTAssertNil(NowWidgetDoneEngine.doneAction(for: lunch, context: NowWidgetDoneEngine.Context()))
    }

    func test_eatNow_isLunch() {
        XCTAssertEqual(
            NowWidgetDoneEngine.doneAction(for: due(.eatNow(box: nil), minute: nil), context: withUsualLunch),
            NowWidgetSnapshot.DoneAction(kind: .usualMeal, entity: "lunch")
        )
        XCTAssertEqual(
            NowWidgetDoneEngine.doneAction(for: due(.eatNow(box: "Lax"), minute: nil), context: NowWidgetDoneEngine.Context()),
            NowWidgetSnapshot.DoneAction(kind: .prepBox, entity: "lunch")
        )
    }

    func test_waterAndDose_getAButton() {
        let entryID = UUID()
        XCTAssertEqual(
            NowWidgetDoneEngine.doneAction(for: due(.dose(name: "BPC-157", entryID: entryID)), context: NowWidgetDoneEngine.Context()),
            NowWidgetSnapshot.DoneAction(kind: .dose, entity: entryID.uuidString)
        )
        // Water is never "due" and has no time, yet is a fine one-tap.
        let water = NowActionEngine.Action(kind: .water, isDue: false, minute: nil)
        XCTAssertEqual(
            NowWidgetDoneEngine.doneAction(for: water, context: NowWidgetDoneEngine.Context()),
            NowWidgetSnapshot.DoneAction(kind: .water, entity: nil)
        )
    }

    func test_choicesAndNumbers_getNoButton() {
        let kinds: [NowActionEngine.Kind] = [
            .weighIn(beforeBreakfast: false), .checkIn, .workout(nil), .closeDay,
            .protein(grams: 40), .resumeWorkout, .beforeLeaving(box: "Lax", leaveMinute: 13 * 60),
        ]
        for kind in kinds {
            XCTAssertNil(NowWidgetDoneEngine.doneAction(for: due(kind), context: withUsualLunch), "\(kind)")
        }
    }

    func test_laterItemWithATime_getsNoButton() {
        let later = NowActionEngine.Action(kind: .meal(.lunch, box: "Lax", beforeDose: false), isDue: false, minute: 12 * 60 + 30)
        XCTAssertNil(NowWidgetDoneEngine.doneAction(for: later, context: withUsualLunch))
    }

    func test_settingOff_noButtonAnywhere() {
        XCTAssertNil(NowWidgetDoneEngine.doneAction(for: due(.water, minute: nil), context: .off))
        XCTAssertNil(NowWidgetDoneEngine.doneAction(for: due(.meal(.lunch, box: "Lax", beforeDose: false)), context: .off))
    }

    // MARK: - Snapshot

    func test_snapshot_carriesTheActionOnTheDueLunch() {
        let input = NowActionEngine.Input(
            checkedIn: true,
            weighedIn: true,
            loggedMeals: [.breakfast],
            mealMinutes: [.breakfast: 8 * 60 + 30, .lunch: 12 * 60 + 30, .dinner: 19 * 60],
            waterDone: true
        )
        let snapshot = NowWidgetPublisher.snapshot(for: input, on: dec15(11), actions: withUsualLunch, calendar: calendar)
        XCTAssertNil(snapshot.item(at: dec15(11))?.doneAction, "lunch at 12:30 is still ahead")
        XCTAssertEqual(snapshot.item(at: dec15(12, 15))?.doneAction, NowWidgetSnapshot.DoneAction(kind: .usualMeal, entity: "lunch"))
        let off = NowWidgetPublisher.snapshot(for: input, on: dec15(11), calendar: calendar)
        XCTAssertFalse(off.items.contains { $0.doneAction != nil })
    }

    func test_snapshotWrittenBeforeDoneActions_decodesWithoutOne() throws {
        let json = #"{"items":[{"isDone":false,"isDue":true,"isSensitive":false,"startsAt":"2026-12-15T11:00:00Z","systemImage":"fork.knife","title":"Log lunch"}],"validUntil":"2026-12-16T11:00:00Z"}"#
        let snapshot = try NowWidgetSnapshot.decoded(from: Data(json.utf8))
        XCTAssertEqual(snapshot.items.count, 1)
        XCTAssertNil(snapshot.items.first?.doneAction)
    }

    func test_actionFromALaterBuild_isDroppedNotTheSnapshot() throws {
        let json = #"{"items":[{"doneAction":{"kind":"stretch"},"isDue":true,"isSensitive":false,"startsAt":"2026-12-15T11:00:00Z","systemImage":"fork.knife","title":"Log lunch"}],"validUntil":"2026-12-16T11:00:00Z"}"#
        let snapshot = try NowWidgetSnapshot.decoded(from: Data(json.utf8))
        XCTAssertEqual(snapshot.items.first?.title, "Log lunch")
        XCTAssertNil(snapshot.items.first?.doneAction)
    }

    func test_doneAction_roundTrips() throws {
        let item = NowWidgetSnapshot.Item(
            startsAt: dec15(12), title: "Log lunch", detail: nil, systemImage: "fork.knife",
            isDue: true, isSensitive: false,
            doneAction: NowWidgetSnapshot.DoneAction(kind: .prepBox, entity: "lunch")
        )
        let snapshot = NowWidgetSnapshot(items: [item], validUntil: dec15(12, day: 16))
        XCTAssertEqual(try NowWidgetSnapshot.decoded(from: snapshot.encoded()), snapshot)
    }

    // MARK: - Double taps

    func test_secondTapTheSameDay_isRefused() throws {
        let store = try defaults("twice")
        let lunch = NowWidgetSnapshot.DoneAction(kind: .usualMeal, entity: "lunch")

        let first = NowWidgetDoneMarks.record(lunch, at: dec15(12), defaults: store, calendar: calendar)
        let second = NowWidgetDoneMarks.record(lunch, at: dec15(12, 0), defaults: store, calendar: calendar)
        let evening = NowWidgetDoneMarks.record(lunch, at: dec15(19), defaults: store, calendar: calendar)

        XCTAssertTrue(first)
        XCTAssertFalse(second)
        XCTAssertFalse(evening)
    }

    func test_nextDay_theSameItemCanBeDoneAgain() throws {
        let store = try defaults("nextDay")
        let breakfast = NowWidgetSnapshot.DoneAction(kind: .usualMeal, entity: "breakfast")

        XCTAssertTrue(NowWidgetDoneMarks.record(breakfast, at: dec15(8), defaults: store, calendar: calendar))
        XCTAssertTrue(NowWidgetDoneMarks.record(breakfast, at: dec15(8, day: 16), defaults: store, calendar: calendar))
        XCTAssertEqual(NowWidgetDoneMarks.load(defaults: store).count, 1, "yesterday's mark is dropped")
    }

    func test_tapThatLoggedNothing_canBeTappedAgain() throws {
        let store = try defaults("unmark")
        let box = NowWidgetSnapshot.DoneAction(kind: .prepBox, entity: "dinner")

        XCTAssertTrue(NowWidgetDoneMarks.record(box, at: dec15(19), defaults: store, calendar: calendar))
        NowWidgetDoneMarks.unmark(box, at: dec15(19), defaults: store, calendar: calendar)

        XCTAssertTrue(NowWidgetDoneMarks.record(box, at: dec15(19, 5), defaults: store, calendar: calendar))
    }

    func test_water_comesBackAfterTheCooldown() {
        let water = NowWidgetSnapshot.DoneAction(kind: .water, entity: nil)
        let marks = NowWidgetDoneMarks.marking(water, at: dec15(15), in: [:], calendar: calendar) ?? [:]

        XCTAssertTrue(NowWidgetDoneMarks.isMarked(water, at: dec15(15, 9), in: marks, calendar: calendar))
        XCTAssertNil(NowWidgetDoneMarks.marking(water, at: dec15(15, 1), in: marks, calendar: calendar))
        XCTAssertFalse(NowWidgetDoneMarks.isMarked(water, at: dec15(15, 10), in: marks, calendar: calendar))
        XCTAssertEqual(NowWidgetDoneMarks.expiries(marks), [dec15(15, 10)])
    }

    func test_dayKey_followsTheCalendarsZone() {
        let dose = NowWidgetSnapshot.DoneAction(kind: .dose, entity: "A")
        // 23:30 in Stockholm is 22:30 UTC, still the 15th either way; 00:30 is the 16th here.
        XCTAssertEqual(NowWidgetDoneMarks.key(dose, at: dec15(23, 30), calendar: calendar), "dose.A@2026-12-15")
        XCTAssertEqual(NowWidgetDoneMarks.key(dose, at: dec15(0, 30, day: 16), calendar: calendar), "dose.A@2026-12-16")
    }

    func test_mealInbox_keepsOneSlotPerItemAndEmpties() throws {
        let store = try defaults("inbox")
        let lunch = NowWidgetSnapshot.DoneAction(kind: .prepBox, entity: "lunch")
        let dinner = NowWidgetSnapshot.DoneAction(kind: .usualMeal, entity: "dinner")

        PendingNowMealStore.enqueue(lunch, at: dec15(12), defaults: store, calendar: calendar)
        PendingNowMealStore.enqueue(lunch, at: dec15(12, 1), defaults: store, calendar: calendar)
        PendingNowMealStore.enqueue(dinner, at: dec15(19), defaults: store, calendar: calendar)

        XCTAssertEqual(PendingNowMealStore.drain(defaults: store), [
            PendingNowMealStore.Press(action: lunch, pressedAt: dec15(12, 1)),
            PendingNowMealStore.Press(action: dinner, pressedAt: dec15(19)),
        ])
        XCTAssertEqual(PendingNowMealStore.drain(defaults: store), [])
    }
}
