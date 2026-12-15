import XCTest
@testable import Peptide

/// Pins what Siri says for "How's my streak?".
final class ShowStreakIntentTests: XCTestCase {

    private func readout(
        habitStreak: Int = 0,
        habitBest: Int = 0,
        tracksDoses: Bool = true,
        doseStreak: Int = 0,
        doseBest: Int = 0,
        mealStreak: Int = 0,
        mealBest: Int = 0
    ) -> String {
        var resource = ShowStreakIntent.readout(ShowStreakIntent.Snapshot(
            habitStreak: habitStreak,
            habitBest: habitBest,
            tracksDoses: tracksDoses,
            doseStreak: doseStreak,
            doseBest: doseBest,
            mealStreak: mealStreak,
            mealBest: mealBest
        ))
        // The assertions read English words; pin it over the host's language.
        resource.locale = Locale(identifier: "en")
        return String(localized: resource)
    }

    func test_noProtocols_omitsTheDoseLine() {
        let spoken = readout(tracksDoses: false, mealStreak: 4)
        XCTAssertFalse(spoken.localizedCaseInsensitiveContains("dose"), spoken)
        XCTAssertTrue(spoken.contains("4"), spoken)
    }

    func test_lapsedMealStreak_saysTheBestInDays() {
        let spoken = readout(tracksDoses: false, mealBest: 12)
        XCTAssertTrue(spoken.contains("12"), spoken)
        XCTAssertTrue(spoken.contains("days"), spoken)
    }

    func test_lapsedDoseStreak_saysTheBest() {
        let spoken = readout(doseBest: 9)
        XCTAssertTrue(spoken.contains("9"), spoken)
    }

    func test_nothingToReport_stillAnswers() {
        XCTAssertFalse(readout(tracksDoses: false).isEmpty)
    }

    func test_habitsOnly_saysTheHabitStreak() {
        let spoken = readout(habitStreak: 20, habitBest: 20, tracksDoses: false)
        XCTAssertTrue(spoken.contains("20"), spoken)
        XCTAssertTrue(spoken.localizedCaseInsensitiveContains("habit"), spoken)
    }

    func test_lapsedHabitStreak_saysTheBest() {
        let spoken = readout(habitBest: 14, tracksDoses: false)
        XCTAssertTrue(spoken.contains("14"), spoken)
    }

    func test_habitDoseAndMeal_readsAllThree() {
        let spoken = readout(habitStreak: 5, doseStreak: 6, mealStreak: 7)
        XCTAssertTrue(spoken.contains("5"), spoken)
        XCTAssertTrue(spoken.contains("6"), spoken)
        XCTAssertTrue(spoken.contains("7"), spoken)
    }

    /// Siri reads `DataStore.currentHabitStreak`; a routine pause must not
    /// break it, as it doesn't in Habits and Progress.
    @MainActor
    func test_showStreak_pausedDays_keepHabitStreak() {
        SwiftDataRepository.shared.configureForTesting()
        let store = DataStore(seedSampleData: false)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        func day(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: -offset, to: today) ?? today
        }
        let habit = Habit(
            name: "Walk", iconSymbol: "figure.walk", tintHex: 0x5BC489, createdAt: .distantPast
        )
        store.profile.habits = [habit]
        store.profile.habitEntries = [0, 3, 4].map { HabitEntry(habitId: habit.id, date: day($0)) }
        store.profile.routinePause = RoutinePause(
            reason: .sick,
            start: day(2),
            resumeAt: day(0),
            dayKeys: [DayKey.compact(day(1), calendar: calendar), DayKey.compact(day(2), calendar: calendar)],
            updatedAt: day(2)
        )

        XCTAssertEqual(store.currentHabitStreak, 3)
    }
}
