import XCTest
@testable import Peptide

/// A personal goal as the Now item: only in a free gap that holds its
/// sitting, and always behind everything that is due.
final class NowActionGoalTests: XCTestCase {

    private let spanish = NowActionEngine.OpenGoal(id: UUID(), name: "Spanish", minutes: 20)
    private let evening = [17 * 60..<22 * 60]

    private func at(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

    /// A rest day with every meal, the weigh-in and the check-in done.
    private func quietDay(
        goals: [NowActionEngine.OpenGoal],
        windows: [Range<Int>],
        habits: [NowActionEngine.OpenHabit] = [],
        protein: Int? = nil,
        isPaused: Bool = false
    ) -> NowActionEngine.Input {
        NowActionEngine.Input(
            checkedIn: true,
            weighedIn: true,
            loggedMeals: [.breakfast, .lunch, .dinner],
            mealMinutes: [.breakfast: at(8, 30), .lunch: at(12, 30), .dinner: at(19)],
            weighInMinute: at(7, 30),
            proteinRemainingG: protein,
            waterDone: true,
            openHabits: habits,
            openGoals: goals,
            goalWindows: windows,
            isPaused: isPaused
        )
    }

    private func kinds(_ input: NowActionEngine.Input, _ minute: Int) -> [NowActionEngine.Kind] {
        NowActionEngine.actions(input, minute: minute).map(\.kind)
    }

    private func goalKind(_ goal: NowActionEngine.OpenGoal) -> NowActionEngine.Kind {
        .goal(id: goal.id, name: goal.name, minutes: goal.minutes)
    }

    func test_goalInAFreeGap_isTheNowItem() {
        let first = NowActionEngine.actions(quietDay(goals: [spanish], windows: evening), minute: at(18)).first

        XCTAssertEqual(first?.kind, goalKind(spanish))
        XCTAssertEqual(first?.isDue, true)
    }

    func test_goalOutsideEveryGap_isNotShown() {
        XCTAssertFalse(kinds(quietDay(goals: [spanish], windows: evening), at(15)).contains(goalKind(spanish)))
    }

    func test_goalThatDoesNotFitTheTimeLeft_isNotShown() {
        XCTAssertFalse(kinds(quietDay(goals: [spanish], windows: evening), at(21, 50)).contains(goalKind(spanish)))
    }

    func test_longGoalSkipped_forTheFirstOneThatFits() {
        let long = NowActionEngine.OpenGoal(id: UUID(), name: "Project", minutes: 90)

        let shown = kinds(quietDay(goals: [long, spanish], windows: evening), at(21))

        XCTAssertTrue(shown.contains(goalKind(spanish)))
        XCTAssertFalse(shown.contains(goalKind(long)))
    }

    func test_goalWaitsBehindADueMeal() {
        let input = quietDay(goals: [spanish], windows: [at(12)..<at(14)])
        var hungry = input
        hungry.loggedMeals = [.breakfast, .dinner]

        let shown = kinds(hungry, at(12, 40))

        XCTAssertEqual(shown.first, .meal(.lunch, box: nil, beforeDose: false))
        XCTAssertTrue(shown.contains(goalKind(spanish)))
    }

    func test_goalNeverSharesTheRowWithADueHabit() {
        let stretch = NowActionEngine.OpenHabit(id: UUID(), name: "Stretch", minute: at(18), isCountable: false)

        let shown = kinds(quietDay(goals: [spanish], windows: evening, habits: [stretch]), at(18, 5))

        XCTAssertEqual(shown, [.habit(id: stretch.id, name: "Stretch", isCountable: false)])
    }

    func test_goalForTheEvening_isNotOfferedInTheAfternoon() {
        let reading = NowActionEngine.OpenGoal(id: UUID(), name: "Read", minutes: 20, span: GoalTimeOfDay.evening.span)
        let input = quietDay(goals: [reading], windows: [at(12)..<at(22)])

        XCTAssertFalse(kinds(input, at(14)).contains(goalKind(reading)))
        XCTAssertTrue(kinds(input, at(19)).contains(goalKind(reading)))
    }

    func test_goalIsHeldByAPause() {
        XCTAssertFalse(kinds(quietDay(goals: [spanish], windows: evening, isPaused: true), at(18)).contains(goalKind(spanish)))
    }

    func test_goalDuringAnActiveWorkout_isNotShown() {
        var input = quietDay(goals: [spanish], windows: evening)
        input.workoutActive = true

        XCTAssertFalse(kinds(input, at(18)).contains(goalKind(spanish)))
    }
}
