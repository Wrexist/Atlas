#if DEBUG
import Foundation

/// Screenshot runs only. Today's plan only shows on a training day with
/// no routine to start and a training history to plan from, which a
/// simulator's leftover routines, history and weekday rarely give. This
/// makes today that day, with chest rested and under its weekly sets.
enum DayPlanFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--day-plan-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }

    static func applied(to input: NowActionEngine.Input) -> NowActionEngine.Input {
        var input = input
        input.isTrainingDay = true
        input.trainedToday = false
        input.nextRoutine = nil
        input.lighterDay = nil
        input.dayPlan = .lift(.chest, setsLeft: 6)
        return input
    }
}
#endif
