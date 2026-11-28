import XCTest
@testable import Peptide

@MainActor
final class QuickActionRouterTests: XCTestCase {

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: HealthSyncSettings.connectedKey)
        SwiftDataRepository.shared.configureForTesting()
    }

    override func tearDown() {
        SwiftDataRepository.shared.deleteAll()
        super.tearDown()
    }

    func test_logWaterShortcut_queuesConfirmationForTheLoggedGlass() throws {
        let store = DataStore(seedSampleData: false)
        let state = AppState()
        state.selectedTab = .train

        QuickActionRouter.perform(.logWater, appState: state, dataStore: store)

        let toast = try XCTUnwrap(state.pendingWaterToast, "The shortcut must confirm the glass so it can be undone")
        XCTAssertEqual(toast.fluidOunces,
                       TodayChecklistEngine.glassFluidOunces(for: store.profile.bodyMetrics.unit))
        XCTAssertEqual(state.selectedTab, .today)
    }
}
