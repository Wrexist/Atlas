import XCTest
@testable import Peptide

/// Pins that a habit's past days keep the verdict they were logged under
/// when its target changes, and that a freeze from before a habit existed
/// can't stretch its streak.
final class HabitTargetHistoryTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }()

    /// Noon on 15 May 2026 in Stockholm.
    private var today: Date {
        calendar.date(from: DateComponents(year: 2026, month: 5, day: 15, hour: 12))!
    }

    private func day(_ offset: Int) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: -offset, to: today)!)
    }

    private func habit(target: Int?, createdAt: Date = .distantPast, id: UUID = UUID()) -> Habit {
        Habit(
            id: id,
            name: "Water",
            iconSymbol: "drop.fill",
            tintHex: 0x6B8AFF,
            schedule: .daily,
            targetValue: target,
            createdAt: createdAt
        )
    }

    private func entries(for habit: Habit, days: ClosedRange<Int>, value: Int, target: Int? = nil) -> [HabitEntry] {
        days.map { HabitEntry(habitId: habit.id, date: day($0), value: value, target: target, calendar: calendar) }
    }

    private func summary(_ habit: Habit, _ entries: [HabitEntry], frozen: Set<String> = []) -> HabitsService.Summary {
        HabitsService.summary(for: habit, entries: entries, frozenDayKeys: frozen, on: today, calendar: calendar)
    }

    func test_targetChange_keepsExistingStreak() {
        let boolean = habit(target: nil)
        let logged = entries(for: boolean, days: 1...5, value: 1)
        XCTAssertEqual(summary(boolean, logged).currentStreak, 5)

        let countable = habit(target: 8, id: boolean.id)
        let restamped = HabitsService.restampingTargets(
            logged, habitId: boolean.id, from: nil, to: 8, on: today, calendar: calendar
        )
        let result = summary(countable, restamped)

        XCTAssertEqual(result.currentStreak, 5)
        XCTAssertEqual(result.bestStreak, 5)
        XCTAssertEqual(result.totalCompletedDays, 5)
    }

    func test_targetRaise_judgesTodayOnNewTarget() {
        let old = habit(target: 8)
        let logged = entries(for: old, days: 0...2, value: 8, target: 8)
        let raised = habit(target: 10, id: old.id)
        let restamped = HabitsService.restampingTargets(
            logged, habitId: old.id, from: 8, to: 10, on: today, calendar: calendar
        )
        let result = summary(raised, restamped)

        XCTAssertFalse(result.isCompletedToday)
        XCTAssertEqual(result.todayTarget, 10)
        XCTAssertEqual(result.currentStreak, 2)
    }

    func test_targetLowered_keepsPartialPastDayPartial() {
        let old = habit(target: 8)
        let logged = entries(for: old, days: 1...1, value: 4)
        let lowered = habit(target: 4, id: old.id)
        let restamped = HabitsService.restampingTargets(
            logged, habitId: old.id, from: 8, to: 4, on: today, calendar: calendar
        )
        let cells = HabitsService.heatmap(for: lowered, entries: restamped, endDate: today, dayCount: 2, calendar: calendar)

        XCTAssertEqual(cells.first?.status, .partial(0.5))
    }

    func test_restampingTargets_leavesOtherHabitsUntouched() {
        let water = habit(target: nil)
        let other = habit(target: nil)
        let logged = entries(for: other, days: 1...1, value: 1)
        let restamped = HabitsService.restampingTargets(
            logged, habitId: water.id, from: nil, to: 8, on: today, calendar: calendar
        )

        XCTAssertNil(restamped.first?.target)
    }

    func test_currentStreak_ignoresFreezeBeforeCreation() {
        let fresh = habit(target: nil, createdAt: today)
        let logged = entries(for: fresh, days: 0...0, value: 1)
        let frozen: Set<String> = [StreakFreezeService.dayKey(for: day(1), calendar: calendar)]
        let result = summary(fresh, logged, frozen: frozen)

        XCTAssertEqual(result.currentStreak, 1)
        XCTAssertEqual(result.bestStreak, 1)
    }

    func test_canLog_lastWeek_isAllowed() {
        XCTAssertTrue(HabitsService.canLog(on: day(0), now: today, calendar: calendar))
        XCTAssertTrue(HabitsService.canLog(on: day(HabitsService.backfillDays), now: today, calendar: calendar))
    }

    func test_canLog_olderOrFutureDay_isRefused() {
        XCTAssertFalse(HabitsService.canLog(on: day(HabitsService.backfillDays + 1), now: today, calendar: calendar))
        XCTAssertFalse(HabitsService.canLog(on: day(-1), now: today, calendar: calendar))
    }
}
