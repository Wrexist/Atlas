#if DEBUG
import Foundation

/// Screenshot runs only: `--fiber-line-fixture` reads the last week's
/// fiber as 17 g a day and shows the weekly line under today's meals
/// even when it already showed this week, so it can be captured.
enum MealsFiberFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--fiber-line-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    static var weeklyFiberG: Double? {
        isRequested ? 17 : nil
    }
}
#endif
