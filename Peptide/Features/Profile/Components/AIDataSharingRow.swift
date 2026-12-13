import SwiftUI

/// Settings' way to stop sending anything to the AI service, beside the
/// switches that use it. Shown only while sharing is allowed: turning it
/// back on happens where a feature asks, with its disclosure.
struct AIDataSharingRow: View {
    @Environment(DataStore.self) private var dataStore
    @AppStorage(AIDataConsent.key) private var consentedAt: Double?

    var body: some View {
        if consentedAt != nil {
            HStack(spacing: Spacing.md) {
                Image(systemName: "hand.raised.fill")
                    .font(AppFont.scaled(13))
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(width: settingsIconColumnWidth)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("AI data sharing")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("On. AI features send what you give them to Claude, by Anthropic.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: Spacing.sm)

                GlassButton(title: "Turn off", style: .secondary) {
                    Self.turnOff(dataStore: dataStore)
                    Haptics.success()
                }
                .accessibilityLabel("Turn off AI data sharing")
            }
            .transition(.opacity)
        }
    }

    /// Revokes every AI grant and turns off the weekly recap, which
    /// can't run without one.
    static func turnOff(dataStore: DataStore) {
        AIDataConsent.revoke()
        guard dataStore.profile.weeklySummaryEnabled else { return }
        dataStore.profile.weeklySummaryEnabled = false
        dataStore.persistProfile()
        Task { @MainActor in
            await WeeklySummaryNotificationScheduler.reconcile(
                dataStore: dataStore,
                isPro: StoreService.shared.isProUser
            )
        }
    }
}
