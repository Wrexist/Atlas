import SwiftUI

/// A calm card on Today when mood has been low for most of two weeks:
/// one plain sentence and where to turn. "Not now" puts it away for two
/// weeks. Reads its own State of Mind, so Today's refresh doesn't wait
/// on Health.
struct LowMoodSupportCard: View {
    @Environment(DataStore.self) private var dataStore
    @AppStorage(LowMoodSafetyEngine.dismissedAtKey) private var dismissedAt: Double = 0
    @State private var healthMoods: [HealthMood] = []

    private var isShown: Bool {
        #if DEBUG
        if KindFixture.isRequested { return true }
        #endif
        return LowMoodSafetyEngine.shouldShow(
            checkIns: KindLineReader.moodLogs(dataStore: dataStore),
            health: healthMoods,
            now: Date(),
            calendar: .current,
            dismissedAt: dismissedAt > 0 ? Date(timeIntervalSince1970: dismissedAt) : nil
        )
    }

    var body: some View {
        // A stack, not a Group: a Group's modifiers go to its members, so
        // with the card hidden the task below would never run. Its own top
        // gap, so a hidden card leaves none behind.
        VStack(spacing: 0) {
            if isShown { card.padding(.top, Spacing.md).transition(.contentAppear) }
        }
        .task(id: dataStore.profile.healthConnected) { await loadHealthMoods() }
    }

    private var card: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Your mood has been low for a while. It helps to talk to someone: 1177 or someone you trust.")
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                SupportResources()
                GlassButton(title: "Not now", style: .ghost, action: dismiss)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("low-mood-support")
    }

    private func dismiss() {
        AppAnimation.with(AppAnimation.quick) { dismissedAt = Date().timeIntervalSince1970 }
    }

    private func loadHealthMoods() async {
        guard dataStore.profile.healthConnected else {
            healthMoods = []
            return
        }
        healthMoods = await HealthKitService.shared.statesOfMind(days: LowMoodSafetyEngine.windowDays)
    }
}
