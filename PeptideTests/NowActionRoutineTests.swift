import XCTest
@testable import Peptide

/// Habits and supplements as the Now item: due only around their time,
/// and never ahead of a meal, a dose or the protein left.
final class NowActionRoutineTests: XCTestCase {

    private let stretch = NowActionEngine.OpenHabit(id: UUID(), name: "Stretch", minute: 15 * 60, isCountable: false)

    private func at(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

    /// A rest day with every meal, the weigh-in and the check-in done.
    private func quietDay(
        logged: Set<MealCategory> = [.breakfast, .lunch, .dinner],
        protein: Int? = nil,
        supplements: [NowActionEngine.OpenSupplement] = [],
        habits: [NowActionEngine.OpenHabit] = []
    ) -> NowActionEngine.Input {
        NowActionEngine.Input(
            checkedIn: true,
            weighedIn: true,
            loggedMeals: logged,
            mealMinutes: [.breakfast: at(8, 30), .lunch: at(12, 30), .dinner: at(19)],
            weighInMinute: at(7, 30),
            proteinRemainingG: protein,
            waterDone: true,
            openSupplements: supplements,
            openHabits: habits
        )
    }

    private func kinds(_ input: NowActionEngine.Input, _ minute: Int) -> [NowActionEngine.Kind] {
        NowActionEngine.actions(input, minute: minute).map(\.kind)
    }

    private func habitKind(_ habit: NowActionEngine.OpenHabit) -> NowActionEngine.Kind {
        .habit(id: habit.id, name: habit.name, isCountable: habit.isCountable)
    }

    // MARK: - Habits

    func test_habitAtItsTime_withNothingElseDue_isTheNowItem() {
        let first = NowActionEngine.actions(quietDay(habits: [stretch]), minute: at(15)).first
        XCTAssertEqual(first?.kind, habitKind(stretch))
        XCTAssertEqual(first?.isDue, true)
    }

    func test_habitBeforeItsWindow_isNotShown() {
        XCTAssertFalse(kinds(quietDay(habits: [stretch]), at(14, 20)).contains(habitKind(stretch)))
    }

    func test_habitPastItsWindow_isNotShown() {
        XCTAssertFalse(kinds(quietDay(habits: [stretch]), at(15, 45)).contains(habitKind(stretch)))
    }

    func test_habitAndLunchDue_lunchLeads() {
        let lunchHabit = NowActionEngine.OpenHabit(id: UUID(), name: "Walk", minute: at(12), isCountable: false)
        let shown = kinds(quietDay(logged: [.breakfast, .dinner], habits: [lunchHabit]), at(12, 10))
        XCTAssertEqual(shown.first, .meal(.lunch, box: nil, beforeDose: false))
        XCTAssertEqual(shown.dropFirst().first, habitKind(lunchHabit))
    }

    func test_habitAndProteinDue_proteinLeads() {
        let evening = NowActionEngine.OpenHabit(id: UUID(), name: "Read", minute: at(20), isCountable: false)
        let shown = kinds(quietDay(protein: 40, habits: [evening]), at(20, 5))
        XCTAssertEqual(shown.first, .protein(grams: 40))
        XCTAssertTrue(shown.contains(habitKind(evening)))
    }

    func test_manyRoutinesDue_onlyOneTakesARow_andDinnerKeepsItsPlace() {
        let walk = NowActionEngine.OpenHabit(id: UUID(), name: "Walk", minute: at(18), isCountable: false)
        let read = NowActionEngine.OpenHabit(id: UUID(), name: "Read", minute: at(18, 10), isCountable: false)
        let zinc = NowActionEngine.OpenSupplement(id: UUID(), name: "Zinc", minute: at(18, 5))
        let shown = kinds(quietDay(logged: [.breakfast, .lunch], supplements: [zinc], habits: [walk, read]), at(18, 10))
        XCTAssertEqual(shown.first, habitKind(walk))
        XCTAssertEqual(shown.dropFirst().first, .meal(.dinner, box: nil, beforeDose: false))
        XCTAssertEqual(shown.count, 2)
    }

    // MARK: - Supplements

    func test_supplementsOfOneMoment_shareOneRow() {
        let fishOil = NowActionEngine.OpenSupplement(id: UUID(), name: "Fish oil", minute: at(8))
        let creatine = NowActionEngine.OpenSupplement(id: UUID(), name: "Creatine", minute: at(8, 15))
        let shown = kinds(quietDay(supplements: [fishOil, creatine]), at(8, 20))
        XCTAssertEqual(shown.first, .supplements(ids: [fishOil.id, creatine.id], names: ["Fish oil", "Creatine"], minute: at(8, 15)))
    }

    func test_supplementsOfAnEarlierMoment_stayOutOfTheRow() {
        let early = NowActionEngine.OpenSupplement(id: UUID(), name: "Iron", minute: at(7, 30))
        let later = NowActionEngine.OpenSupplement(id: UUID(), name: "Creatine", minute: at(8, 15))
        let shown = kinds(quietDay(supplements: [early, later]), at(8))
        XCTAssertEqual(shown.first, .supplements(ids: [later.id], names: ["Creatine"], minute: at(8, 15)))
    }

    func test_noSupplementsDue_noRow() {
        let evening = NowActionEngine.OpenSupplement(id: UUID(), name: "Magnesium", minute: at(21))
        XCTAssertTrue(kinds(quietDay(supplements: [evening]), at(15)).isEmpty)
    }

    // MARK: - Widget Done

    func test_widgetDone_yesNoHabit_ticksTheHabit() {
        let action = NowActionEngine.Action(kind: habitKind(stretch), isDue: true, minute: nil)
        XCTAssertEqual(
            NowWidgetDoneEngine.doneAction(for: action, context: NowWidgetDoneEngine.Context()),
            NowWidgetSnapshot.DoneAction(kind: .habit, entity: stretch.id.uuidString)
        )
    }

    func test_widgetDone_countableHabit_getsNoButton() {
        let water = NowActionEngine.OpenHabit(id: UUID(), name: "Glasses", minute: at(15), isCountable: true)
        let action = NowActionEngine.Action(kind: habitKind(water), isDue: true, minute: nil)
        XCTAssertNil(NowWidgetDoneEngine.doneAction(for: action, context: NowWidgetDoneEngine.Context()))
    }

    func test_widgetDone_supplements_areKeyedByTheirMoment() {
        let action = NowActionEngine.Action(kind: .supplements(ids: [UUID()], names: ["Creatine"], minute: at(8, 15)), isDue: true, minute: nil)
        XCTAssertEqual(
            NowWidgetDoneEngine.doneAction(for: action, context: NowWidgetDoneEngine.Context()),
            NowWidgetSnapshot.DoneAction(kind: .supplements, entity: "495")
        )
    }

    func test_setting_unset_defaultsOn() throws {
        let suite = "NowActionRoutineTests.unset"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        XCTAssertTrue(NowInputEngine.showsRoutines(defaults: defaults))
    }
}
