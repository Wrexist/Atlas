import XCTest
@testable import Peptide

final class ReminderBudgetEngineTests: XCTestCase {
    private typealias Item = ReminderBudgetEngine.Item
    private typealias Trigger = ReminderTriggerEngine.Trigger

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }()

    /// Monday 7 December 2026, 06:00 in Stockholm.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 6))!
    }

    private let monday = 2
    private let wednesday = 4
    private let thursday = 5

    private func minute(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

    /// Weigh-in, three meals: four fixed moments on `weekday`.
    private func anchors(on weekday: Int) -> [Item] {
        [
            Item(priority: .weighIn, weekday: weekday, minute: minute(7, 30)),
            Item(priority: .meal, weekday: weekday, minute: minute(8, 30)),
            Item(priority: .meal, weekday: weekday, minute: minute(12, 30)),
            Item(priority: .meal, weekday: weekday, minute: minute(19)),
        ]
    }

    // MARK: - Daily cap

    func test_capOff_returnsEmptyPlan() {
        let items = anchors(on: monday) + [Item(priority: .habit, weekday: monday, minute: minute(21))]
        XCTAssertEqual(ReminderBudgetEngine.plan(items, cap: nil), .off)
    }

    func test_underTheCap_nothingMoves() {
        let items = anchors(on: monday) + [Item(priority: .habit, weekday: monday, minute: minute(21))]
        let plan = ReminderBudgetEngine.plan(items, cap: 5)
        XCTAssertTrue(plan.targets.isEmpty)
        XCTAssertEqual(plan.moments[monday], 5)
    }

    func test_pastTheCap_lowerPriorityMergesIntoNearestMoment() {
        let supplement = Item(priority: .supplement, weekday: monday, minute: minute(10))
        let habit = Item(priority: .habit, weekday: monday, minute: minute(21))
        let plan = ReminderBudgetEngine.plan(anchors(on: monday) + [habit, supplement], cap: 5)
        // The supplement outranks the habit and takes the fifth moment.
        XCTAssertNil(plan.targets[supplement])
        XCTAssertEqual(plan.targets[habit], minute(19))
        XCTAssertEqual(plan.moments[monday], 5)
    }

    func test_capIsPerWeekday() {
        let mondayHabit = Item(priority: .habit, weekday: monday, minute: minute(21))
        let thursdayHabit = Item(priority: .habit, weekday: thursday, minute: minute(21))
        let items = anchors(on: monday) + [mondayHabit, Item(priority: .supplement, weekday: monday, minute: minute(10)), thursdayHabit]
        let plan = ReminderBudgetEngine.plan(items, cap: 5)
        XCTAssertEqual(plan.targets[mondayHabit], minute(19))
        XCTAssertNil(plan.targets[thursdayHabit])
        XCTAssertEqual(plan.moments[thursday], 1)
    }

    func test_dosesAreNeverCountedMovedOrJoined_evenFarAboveTheCap() {
        let doses = (0..<30).map { Item(priority: .dose, weekday: monday, minute: minute(6) + $0 * 30) }
        let habit = Item(priority: .habit, weekday: monday, minute: minute(22))
        let plan = ReminderBudgetEngine.plan(doses + [habit], cap: 4)
        XCTAssertTrue(plan.targets.isEmpty, "Doses never move and the lone habit is under the cap")
        XCTAssertEqual(plan.moments[monday], 1)
    }

    func test_fixedKindsAboveTheCap_areAllKept() {
        let workout = Item(priority: .workout, weekday: monday, minute: minute(17))
        let supplement = Item(priority: .supplement, weekday: monday, minute: minute(15))
        let plan = ReminderBudgetEngine.plan(anchors(on: monday) + [workout, supplement], cap: 4)
        XCTAssertEqual(plan.moments[monday], 5)
        XCTAssertEqual(plan.targets[supplement], minute(17))
        XCTAssertEqual(Set(plan.targets.keys), [supplement])
    }

    func test_mergeTarget_tieGoesToTheEarlierMoment() {
        let items = [
            Item(priority: .meal, weekday: monday, minute: minute(9)),
            Item(priority: .meal, weekday: monday, minute: minute(11)),
            Item(priority: .habit, weekday: monday, minute: minute(10)),
        ]
        let plan = ReminderBudgetEngine.plan(items, cap: 2)
        XCTAssertEqual(plan.targets[items[2]], minute(9))
    }

    func test_mergeTarget_skipsAMomentNextToADose() {
        let dinner = minute(19)
        let items = anchors(on: monday) + [
            Item(priority: .dose, weekday: monday, minute: dinner + 5),
            Item(priority: .habit, weekday: monday, minute: minute(21)),
        ]
        let plan = ReminderBudgetEngine.plan(items, cap: 4)
        XCTAssertEqual(plan.targets[items[5]], minute(12, 30))
    }

    func test_noMomentLeftToJoin_keepsItsOwnTimeOverTheCap() {
        let items = [
            Item(priority: .meal, weekday: monday, minute: minute(12)),
            Item(priority: .dose, weekday: monday, minute: minute(12, 5)),
            Item(priority: .habit, weekday: monday, minute: minute(21)),
        ]
        let plan = ReminderBudgetEngine.plan(items, cap: 1)
        XCTAssertTrue(plan.targets.isEmpty)
        XCTAssertEqual(plan.moments[monday], 2)
    }

    func test_reminderAtAMinuteThatAlreadyRings_joinsWithoutCounting() {
        let items = [
            Item(priority: .meal, weekday: monday, minute: minute(12, 30)),
            Item(priority: .supplement, weekday: monday, minute: minute(12, 30)),
            Item(priority: .habit, weekday: monday, minute: minute(20)),
        ]
        let plan = ReminderBudgetEngine.plan(items, cap: 2)
        XCTAssertTrue(plan.targets.isEmpty)
        XCTAssertEqual(plan.moments[monday], 2)
    }

    // MARK: - Work schedule one-shots

    func test_workMovedOneShot_countsOnItsOwnDayAtItsMovedTime() {
        let lunch = ReminderTriggerEngine.Slot(weekday: wednesday, hour: 12, minute: 30)
        let triggers = ReminderTriggerEngine.triggers(
            for: [lunch], now: now, calendar: calendar,
            isSkipped: { _ in false },
            moved: { calendar.date(bySettingHour: 14, minute: 0, second: 0, of: $0) }
        )
        XCTAssertEqual(triggers.map(\.repeats), [false])
        let items = ReminderBudgetEngine.items(for: triggers, priority: .meal, calendar: calendar)
        XCTAssertEqual(items, [Item(priority: .meal, weekday: wednesday, minute: minute(14))])
    }

    func test_workMovedLunch_pullsThatDaysHabitToItsMovedTime() {
        let habitMinute = minute(15)
        let weekdayLunch: (Int, Int) -> [Item] = { weekday, lunch in
            [
                Item(priority: .weighIn, weekday: weekday, minute: self.minute(7, 30)),
                Item(priority: .meal, weekday: weekday, minute: self.minute(8, 30)),
                Item(priority: .meal, weekday: weekday, minute: lunch),
                Item(priority: .meal, weekday: weekday, minute: self.minute(19)),
                Item(priority: .habit, weekday: weekday, minute: habitMinute),
            ]
        }
        let items = weekdayLunch(wednesday, minute(14)) + weekdayLunch(thursday, minute(12, 30))
        let plan = ReminderBudgetEngine.plan(items, cap: 4)
        XCTAssertEqual(plan.minute(for: .habit, weekday: wednesday, minute: habitMinute), minute(14))
        XCTAssertEqual(plan.minute(for: .habit, weekday: thursday, minute: habitMinute), minute(12, 30))
    }

    // MARK: - Applying the plan to triggers

    private func everyDay(at hour: Int, _ minute: Int = 0) -> [Trigger] {
        let slots = (1...7).map { ReminderTriggerEngine.Slot(weekday: $0, hour: hour, minute: minute) }
        return ReminderTriggerEngine.triggers(for: slots, now: now, calendar: calendar, isSkipped: { _ in false })
    }

    func test_capOff_triggersComeBackUnchanged() {
        let triggers = everyDay(at: 21)
        let items = anchors(on: monday) + ReminderBudgetEngine.items(for: triggers, priority: .habit, calendar: calendar)
        let applied = ReminderBudgetEngine.applied(
            triggers, priority: .habit, plan: ReminderBudgetEngine.plan(items, cap: nil), now: now, calendar: calendar
        )
        XCTAssertEqual(applied, triggers)
    }

    func test_everyDayRepeatMovedOnOneWeekday_splitsIntoWeeklyRepeatsThatKeepFiring() {
        let triggers = everyDay(at: 21)
        XCTAssertEqual(triggers.map(\.key), ["everyday"])
        let items = anchors(on: monday) + ReminderBudgetEngine.items(for: triggers, priority: .habit, calendar: calendar)
        let plan = ReminderBudgetEngine.plan(items, cap: 4)
        let applied = ReminderBudgetEngine.applied(triggers, priority: .habit, plan: plan, now: now, calendar: calendar)

        XCTAssertEqual(applied.count, 7)
        XCTAssertTrue(applied.allSatisfy(\.repeats))
        let mondayTrigger = applied.first { $0.components.weekday == monday }
        XCTAssertEqual(mondayTrigger?.components.hour, 19)
        XCTAssertEqual(applied.first { $0.components.weekday == thursday }?.components.hour, 21)
        // Never silent: one delivery a day for two weeks without a launch.
        XCTAssertEqual(applied.fireDates(after: now, days: 14, calendar: calendar).count, 14)
    }

    func test_everyDayRepeatMovedTheSameEveryDay_staysOneRequest() {
        let triggers = everyDay(at: 21)
        let items = (1...7).map { Item(priority: .meal, weekday: $0, minute: minute(19)) }
            + ReminderBudgetEngine.items(for: triggers, priority: .habit, calendar: calendar)
        let applied = ReminderBudgetEngine.applied(
            triggers, priority: .habit, plan: ReminderBudgetEngine.plan(items, cap: 1), now: now, calendar: calendar
        )
        XCTAssertEqual(applied.count, 1)
        XCTAssertEqual(applied.first?.key, "everyday")
        XCTAssertEqual(applied.first?.components.hour, 19)
        XCTAssertNil(applied.first?.components.weekday)
    }

    func test_oneShotMovedIntoThePast_keepsItsOwnTime() {
        let fire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now)!
        let oneShot = Trigger(
            key: "w\(monday)",
            components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire),
            repeats: false,
            nextFireDate: fire
        )
        let items = [
            Item(priority: .meal, weekday: monday, minute: minute(5)),
            Item(priority: .habit, weekday: monday, minute: minute(9)),
        ]
        let plan = ReminderBudgetEngine.plan(items, cap: 1)
        XCTAssertEqual(plan.targets[items[1]], minute(5))
        let applied = ReminderBudgetEngine.applied([oneShot], priority: .habit, plan: plan, now: now, calendar: calendar)
        XCTAssertEqual(applied, [oneShot])
    }

    func test_oneShotMovedLaterThatDay_ringsAtTheTarget() {
        let fire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now)!
        let oneShot = Trigger(
            key: "w\(monday)",
            components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire),
            repeats: false,
            nextFireDate: fire
        )
        let items = [
            Item(priority: .meal, weekday: monday, minute: minute(8, 30)),
            Item(priority: .habit, weekday: monday, minute: minute(9)),
        ]
        let applied = ReminderBudgetEngine.applied(
            [oneShot], priority: .habit, plan: ReminderBudgetEngine.plan(items, cap: 1), now: now, calendar: calendar
        )
        XCTAssertEqual(applied.first?.nextFireDate, calendar.date(bySettingHour: 8, minute: 30, second: 0, of: now))
        XCTAssertEqual(applied.first?.repeats, false)
    }

    // MARK: - Setting

    func test_capSetting_defaultsToOffAndRoundTrips() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ReminderBudgetEngineTests"))
        defaults.removePersistentDomain(forName: "ReminderBudgetEngineTests")
        var settings = DailyReminderSettings.load(training: nil, defaults: defaults)
        XCTAssertNil(settings.dailyCap)
        settings.dailyCap = 6
        settings.save(defaults: defaults)
        XCTAssertEqual(DailyReminderSettings.load(training: nil, defaults: defaults).dailyCap, 6)
        defaults.removePersistentDomain(forName: "ReminderBudgetEngineTests")
    }

    // MARK: - Pending guard

    func test_thirtyDoses_otherSourcesShrinkSoTheTotalStaysWithinTheLimit() {
        var pending: [ReminderBudgetEngine.Source: Int] = [.dose: 30, .external: 4]
        XCTAssertEqual(ReminderBudgetEngine.room(for: .daily, pending: pending), DailyReminderEngine.requestLimit)
        pending[.daily] = DailyReminderEngine.requestLimit
        XCTAssertEqual(ReminderBudgetEngine.room(for: .supplement, pending: pending), 5)
        pending[.supplement] = 5
        XCTAssertEqual(ReminderBudgetEngine.room(for: .habit, pending: pending), 0)
        XCTAssertEqual(pending.values.reduce(0, +), ReminderBudgetEngine.plannedLimit)
    }

    func test_doseRoom_yieldsOnlyToExternalRequests() {
        let pending: [ReminderBudgetEngine.Source: Int] = [.external: 4, .daily: 21, .supplement: 12, .habit: 26]
        XCTAssertEqual(ReminderBudgetEngine.room(for: .dose, pending: pending), 60)
        XCTAssertEqual(ReminderBudgetEngine.room(for: .dose, pending: [:]), 64)
    }

    func test_quietDay_habitsHaveRoomAndNothingIsEvicted() {
        let pending: [ReminderBudgetEngine.Source: Int] = [.dose: 19, .external: 6, .daily: 8, .supplement: 3]
        XCTAssertEqual(ReminderBudgetEngine.room(for: .habit, pending: pending), 24)
        XCTAssertTrue(ReminderBudgetEngine.evictions(pending: pending.merging([.habit: 4]) { $1 }).isEmpty)
    }

    func test_overTheLimit_evictsHabitsFirstAndNeverDoses() {
        let pending: [ReminderBudgetEngine.Source: Int] = [.dose: 30, .external: 4, .daily: 21, .supplement: 9, .habit: 16]
        XCTAssertEqual(ReminderBudgetEngine.evictions(pending: pending), [.habit: 16, .supplement: 4])
    }

    func test_dosesAloneOverTheLimit_evictEverythingElseButNoDoseOrExternal() {
        let pending: [ReminderBudgetEngine.Source: Int] = [.dose: 58, .external: 4, .daily: 3, .habit: 2]
        XCTAssertEqual(ReminderBudgetEngine.evictions(pending: pending), [.habit: 2, .daily: 3])
    }
}
