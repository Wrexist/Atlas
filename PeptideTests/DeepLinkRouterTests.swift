import XCTest
@testable import Peptide

/// Pins the `peptidex://` URL vocabulary. Every widget, Live Activity,
/// and notification deep link funnels through `DeepLinkRouter.route`,
/// so a renamed host or a dropped case breaks a shipped tap target —
/// these tests make that a compile-time-adjacent failure instead of a
/// silent dead link discovered on a device.
@MainActor
final class DeepLinkRouterTests: XCTestCase {

    private func route(_ string: String, isPro: Bool = false) -> (handled: Bool, state: AppState) {
        let state = AppState()
        let handled = DeepLinkRouter.route(XCTUnwrapURL(string), appState: state, isPro: isPro)
        return (handled, state)
    }

    private func XCTUnwrapURL(_ string: String) -> URL {
        guard let url = URL(string: string) else {
            XCTFail("Invalid test URL: \(string)")
            return URL(fileURLWithPath: "/")
        }
        return url
    }

    func test_doseHost_parksEntryIdAndSelectsToday() {
        let id = UUID()
        let (handled, state) = route("peptidex://dose/\(id.uuidString)")
        XCTAssertTrue(handled)
        XCTAssertEqual(state.selectedTab, .today)
        XCTAssertEqual(state.pendingDoseLogEntryId, id)
    }

    func test_mealsAndTodayHosts_requestToday() {
        let (_, meals) = route("peptidex://meals")
        XCTAssertEqual(meals.selectedTab, .meals)
        XCTAssertEqual(meals.todayRequest, 1)
        let (_, today) = route("peptidex://today")
        XCTAssertEqual(today.selectedTab, .today)
        XCTAssertEqual(today.todayRequest, 1)
    }

    func test_trainHost_leavesBrowsedDayAlone() {
        XCTAssertEqual(route("peptidex://train").state.todayRequest, 0)
    }

    func test_doseHost_withWorkoutCoverUp_requestsMinimize() {
        let state = AppState()
        state.isActiveWorkoutVisible = true
        DeepLinkRouter.route(XCTUnwrapURL("peptidex://dose/\(UUID().uuidString)"), appState: state)
        XCTAssertEqual(state.minimizeActiveWorkoutRequest, 1,
                       "The dose sheet can't present over the workout cover")
        XCTAssertEqual(state.rootPromptDismissalRequest, 1)
    }

    func test_doseHost_withWorkoutCoverUp_parksEntryOnlyAfterCoverCloses() {
        let state = AppState()
        state.isActiveWorkoutVisible = true
        let id = UUID()
        DeepLinkRouter.route(XCTUnwrapURL("peptidex://dose/\(id.uuidString)"), appState: state)
        XCTAssertEqual(state.selectedTab, .today)
        XCTAssertNil(state.pendingDoseLogEntryId,
                     "A sheet presented while the cover animates out is refused")

        state.activeWorkoutCoverDidDismiss()

        XCTAssertEqual(state.pendingDoseLogEntryId, id)
    }

    func test_proHost_withWorkoutCoverUp_presentsPaywallAfterCoverCloses() {
        let state = AppState()
        state.isActiveWorkoutVisible = true
        DeepLinkRouter.route(XCTUnwrapURL("atlas://pro"), appState: state)
        XCTAssertNil(state.presentedPaywall)

        state.activeWorkoutCoverDidDismiss()

        XCTAssertEqual(state.presentedPaywall, .deepLink)
    }

    func test_coverDismissedByUser_withNoRoutePending_changesNothing() {
        let state = AppState()
        state.activeWorkoutCoverDidDismiss()
        XCTAssertNil(state.pendingDoseLogEntryId)
        XCTAssertNil(state.presentedPaywall)
    }

    func test_trainHost_withWorkoutCoverUp_keepsTheWorkout() {
        let state = AppState()
        state.isActiveWorkoutVisible = true
        DeepLinkRouter.route(XCTUnwrapURL("peptidex://train"), appState: state)
        XCTAssertEqual(state.minimizeActiveWorkoutRequest, 0)
    }

    func test_doseHost_rejectsGarbledUUID_withoutMutatingState() {
        let (handled, state) = route("peptidex://dose/not-a-uuid")
        XCTAssertFalse(handled)
        XCTAssertNil(state.pendingDoseLogEntryId)
        XCTAssertEqual(state.selectedTab, .today) // default, untouched
    }

    func test_weeklyHost_flagsRecapAndSelectsToday() {
        let (handled, state) = route("peptidex://weekly/current")
        XCTAssertTrue(handled)
        XCTAssertEqual(state.selectedTab, .today)
        XCTAssertTrue(state.pendingWeeklyRecap)
    }

    func test_closeHost_flagsCloseDayAndSelectsToday() {
        let (handled, state) = route(BedtimeReminderScheduler.closeDeepLink)
        XCTAssertTrue(handled)
        XCTAssertEqual(state.selectedTab, .today)
        XCTAssertEqual(state.todayRequest, 1)
        XCTAssertTrue(state.pendingCloseDay)
    }

    func test_fridgeHost_flagsFridgeAndSelectsMeals() {
        let (handled, state) = route(FridgeReminderScheduler.deeplink)
        XCTAssertTrue(handled)
        XCTAssertEqual(state.selectedTab, .meals)
        XCTAssertEqual(state.todayRequest, 1)
        XCTAssertTrue(state.pendingFridgeOpen)
    }

    func test_tabHosts_selectTheirTabs() {
        XCTAssertEqual(route("peptidex://today").state.selectedTab, .today)
        XCTAssertEqual(route("peptidex://train").state.selectedTab, .train)
        XCTAssertEqual(route("peptidex://meals").state.selectedTab, .meals)
        XCTAssertTrue(route("peptidex://train").handled)
    }

    func test_unknownHost_isIgnored() {
        let (handled, state) = route("peptidex://nonsense/path")
        XCTAssertFalse(handled)
        XCTAssertFalse(state.pendingWeeklyRecap)
        XCTAssertNil(state.pendingDoseLogEntryId)
    }

    func test_foreignScheme_isIgnored() {
        let (handled, state) = route("https://example.com/dose/\(UUID().uuidString)")
        XCTAssertFalse(handled)
        XCTAssertNil(state.pendingDoseLogEntryId)
    }

    func test_proHost_freeUser_presentsDeepLinkPaywall() {
        let (handled, state) = route("atlas://pro")
        XCTAssertTrue(handled)
        XCTAssertEqual(state.presentedPaywall, .deepLink)
    }

    func test_proHost_closesModalsThePaywallCannotStackOn() {
        let state = AppState()
        state.showProfile = true
        state.showLibrary = true
        DeepLinkRouter.route(XCTUnwrapURL("atlas://pro"), appState: state, isPro: false)
        XCTAssertFalse(state.showProfile)
        XCTAssertFalse(state.showLibrary)
        XCTAssertEqual(state.presentedPaywall, .deepLink)
    }

    func test_doseHost_withProfileOpen_closesRootModals() {
        let state = AppState()
        state.showProfile = true
        state.showLibrary = true
        state.presentedQuickSheet = .logWeight
        DeepLinkRouter.route(XCTUnwrapURL("peptidex://dose/\(UUID().uuidString)"), appState: state)
        XCTAssertFalse(state.showProfile)
        XCTAssertFalse(state.showLibrary)
        XCTAssertNil(state.presentedQuickSheet)
        XCTAssertNotNil(state.pendingDoseLogEntryId)
    }

    func test_tabHosts_withLibraryOpen_closeItSoTheSwitchIsVisible() {
        for host in ["weekly/current", "today", "train", "meals", "habits", "biology"] {
            let state = AppState()
            state.showLibrary = true
            DeepLinkRouter.route(XCTUnwrapURL("peptidex://\(host)"), appState: state)
            XCTAssertFalse(state.showLibrary, host)
        }
    }

    func test_garbledDoseLink_leavesOpenModalsAlone() {
        let state = AppState()
        state.showProfile = true
        DeepLinkRouter.route(XCTUnwrapURL("peptidex://dose/not-a-uuid"), appState: state)
        XCTAssertTrue(state.showProfile)
    }

    func test_habitsHost_selectsHabits() {
        let (handled, state) = route("peptidex://habits")
        XCTAssertTrue(handled)
        XCTAssertEqual(state.selectedTab, .habits)
    }

    func test_biologyHost_selectsBiology() {
        let (handled, state) = route("peptidex://biology")
        XCTAssertTrue(handled)
        XCTAssertEqual(state.selectedTab, .biology)
    }

    func test_proHost_proUser_isHandledWithoutPaywall() {
        let (handled, state) = route("atlas://pro", isPro: true)
        XCTAssertTrue(handled)
        XCTAssertNil(state.presentedPaywall)
    }

    func test_atlasScheme_routesTheSameHostsAsLegacyScheme() {
        XCTAssertEqual(route("atlas://train").state.selectedTab, .train)
        XCTAssertEqual(route("peptidex://pro").state.presentedPaywall, .deepLink)
    }

    // MARK: - Sheets owned by Today and Meals (E005)

    func test_doseHost_withNoTabSheet_parksEntryAtOnce() {
        let state = AppState()
        let id = UUID()
        DeepLinkRouter.route(XCTUnwrapURL("peptidex://dose/\(id.uuidString)"), appState: state)
        XCTAssertEqual(state.tabSheetDismissalRequest, 1)
        XCTAssertEqual(state.pendingDoseLogEntryId, id)
    }

    nonisolated func test_doseHost_withTabSheetOpen_parksEntryOnlyAfterSheetCloses() {
        MainActor.assumeIsolated {
            let state = AppState()
            state.tabSheetSettleDelay = .milliseconds(10)
            let checkIn = UUID()
            state.reportTabSheet(checkIn, isPresented: true)
            let id = UUID()

            DeepLinkRouter.route(XCTUnwrapURL("peptidex://dose/\(id.uuidString)"), appState: state)

            XCTAssertEqual(state.tabSheetDismissalRequest, 1)
            XCTAssertNil(state.pendingDoseLogEntryId,
                         "A root sheet can't present while Today's check-in is still up")

            state.reportTabSheet(checkIn, isPresented: false)
            XCTAssertNil(state.pendingDoseLogEntryId, "The check-in is still animating out")

            waitForLanding { state.pendingDoseLogEntryId == id }
            XCTAssertEqual(state.pendingDoseLogEntryId, id)
        }
    }

    nonisolated func test_route_withTabSheetThatNeverReports_landsAfterTimeout() {
        MainActor.assumeIsolated {
            let state = AppState()
            state.tabSheetReportTimeout = .milliseconds(10)
            state.reportTabSheet(UUID(), isPresented: true)

            DeepLinkRouter.route(XCTUnwrapURL("peptidex://weekly/current"), appState: state)
            XCTAssertFalse(state.pendingWeeklyRecap)

            waitForLanding { state.pendingWeeklyRecap }
            XCTAssertTrue(state.pendingWeeklyRecap)
            XCTAssertTrue(state.tabSheetOwners.isEmpty, "A stale owner mustn't hold the next route")
        }
    }

    /// Polls for up to a second, so a slow simulator doesn't fail the test.
    /// The two tests that wait are nonisolated and spin the main run loop:
    /// run as main-actor tests, XCTest wraps them in a task, the route's
    /// own Task starts inside it, and on CI that tripped a task-allocator
    /// abort in XCTest's error observation.
    private func waitForLanding(_ landed: () -> Bool) {
        for _ in 0..<100 where !landed() {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
    }
}
