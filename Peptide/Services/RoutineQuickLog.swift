import Foundation
@preconcurrency import UserNotifications
import WidgetKit

/// Checks off supplements and habits from outside the app: the Control
/// Center controls and their Shortcuts actions. Same rules as the
/// reminders' "Taken" and "Done" buttons: never un-checks, never logs
/// twice.
@MainActor
enum RoutineQuickLog {
    enum SupplementsResult: Equatable {
        case taken([String])
        case alreadyTaken
        case nothingDue
    }

    enum HabitResult: Equatable {
        case done(String)
        case counted(String, value: Int, target: Int)
        case alreadyDone(String)
        case missing
    }

    /// Checks off what `SupplementDueEngine` finds due at `pressedAt`.
    static func markSupplementsTaken(in store: DataStore, at pressedAt: Date) async -> SupplementsResult {
        let calendar = Calendar.current
        // A reminder that just rang names its supplements exactly, even
        // when the daily reminder cap moved it to another moment.
        if let rang = await supplementsJustRung(in: store, before: pressedAt, calendar: calendar) {
            let open = rang.filter { !SupplementEngine.isTaken($0, on: pressedAt, calendar: calendar) }
            guard !open.isEmpty else { return .alreadyTaken }
            return await take(open, in: store, at: pressedAt)
        }
        let selection = SupplementDueEngine.selection(
            supplementsAsTheyRing(in: store, on: pressedAt, calendar: calendar),
            now: pressedAt,
            calendar: calendar,
            isTrainingOff: DailyReminderScheduler.isTrainingOffToday(pressedAt, dataStore: store, calendar: calendar)
        )
        switch selection {
        case .due(let supplements):
            return await take(supplements, in: store, at: pressedAt)
        case .alreadyTaken:
            return .alreadyTaken
        case .nothingDue:
            return .nothingDue
        }
    }

    private static func take(_ supplements: [Supplement], in store: DataStore, at pressedAt: Date) async -> SupplementsResult {
        for supplement in supplements {
            store.toggleSupplement(id: supplement.id, on: pressedAt)
        }
        // iOS may suspend the app once the intent returns, before the
        // debounced save lands.
        store.flushPendingSave()
        await DailyReminderScheduler.reconcile(dataStore: store)
        return .taken(supplements.map(\.name))
    }

    /// How long after a supplement reminder rang a press still means
    /// "the ones it just named".
    static let justRungWindow: TimeInterval = 3 * 60 * 60

    /// The supplements named by the latest supplement reminder delivered
    /// today within `justRungWindow` before the press, or nil when none.
    private static func supplementsJustRung(in store: DataStore, before pressedAt: Date, calendar: Calendar) async -> [Supplement]? {
        let latest = await UNUserNotificationCenter.current().deliveredNotifications()
            .filter { delivered in
                delivered.date <= pressedAt
                    && pressedAt.timeIntervalSince(delivered.date) <= justRungWindow
                    && calendar.isDate(delivered.date, inSameDayAs: pressedAt)
                    && !((delivered.request.content.userInfo["supplementIds"] as? [String]) ?? []).isEmpty
            }
            .max { $0.date < $1.date }
        guard let ids = latest?.request.content.userInfo["supplementIds"] as? [String] else { return nil }
        let named = store.profile.supplements.filter { ids.contains($0.id.uuidString) }
        return named.isEmpty ? nil : named
    }

    /// The supplements with each time moved to where its reminder rings
    /// that day, so a press when work pulled breakfast earlier finds the
    /// breakfast ones due. The Now row reads them the same way.
    static func supplementsAsTheyRing(in store: DataStore, on day: Date, calendar: Calendar) -> [Supplement] {
        let profile = store.profile
        let times = SupplementPlanEngine.Times(
            settings: DailyReminderSettings.load(training: profile.trainingPreferences),
            bedtime: SupplementPlanEngine.bedtime(
                work: profile.workSchedule, tonight: day, calendar: calendar,
                closed: EveningClose.closed(on: day, calendar: calendar)
            )
        )
        return profile.supplements.map { supplement in
            var moved = supplement
            if let minute = SupplementEngine.firedMinute(
                supplement, on: day, times: times, work: profile.workSchedule, calendar: calendar
            ) {
                moved.minuteOfDay = minute
            }
            return moved
        }
    }

    /// One tap on the habit for `pressedAt`'s day, as its reminder's Done
    /// does: ticks a yes/no habit, adds one to a count. A habit already
    /// done that day is left alone, so a second press can't undo it.
    static func markHabitDone(_ habitID: UUID, in store: DataStore, at pressedAt: Date) async -> HabitResult {
        guard let habit = store.activeHabits.first(where: { $0.id == habitID }) else { return .missing }
        let entries = store.profile.habitEntries
        guard !HabitsService.summary(for: habit, entries: entries, on: pressedAt).isCompletedToday else {
            return .alreadyDone(habit.name)
        }
        store.toggleHabitEntry(habitId: habitID, on: pressedAt)
        store.flushPendingSave()
        await store.rescheduleHabitReminders()
        let summary = HabitsService.summary(for: habit, entries: store.profile.habitEntries, on: pressedAt)
        guard habit.isCountable, !summary.isCompletedToday else { return .done(habit.name) }
        return .counted(habit.name, value: summary.todayValue, target: summary.todayTarget)
    }

    // MARK: - Control presses

    /// The notice after the last supplements press, kept so the control's
    /// intent can wait for it even when the launch drain took the press.
    private static var supplementsFollowUp: Task<Void, Never>?
    private static var habitsFollowUp: Task<Void, Never>?

    /// Applies the supplements control's queued press and says what it
    /// did: the control itself shows nothing after a press.
    @discardableResult
    static func drainPendingSupplements(into store: DataStore) -> Task<Void, Never>? {
        guard let pressedAt = PendingSupplementsTakenStore.drain() else { return supplementsFollowUp }
        let previous = supplementsFollowUp
        supplementsFollowUp = Task {
            await previous?.value
            let result = await markSupplementsTaken(in: store, at: pressedAt)
            await NotificationDelegate.reportSupplementsTaken(result)
        }
        return supplementsFollowUp
    }

    /// Applies every queued "Habit done" press, then says what each did.
    @discardableResult
    static func drainPendingHabits(into store: DataStore) -> Task<Void, Never>? {
        let presses = PendingHabitDoneStore.drain()
        guard !presses.isEmpty else { return habitsFollowUp }
        let previous = habitsFollowUp
        habitsFollowUp = Task {
            await previous?.value
            for press in presses {
                let result = await markHabitDone(press.habitID, in: store, at: press.pressedAt)
                await NotificationDelegate.reportHabitDone(result)
            }
        }
        return habitsFollowUp
    }

    // MARK: - Habit picker

    /// Publishes the habit list the control's picker reads, and refreshes
    /// the controls when a habit was added, renamed or removed.
    static func publishHabits(_ habits: [Habit]) {
        let items = habits.map { HabitControlCatalog.Item(id: $0.id, name: $0.name, symbol: $0.iconSymbol) }
        guard HabitControlCatalog.publish(items) else { return }
        ControlCenter.shared.reloadControls(ofKind: HabitControlCatalog.controlKind)
    }
}
