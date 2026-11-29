import XCTest
@testable import Peptide

@MainActor
final class QuickActionTests: XCTestCase {

    override func setUp() {
        super.setUp()
        SwiftDataRepository.shared.configureForTesting()
    }

    override func tearDown() {
        // The host app's Darwin observer may drain a glass the intent
        // queued into `DataStore.current`; release it and its writes so
        // nothing lands in the next test (see LogDoseIntentTests).
        _ = PendingWaterLogStore.drain()
        DataStore.current = nil
        SwiftDataRepository.shared.deleteAll()
        super.tearDown()
    }

    func test_everyQuickAction_roundTripsThroughItsDeepLink() throws {
        for action in QuickAction.allCases {
            let state = AppState()
            let url = try XCTUnwrap(action.url)
            XCTAssertTrue(DeepLinkRouter.route(url, appState: state))
            XCTAssertEqual(state.pendingQuickAction, action)
        }
    }

    func test_unknownQuickAction_isRejected() throws {
        let state = AppState()
        let url = try XCTUnwrap(URL(string: "peptidex://quick/teleport"))
        XCTAssertFalse(DeepLinkRouter.route(url, appState: state))
        XCTAssertNil(state.pendingQuickAction)
    }

    func test_waterInbox_drainsInOrderAndEmpties() throws {
        let suite = "QuickActionTests.water"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let later = Date()
        let earlier = later.addingTimeInterval(-60)

        PendingWaterLogStore.enqueue(later, defaults: defaults)
        PendingWaterLogStore.enqueue(earlier, defaults: defaults)

        XCTAssertEqual(PendingWaterLogStore.drain(defaults: defaults), [earlier, later])
        XCTAssertEqual(PendingWaterLogStore.drain(defaults: defaults), [])
    }

    /// iOS may suspend the background launch that runs the control or
    /// widget intent as soon as `perform()` returns, so the glass must be
    /// handed to the app's drain by then, not left for the next foreground.
    func test_waterGlassTapInAppProcess_isAppliedBeforeIntentReturns() async throws {
        DataStore.current = DataStore(seedSampleData: false)
        var applyCalls = 0
        PendingWaterLogStore.applyInProcess = { applyCalls += 1 }
        defer { PendingWaterLogStore.applyInProcess = nil }

        _ = try await LogWaterGlassIntent().perform()

        XCTAssertEqual(applyCalls, 1)
    }
}
