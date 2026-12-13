import Foundation
import WidgetKit

/// Applies the Now widget's Done taps on a meal, the way the meal
/// reminder's "Log my usual" and "Eat a prep box" actions do, and says
/// what was logged. Water and doses go through their own inboxes.
@MainActor
enum NowWidgetDoneProcessor {
    /// The work after the last drain, kept so the widget's intent can
    /// wait for it even when the launch drain took the tap first.
    private static var followUp: Task<Void, Never>?

    @discardableResult
    static func drainPendingMeals(into store: DataStore) -> Task<Void, Never>? {
        let presses = PendingNowMealStore.drain()
        guard !presses.isEmpty else { return followUp }
        let previous = followUp
        followUp = Task {
            await previous?.value
            for press in presses {
                let logged = await apply(press, in: store)
                guard !logged else { continue }
                // Nothing was logged: the widget offers the button again.
                NowWidgetDoneMarks.unmark(press.action, at: press.pressedAt)
                WidgetCenter.shared.reloadTimelines(ofKind: NowWidgetSnapshot.widgetKind)
            }
            await DailyReminderScheduler.reconcile(dataStore: store)
        }
        return followUp
    }

    /// Whether the slot's meal is in after the press.
    private static func apply(_ press: PendingNowMealStore.Press, in store: DataStore) async -> Bool {
        guard let category = press.action.entity.flatMap(MealCategory.init(rawValue:)) else { return false }
        switch press.action.kind {
        case .usualMeal:
            let copies = store.repeatMeals(category, from: press.pressedAt)
            // iOS may suspend the app once the intent returns.
            store.flushPendingSave()
            if !copies.isEmpty {
                await NotificationDelegate.reportRepeatedMeals(copies, category: category)
                return true
            }
            // Logged in Atlas since the widget offered it: nothing to say.
            guard store.mealEntries(for: press.pressedAt).contains(where: { $0.category == category }) else {
                await NotificationDelegate.reportNothingToRepeat(category)
                return false
            }
            return true
        case .prepBox:
            // Logged in Atlas or from a reminder since the widget offered
            // it: a second meal would also use up a box.
            if store.mealEntries(for: press.pressedAt).contains(where: { $0.category == category }) { return true }
            guard let entry = NotificationDelegate.eatPrepBox(as: category, dataStore: store) else {
                await NotificationDelegate.reportNoBox()
                return false
            }
            await NotificationDelegate.reportBoxEaten(entry)
            return true
        case .water, .dose, .supplements, .habit:
            return true
        }
    }
}
