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
    /// Collects every issue on every tab and names its tab and element: the
    /// default handler stopped at the first one with only its kind, so a
    /// red nightly run said nothing about what to fix. Issue kinds already in
    /// `AccessibilityAuditBaseline` are logged; any other kind fails.
    private func auditAllTabs() throws {
        var issues: [AccessibilityAuditBaseline.Key: [String]] = [:]
        for (index, tab) in Self.tabs.enumerated() {
            let button = app.tabBars.buttons.element(boundBy: index)
            XCTAssertTrue(button.waitForExistence(timeout: 5), "\(tab) tab missing")
            button.tap()
            app.dismissOverlaysIfNeeded()
            var tabIssues: [AccessibilityAuditBaseline.Key: [String]] = [:]
            try auditWithRetry {
                tabIssues = [:]
                try app.performAccessibilityAudit(
                    for: [.dynamicType, .contrast, .hitRegion, .sufficientElementDescription, .textClipped]
                ) { issue in
                    let key = AccessibilityAuditBaseline.Key(tab: tab, kind: issue.compactDescription)
                    tabIssues[key, default: []].append("\(Self.describe(issue.element)): \(issue.detailedDescription)")
                    return true
                }
            }
            issues.merge(tabIssues) { $0 + $1 }
        }
        let total = issues.values.reduce(0) { $0 + $1.count }
        print("Accessibility audit: \(total) issue(s)")
        for (key, found) in issues.sorted(by: { ($0.key.tab, $0.key.kind) < ($1.key.tab, $1.key.kind) }) {
            print("[\(key.tab)] \(key.kind): \(found.count)\n  " + found.joined(separator: "\n  "))
        }
        let newIssues = AccessibilityAuditBaseline.newIssues(issues)
        XCTAssertTrue(newIssues.isEmpty, "Accessibility audit issues outside the baseline:\n" + newIssues.joined(separator: "\n"))
    }

    /// The audit gives up with "Audit failed to complete in time" (code -56)
    /// on a slow CI runner when a tab is busy animating; two of three passes
    /// hit it on one run of an unchanged build. One more try lets the tab
    /// settle. A second timeout still fails the test.
    private func auditWithRetry(_ audit: () throws -> Void) throws {
        do {
            try audit()
        } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            try audit()
        }
    }

    private static func describe(_ element: XCUIElement?) -> String {
        guard let element, element.exists else { return "no element" }
        return "\(element.description) id='\(element.identifier)' frame=\(element.frame)"
    }
}
