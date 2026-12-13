import Foundation

/// Which Now items the widget's Done button finishes in one tap, and
/// with what. Only those that need no choice: the usual meal or the
/// planned prep box for a meal, a glass of water, a dose, the
/// supplements due, a yes/no habit. A countable habit, a scan, a
/// workout, a weight or the check-in open Atlas, as the widget always
/// did. Pure so every kind is pinned by a test.
enum NowWidgetDoneEngine {
    /// What the actions depend on beyond the Now action itself.
    struct Context: Equatable, Sendable {
        /// The "Done button in the widget" setting.
        var isEnabled = true
        /// Meal slots that have a usual meal to copy.
        var usualMeals: Set<MealCategory> = []

        static let off = Context(isEnabled: false)
    }

    /// The setting's `UserDefaults` key; on until turned off.
    static let settingKey = "nowWidgetDoneButton"

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: settingKey) as? Bool ?? true
    }

    /// The Done action for `action`, or nil when it gets no button. A
    /// later action shown with its time ("At 12:30") gets none: a tap
    /// would log it before its time.
    static func doneAction(for action: NowActionEngine.Action, context: Context) -> NowWidgetSnapshot.DoneAction? {
        guard context.isEnabled, action.isDue || action.minute == nil else { return nil }
        switch action.kind {
        case .water:
            return NowWidgetSnapshot.DoneAction(kind: .water, entity: nil)
        case .dose(_, let entryID):
            return NowWidgetSnapshot.DoneAction(kind: .dose, entity: entryID.uuidString)
        case .meal(let category, let box, _, _):
            return meal(category, box: box, context: context)
        case .eatNow(let box):
            return meal(.lunch, box: box, context: context)
        case .supplements(_, _, let minute):
            return NowWidgetSnapshot.DoneAction(kind: .supplements, entity: String(minute))
        case .habit(let id, _, false):
            return NowWidgetSnapshot.DoneAction(kind: .habit, entity: id.uuidString)
        default:
            return nil
        }
    }

    /// The box the row names, else the usual meal when there is one.
    private static func meal(_ category: MealCategory, box: String?, context: Context) -> NowWidgetSnapshot.DoneAction? {
        if box != nil {
            return NowWidgetSnapshot.DoneAction(kind: .prepBox, entity: category.rawValue)
        }
        guard category != .snack, context.usualMeals.contains(category) else { return nil }
        return NowWidgetSnapshot.DoneAction(kind: .usualMeal, entity: category.rawValue)
    }
}
