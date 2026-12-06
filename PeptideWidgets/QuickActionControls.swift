import AppIntents
import SwiftUI
import WidgetKit

/// Control Center, Lock Screen and Action button controls — one per
/// `QuickAction`. Water logs in place without opening Atlas; the rest
/// open the app straight into the scanner, a workout or weight entry.
struct LogWaterControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.peptidesai.app.control.logWater") {
            ControlWidgetButton(action: LogWaterGlassIntent()) {
                Label {
                    Text(QuickAction.logWater.title)
                } icon: {
                    Image(systemName: QuickAction.logWater.systemImage)
                }
                // The control has no state to flip, so the Action button
                // hint is the only cue that a press adds a glass.
                .controlWidgetActionHint("Add a glass")
            }
        }
        .displayName("Log water")
        .description("Adds a glass of water to today without opening Atlas.")
    }
}

/// Logs the meal the user usually has at this time of day, the same one
/// the meal reminder's "Log my usual" and Siri log.
struct LogUsualMealControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.peptidesai.app.control.logUsualMeal") {
            ControlWidgetButton(action: LogUsualMealControlIntent()) {
                Label {
                    Text("Log my usual")
                } icon: {
                    Image(systemName: "arrow.clockwise.circle.fill")
                }
                .controlWidgetActionHint("Log your usual meal")
            }
        }
        .displayName("Log my usual meal")
        .description("Logs the breakfast, lunch or dinner you usually have now, without opening Atlas.")
    }
}

struct ScanMealControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        QuickActionControlConfiguration.make(.scanMeal, description: "Opens the meal scanner.")
    }
}

struct StartWorkoutControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        QuickActionControlConfiguration.make(.startWorkout, description: "Starts a workout in Atlas.")
    }
}

struct LogWeightControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        QuickActionControlConfiguration.make(.logWeight, description: "Opens weight entry in Atlas.")
    }
}

private enum QuickActionControlConfiguration {
    static func make(_ action: QuickAction, description: LocalizedStringResource) -> some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.peptidesai.app.control.\(action.rawValue)") {
            ControlWidgetButton(action: OpenQuickActionIntent(action: action)) {
                Label {
                    Text(action.title)
                } icon: {
                    Image(systemName: action.systemImage)
                }
            }
        }
        .displayName(action.title)
        .description(description)
    }
}
