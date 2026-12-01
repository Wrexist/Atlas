import SwiftUI

/// "Fasting since 20:00 · End fast at 08:30" after a meal with calories
/// is logged while a fast runs. The fast is left running until the user
/// taps: they may have logged a meal they ate before the fast started.
///
/// Shown only on the selected tab and once the sheet the meal was logged
/// in has closed, so its timer doesn't run out behind the sheet.
struct FastMealOfferToast: View {
    let tab: AppTab
    @Environment(AppState.self) private var appState
    @State private var store = FastingStore.shared
    /// The offer on screen, kept while the toast animates out after the
    /// store has cleared it.
    @State private var shown: FastingStore.MealOffer?

    var body: some View {
        SyncToast(
            isShowing: Binding(
                get: { store.activeMealOffer != nil && isUncovered },
                set: { if !$0 { store.dismissMealOffer() } }
            ),
            message: message,
            autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
            action: action,
            presentationID: store.mealOfferID
        )
        .onChange(of: store.activeMealOffer, initial: true) { _, offer in
            if let offer { shown = offer }
        }
    }

    private var isUncovered: Bool {
        appState.selectedTab == tab
            && appState.tabSheetOwners.isEmpty
            && appState.presentedQuickSheet == nil
    }

    private var message: LocalizedStringResource {
        guard let shown else { return "" }
        return "Fasting since \(time(shown.fastStartedAt))"
    }

    private var action: SyncToast.Action? {
        guard let shown else { return nil }
        return SyncToast.Action(label: "End fast at \(time(shown.mealAt))", systemImage: "fork.knife") {
            store.acceptMealOffer()
            Haptics.success()
        }
    }

    private func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
