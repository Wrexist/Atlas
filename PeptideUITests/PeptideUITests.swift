import XCTest

final class PeptideUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = XCUIApplication.demoDataArguments
        app.launch()
        app.dismissOverlaysIfNeeded()
    }

    private static let tabs = ["Today", "Train", "Meals", "Biology", "Habits"]

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    func test_appLaunches() {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }

    func test_allTabsAreReachable() {
        for tab in Self.tabs {
            app.tabBars.buttons[tab].tap()
            app.dismissOverlaysIfNeeded()
            XCTAssertTrue(app.tabBars.buttons[tab].isSelected, "\(tab) tab should be selected")
        }
    }

    func test_accessibilityAudit_allTabs() throws {
        try auditAllTabs()
    }

    func test_accessibilityAudit_allTabs_atLargestDynamicType() throws {
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        app.dismissOverlaysIfNeeded()
        try auditAllTabs()
    }

    /// Swedish labels run longer than English, so clipping that only
    /// shows in sv needs its own audit pass.
    func test_accessibilityAudit_allTabs_inSwedish() throws {
        app.terminate()
        app.launchArguments += ["-AppleLanguages", "(sv)", "-AppleLocale", "sv_SE"]
        app.launch()
        app.dismissOverlaysIfNeeded()
        try auditAllTabs()
    }

    /// Taps tabs by position, not title, so the audit runs in any language.
    private func auditAllTabs() throws {
        for (index, tab) in Self.tabs.enumerated() {
            let button = app.tabBars.buttons.element(boundBy: index)
            XCTAssertTrue(button.waitForExistence(timeout: 5), "\(tab) tab missing")
            button.tap()
            app.dismissOverlaysIfNeeded()
            try app.performAccessibilityAudit(
                for: [.dynamicType, .contrast, .hitRegion, .sufficientElementDescription, .textClipped]
            )
        }
    }
}
