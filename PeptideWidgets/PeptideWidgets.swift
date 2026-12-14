import WidgetKit
import SwiftUI

// MARK: - Widget Bundle

/// Gallery order: the Now line leads, then training, nutrition and the
/// Apple Watch rings; the protocol widgets follow for the people who
/// track one.
@main
struct PeptideWidgetBundle: WidgetBundle {
    var body: some Widget {
        NowWidget()
        TrainingWidget()
        NutritionWidget()
        ActivityRingsWidget()
        EnergyWidget()
        FastingWidget()
        NextDoseWidget()
        ComplianceWidget()
        // Nested: a bundle builder takes at most ten widgets directly.
        LiveActivityBundle().body
        ControlsBundle().body
    }
}

/// The Control Center controls, folded in the same way.
struct ControlsBundle: WidgetBundle {
    var body: some Widget {
        ScanMealControl()
        LogWaterControl()
        LogUsualMealControl()
        SupplementsTakenControl()
        HabitDoneControl()
        StartWorkoutControl()
        LogWeightControl()
    }
}

/// The Live Activities, folded into the main bundle through `body`.
struct LiveActivityBundle: WidgetBundle {
    var body: some Widget {
        DoseWindowLiveActivity()
        WorkoutLiveActivity()
        FastingLiveActivity()
    }
}
