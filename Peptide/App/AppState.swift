import SwiftUI

/// One glass logged with a single tap, kept so its toast can undo it.
struct WaterGlassLog: Equatable {
    let id = UUID()
    let fluidOunces: Double
    let date: Date
}

enum AppTab: String, CaseIterable {
    /// Daily action hub — doses, meals, check-in. Was `.home`
    /// (renamed in Phase 32 to be verb-forward). `selectedTab`
    /// isn't currently persisted across launches, so no
    /// migration of the prior raw value is required.
    case today
    /// Workout planning + logging. Added in the training pivot —
    /// raw value is new so older builds that don't know about it
    /// simply fall back to `.today` when their persisted state
    /// reloads.
    case train
    /// Meal logging + macros + recipes. Promoted out of the Home
    /// section in the training pivot so food gets its own
    /// top-level surface alongside training.
    case meals
    /// Biology hub — biological-age estimate, HRV/RHR/Sleep
    /// baselines, lab markers, body composition. Replaces the
    /// prior `.insights` slot in the tab bar with a Bevel-style
    /// premium surface. The analytical / correlation content
    /// (compliance trends, HealthKit correlation, labs) now lives
    /// on the Biology and Today surfaces.
    case biology

    /// User-defined habits, streaks, and the Atlas Score. Promoted into
    /// the main tab bar (replacing the demoted Library) so daily habits
    /// lead the app. The peptide reference + Protocols now open as a modal
    /// (`showLibrary`) rather than a tab.
    case habits
}

@MainActor @Observable
final class AppState {
    var selectedTab: AppTab = .today
    /// Presents the Profile + settings sheet over whichever tab is
    /// active. Profile lost its tab slot in the training pivot; routing
    /// it through a shared flag lets every tab open it from a top-right
    /// avatar button instead of forcing the user back to Today.
    var showProfile = false
    /// Presents the demoted peptide Library (database + Protocols + AI
    /// research) as an app-level modal over whichever tab is active.
    /// Library lost its tab slot when Habits was promoted; call sites that
    /// historically did `selectedTab = .library` now set this (together
    /// with `pendingProtocolList` / `pendingProtocolDeepLink`, which
    /// `PeptideListView` still consumes on appear).
    var showLibrary = false
    /// When set, the Protocols tab pushes the matching protocol's detail view
    /// onto its navigation stack and then clears this value. Used by the
    /// profile customization sheet to deep-link from a stack row to that
    /// protocol's full detail screen.
    var pendingProtocolDeepLink: UUID?
    /// When set, the Meals tab opens the food library with the matching
    /// food pre-selected on the review screen. `HomeMealsSection`,
    /// mounted only on the Meals tab, clears the flag. Populated by the CoreSpotlight
    /// `NSUserActivity` handler so tapping a food result on the Home
    /// Screen's Spotlight pull-down lands the user directly on the
    /// log-this-food sheet, not just on the app's launch view.
    var pendingFoodLogID: FoodLogDeepLink?
    /// When true, the Biology tab opens the Labs view automatically
    /// on next appear and clears the flag. Used by Home's "latest lab"
    /// insight tap so the user lands one tap away from the trend
    /// chart inside the Biology surface.
    var pendingLabsOpen: Bool = false
    /// When true, the Meals tab pushes the fridge on next appear and
    /// clears the flag. Set by `peptidex://fridge`, the use-by
    /// reminder's link.
    var pendingFridgeOpen: Bool = false
    /// When set, the Home tab presents the matching `ProtocolEntry`'s
    /// dose-logging sheet automatically on next appear. Cleared the
    /// moment HomeView consumes it. Populated by the `peptidex://dose/<uuid>`
    /// deep-link handler so a tap on the Live Activity lands on the
    /// logging sheet in one bounce instead of dumping the user on the
    /// Home tab root and asking them to find the row.
    var pendingDoseLogEntryId: UUID?
    /// Set by the Sunday `peptidex://weekly/current` deep-link
    /// handler in `PeptideApp.onOpenURL`. HomeView consumes it on
    /// its next appear by pushing the matching detail view. Two-step
    /// (flag → consume) instead of pushing directly so the
    /// onOpenURL closure doesn't need a reference to HomeView's
    /// navigation path.
    var pendingWeeklyRecap: Bool = false
    /// Set by the evening close reminder: Today opens the close sheet and
    /// clears it.
    var pendingCloseDay = false
    /// When true, `PeptideListView` (the Library modal) presents
    /// `ProtocolListView` on next appear and clears the flag. Set
    /// alongside `showLibrary` by call sites that historically switched
    /// to the Library/Protocols tab — Home's cycle pill and the
    /// profile-stacks taps — so the user lands on the protocol list in
    /// one hop instead of the peptide reference root.
    var pendingProtocolList: Bool = false
    /// App-wide paywall, presented from the root over whichever tab is
    /// active. Set by the `atlas://pro` deep link, the one-time trial
    /// win-back, and Today's research-assistant row; cleared on dismiss.
    var presentedPaywall: PaywallSource?
    /// Set by `peptidex://quick/<action>` links; `PeptideApp` performs it
    /// through `QuickActionRouter` and clears it.
    var pendingQuickAction: QuickAction?
    /// Set by Today's short-workout row: the Train tab opens the
    /// session builder and clears it.
    var pendingSessionBuilder = false
    /// The muscle Today's plan picked, preselected in that builder.
    var pendingSessionBuilderFocus: SessionBuilderEngine.Target?
    /// The length Today's "Short version" asked that builder for.
    var pendingSessionBuilderMinutes: Int?
    /// Set by Today's goal row and a goal nudge: Habits opens on its Goals
    /// page and clears it.
    var pendingGoalsPage = false
    /// A glass the home-screen "Log water" shortcut logged; Today shows
    /// its confirmation with Undo and clears it.
    var pendingWaterToast: WaterGlassLog?
    /// The meal scanner or weight entry, opened by a quick action and
    /// presented from the root over whichever tab is active.
    var presentedQuickSheet: QuickActionSheet?
    /// Bumped each time a route lands on Today or Meals. Both tabs go
    /// back to today's date on it: a reminder, widget or link means now,
    /// and a past day left open since last night would log there.
    private(set) var todayRequest = 0

    /// Selects `tab` showing today rather than a browsed past day.
    func openOnToday(_ tab: AppTab) {
        selectedTab = tab
        todayRequest &+= 1
    }
    /// True while `ActiveWorkoutView` is on screen. It signals rest end
    /// itself, so the system banner for it is suppressed only then.
    var isActiveWorkoutVisible = false

    /// Bumped by `dismissModalsForRouting`; `PeptideApp` closes the
    /// What's New tour and travel prompt it owns. Both come back on their
    /// own: the tour until it is finished, the prompt on the next activation.
    private(set) var rootPromptDismissalRequest = 0
    /// Bumped when routing needs the workout cover out of the way;
    /// `TrainContainerView` minimizes it. The workout keeps running
    /// behind its resume banner.
    private(set) var minimizeActiveWorkoutRequest = 0
    /// Set while the workout cover `dismissModalsForRouting` minimized is
    /// still animating out. UIKit refuses a presentation during a
    /// dismissal, so `afterRoutingDismissals` holds the landing until
    /// `activeWorkoutCoverDidDismiss` reports the cover gone.
    @ObservationIgnored private var isMinimizingActiveWorkout = false
    /// Bumped by `dismissModalsForRouting`; every view marked
    /// `closesSheetsForRouting` closes the sheets it presents. Today and
    /// Meals own their sheets, and a root sheet can't present over them.
    private(set) var tabSheetDismissalRequest = 0
    /// The `closesSheetsForRouting` views presenting a sheet right now.
    /// Observed: a toast waits for the sheet it would hide behind.
    private(set) var tabSheetOwners: Set<UUID> = []
    /// Set while the sheets a route closed are still animating out.
    @ObservationIgnored private var isClosingTabSheets = false
    @ObservationIgnored private var tabSheetWait: Task<Void, Never>?
    /// How long a closed sheet takes to animate out. Tests shorten it.
    @ObservationIgnored var tabSheetSettleDelay: Duration = AppAnimation.sheetDismissDelay
    /// Longest a route waits for the views to report their sheets closed.
    /// A view torn down with its sheet up never reports, so its stale
    /// entry is dropped then instead of holding every later route.
    @ObservationIgnored var tabSheetReportTimeout: Duration = .seconds(1)
    @ObservationIgnored private var pendingLanding: (@MainActor () -> Void)?

    /// Closes the root-presented modals before a deep link, quick action
    /// or Spotlight tap navigates. A tab switch or a pending flag behind
    /// an open Profile sheet, Library cover, paywall, the workout cover
    /// or a root prompt happens out of sight, and the view that consumes
    /// the flag can't present over the modal. A route that lands on the
    /// workout itself keeps its cover up.
    func dismissModalsForRouting(keepingActiveWorkout: Bool = false) {
        showProfile = false
        showLibrary = false
        presentedQuickSheet = nil
        presentedPaywall = nil
        rootPromptDismissalRequest &+= 1
        if isActiveWorkoutVisible, !keepingActiveWorkout {
            isMinimizingActiveWorkout = true
            minimizeActiveWorkoutRequest &+= 1
        }
        tabSheetDismissalRequest &+= 1
        if !tabSheetOwners.isEmpty {
            isClosingTabSheets = true
            waitForTabSheets(.reports)
        }
    }

    /// Runs the part of a route that presents something (a sheet, a
    /// pending flag a view turns into one) once the workout cover and
    /// the tab sheets are gone; at once when nothing is closing. A newer
    /// route replaces one still waiting.
    func afterRoutingDismissals(_ land: @escaping @MainActor () -> Void) {
        if isMinimizingActiveWorkout || isClosingTabSheets {
            pendingLanding = land
        } else {
            land()
        }
    }

    /// Called by the workout cover's `onDismiss`.
    func activeWorkoutCoverDidDismiss() {
        isMinimizingActiveWorkout = false
        landIfDismissed()
    }

    /// Called by `closesSheetsForRouting` whenever its view starts or
    /// stops presenting a sheet.
    func reportTabSheet(_ owner: UUID, isPresented: Bool) {
        if isPresented {
            tabSheetOwners.insert(owner)
        } else {
            tabSheetOwners.remove(owner)
        }
        if isClosingTabSheets, tabSheetOwners.isEmpty {
            waitForTabSheets(.animation)
        }
    }

    private enum TabSheetWait { case reports, animation }

    /// Waits for the closing views to report, or for the last closed
    /// sheet to finish animating out, then lands the route.
    private func waitForTabSheets(_ stage: TabSheetWait) {
        tabSheetWait?.cancel()
        let delay = stage == .reports ? tabSheetReportTimeout : tabSheetSettleDelay
        tabSheetWait = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            if stage == .reports { self.tabSheetOwners.removeAll() }
            self.tabSheetWait = nil
            self.isClosingTabSheets = false
            self.landIfDismissed()
        }
    }

    private func landIfDismissed() {
        guard !isMinimizingActiveWorkout, !isClosingTabSheets else { return }
        let land = pendingLanding
        pendingLanding = nil
        land?()
    }
}

/// Reports whether this view presents a sheet and closes it when a
/// route asks, so `afterRoutingDismissals` can present over a clear
/// screen. Optional so a view shown without an `AppState` (a preview,
/// a sheet that didn't inherit it) still works.
private struct RoutingSheetCloser: ViewModifier {
    @Environment(AppState.self) private var appState: AppState?
    @State private var owner = UUID()
    let isPresenting: Bool
    let close: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresenting, initial: true) { _, presenting in
                appState?.reportTabSheet(owner, isPresented: presenting)
            }
            .onChange(of: appState?.tabSheetDismissalRequest) {
                if isPresenting { close() }
            }
    }
}

extension View {
    /// Closes this view's sheets (`close` resets their state) when a
    /// deep link, reminder action or quick action routes elsewhere.
    func closesSheetsForRouting(isPresenting: Bool, close: @escaping () -> Void) -> some View {
        modifier(RoutingSheetCloser(isPresenting: isPresenting, close: close))
    }

    /// `closesSheetsForRouting` for a single Bool-driven sheet.
    func closesSheetForRouting(_ isPresented: Binding<Bool>) -> some View {
        closesSheetsForRouting(isPresenting: isPresented.wrappedValue) {
            isPresented.wrappedValue = false
        }
    }
}

/// Routes a `peptidex://` (or `atlas://`) URL onto AppState. Extracted from
/// `PeptideApp.onOpenURL` so the mapping is unit-testable and the
/// widget/Live Activity/notification link vocabulary lives in one
/// place. Unknown schemes and hosts return false and mutate nothing —
/// a garbled custom-scheme tap from another app must not log an error
/// or open an unrelated view.
@MainActor
enum DeepLinkRouter {
    /// `peptidex` is the legacy scheme every shipped widget and
    /// notification uses; `atlas` is the former product-named one, kept
    /// for links already handed out; `winday` is the current product name.
    static let schemes: Set<String> = ["peptidex", "atlas", "winday"]

    @discardableResult
    static func route(_ url: URL, appState: AppState, isPro: Bool = false) -> Bool {
        guard let scheme = url.scheme?.lowercased(), schemes.contains(scheme) else { return false }
        switch url.host {
        case "dose":
            // Live Activity / dose-widget tap → `peptidex://dose/<uuid>`.
            // HomeView consumes the parked UUID on next appear and
            // presents the dose-logging sheet.
            guard let entryUUID = UUID(uuidString: url.lastPathComponent) else { return false }
            appState.dismissModalsForRouting()
            appState.openOnToday(.today)
            appState.afterRoutingDismissals { appState.pendingDoseLogEntryId = entryUUID }
        case "weekly":
            // Weekly recap notification → `peptidex://weekly/current`.
            appState.dismissModalsForRouting()
            appState.openOnToday(.today)
            appState.afterRoutingDismissals { appState.pendingWeeklyRecap = true }
        case "close":
            // Evening close reminder → `peptidex://close/today`: Today,
            // with the close sheet open.
            appState.dismissModalsForRouting()
            appState.openOnToday(.today)
            appState.afterRoutingDismissals { appState.pendingCloseDay = true }
        case "today":
            // Home-screen dose/compliance widgets and dose reminders →
            // land on Today.
            appState.dismissModalsForRouting()
            appState.openOnToday(.today)
        case "train":
            // Reserved for workout reminders and a future training
            // widget — lands on the Train tab, where the resume banner
            // or Start Workout CTA is the next action.
            appState.dismissModalsForRouting(keepingActiveWorkout: true)
            appState.selectedTab = .train
        case "meals":
            // Nutrition widget → the Meals tab's log-entry pickers.
            appState.dismissModalsForRouting()
            appState.openOnToday(.meals)
        case "fridge":
            // Fridge use-by reminder → the fridge, pushed on Meals.
            appState.dismissModalsForRouting()
            appState.openOnToday(.meals)
            appState.afterRoutingDismissals { appState.pendingFridgeOpen = true }
        case "habits":
            // Habit reminders → the Habits tab, where the habit is ticked.
            appState.dismissModalsForRouting()
            appState.selectedTab = .habits
        case "goals":
            // Goal nudge → the Habits tab's Goals page.
            appState.dismissModalsForRouting()
            appState.selectedTab = .habits
            appState.pendingGoalsPage = true
        case "biology":
            // Activity rings widget → Biology, where Movement lives.
            appState.dismissModalsForRouting()
            appState.selectedTab = .biology
        case "quick":
            // Widget buttons → `peptidex://quick/<QuickAction>`.
            guard let action = QuickAction(rawValue: url.lastPathComponent) else { return false }
            appState.pendingQuickAction = action
        case "pro":
            // `atlas://pro` → the paywall. A Pro user has nothing to buy,
            // so the link is handled but opens nothing. The root modals
            // are closed first: the paywall presents from the root and
            // cannot stack on top of a modal that is already up.
            guard !isPro else { return true }
            appState.dismissModalsForRouting()
            appState.afterRoutingDismissals { appState.presentedPaywall = .deepLink }
        default:
            return false
        }
        return true
    }
}

/// Discriminated identifier for the Spotlight deep-link payload.
/// Mirrors the namespacing in `FoodSpotlightService` — OFF favorites
/// carry a barcode, custom foods carry a UUID, recipes carry a
/// recipe UUID. The receiving view pattern-matches on the case to
/// resolve which path to take.
enum FoodLogDeepLink: Equatable, Hashable, Sendable {
    case openFoodFacts(barcode: String)
    case custom(id: UUID)
    case recipe(id: UUID)

    /// Parse a `peptidex-food/...` identifier emitted by the
    /// matching `FoodSpotlightService.identifier(...)` builder.
    /// Returns nil for any string that doesn't match a known
    /// scheme — caller falls through and the app opens to its
    /// default view.
    init?(spotlightIdentifier: String) {
        let parts = spotlightIdentifier.split(separator: "/")
        guard parts.count == 3,
              parts[0] == "peptidex-food"
        else { return nil }
        let payload = String(parts[2])
        switch parts[1] {
        case "custom":
            guard let uuid = UUID(uuidString: payload) else { return nil }
            self = .custom(id: uuid)
        case "off":
            // OFF barcodes are 8-14 ASCII digits. A malicious
            // NSUserActivity (Handoff sync, a crafted Spotlight
            // donation by another app) could push arbitrary strings
            // through this path otherwise; the validated shape
            // matches `OpenFoodFactsService.normalize(barcode:)`.
            guard (8...14).contains(payload.count),
                  payload.allSatisfy({ $0.isASCII && $0.isNumber })
            else { return nil }
            self = .openFoodFacts(barcode: payload)
        case "recipe":
            guard let uuid = UUID(uuidString: payload) else { return nil }
            self = .recipe(id: uuid)
        default:
            return nil
        }
    }
}
