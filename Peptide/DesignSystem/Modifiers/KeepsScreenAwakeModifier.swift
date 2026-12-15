import SwiftUI
import UIKit

/// Keeps the screen from auto-locking while the view is in use, and lets
/// it lock again after `quietLimit` with no `activity` change, or as soon
/// as the app leaves the foreground. A phone left on the counter on the
/// shopping list or a recipe must not stay lit all night, or keep the app
/// lock from engaging.
struct KeepsScreenAwakeModifier<Activity: Equatable>: ViewModifier {
    let activity: Activity
    let quietLimit: Duration
    @Environment(\.scenePhase) private var scenePhase

    private struct Key: Equatable {
        let activity: Activity
        let isActive: Bool
    }

    func body(content: Content) -> some View {
        content
            .task(id: Key(activity: activity, isActive: scenePhase == .active)) {
                guard scenePhase == .active else {
                    UIApplication.shared.isIdleTimerDisabled = false
                    return
                }
                UIApplication.shared.isIdleTimerDisabled = true
                try? await Task.sleep(for: quietLimit)
                // A new activity restarts the wait; leaving resets below.
                guard !Task.isCancelled else { return }
                UIApplication.shared.isIdleTimerDisabled = false
            }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

extension View {
    /// See `KeepsScreenAwakeModifier`. `activity` is whatever changes when
    /// the user acts on the screen: a ticked row, a turned step.
    func keepsScreenAwake<Activity: Equatable>(activity: Activity, quietLimit: Duration) -> some View {
        modifier(KeepsScreenAwakeModifier(activity: activity, quietLimit: quietLimit))
    }
}
