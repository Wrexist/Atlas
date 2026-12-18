import SwiftUI
import UserNotifications

/// Settings toggle for the AI weekly summary. Pro users get a real
/// `Toggle`, so VoiceOver reads it as a switch with a value; free users get
/// a button with the Pro badge that opens the paywall.
///
/// Flipping it off cancels the scheduled Sunday push and suppresses the
/// Today hero card on next render; flipping it back on asks for
/// notification permission and re-schedules. Without permission the recap
/// still lands on Today, and the subtitle says so instead of promising a
/// push.
struct WeeklySummaryToggleRow: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var canNotify = true
    @State private var notificationsDenied = false
    @State private var storeService = StoreService.shared
    @State private var showPaywall = false
    @State private var showConsent = false

    /// The next Sunday 9:00 delivery — matches
    /// `WeeklySummaryNotificationScheduler` — formatted per locale so
    /// 24-hour clocks read "09:00".
    private static var deliveryTime: Date {
        Calendar.current.nextDate(
            after: .now,
            matching: DateComponents(hour: 9, minute: 0, weekday: 1),
            matchingPolicy: .nextTime
        ) ?? .now
    }

    var body: some View {
        Group {
            if storeService.isProUser {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Toggle(isOn: Binding(
                        get: { dataStore.profile.weeklySummaryEnabled },
                        set: setEnabled
                    )) {
                        label(isPro: true)
                    }
                    .tint(AppColor.accentPrimary)

                    if dataStore.profile.weeklySummaryEnabled && notificationsDenied {
                        NotificationsDeniedRow()
                    }
                }
            } else {
                Button {
                    showPaywall = true
                } label: {
                    HStack(spacing: Spacing.md) {
                        label(isPro: false)
                        Spacer(minLength: Spacing.sm)
                        Image(systemName: "lock.fill")
                            .font(AppFont.scaled(13, weight: .semibold))
                            .foregroundStyle(AppColor.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.98))
                .accessibilityLabel("Weekly recap, Pro feature")
                .accessibilityHint("Opens subscription options.")
            }
        }
        .task(id: scenePhase) {
            // Re-checked on return from iOS Settings.
            guard scenePhase == .active else { return }
            await refreshNotificationStatus()
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(source: .weeklyRecap)
                .liquidGlassPresentation()
        }
        .sheet(isPresented: $showConsent, onDismiss: enableIfConsented) {
            AIConsentSheet(whatIsSent: "Your weekly totals and HRV trend, once a week, including your day results, habits, weekly plan and the e1RM of your most-trained lift.")
                .liquidGlassPresentation()
        }
    }

    private func label(isPro: Bool) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "sparkles")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: settingsIconColumnWidth)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.xs) {
                    Text("Weekly recap")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                    if !isPro {
                        ProBadge()
                    }
                }
                subtitle(isPro: isPro)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .appAnimation(AppAnimation.fadeIn, value: dataStore.profile.weeklySummaryEnabled)
            }
        }
    }

    private func subtitle(isPro: Bool) -> Text {
        if !isPro {
            return Text("Sunday-morning AI recap of your week — Pro feature.")
        }
        guard dataStore.profile.weeklySummaryEnabled else {
            return Text("Off. Turning it on sends weekly totals, your HRV trend, day results, habits, your weekly plan (kind and count only) and your top lift's trend to Anthropic's Claude to write the recap.")
        }
        return canNotify
            ? Text("\(Self.deliveryTime, format: .dateTime.weekday(.wide).hour().minute()) — your week in one recap")
            : Text("Shows on Today, Sunday and Monday. Allow notifications for a reminder.")
    }

    private func refreshNotificationStatus() async {
        let status = await NotificationService.shared.checkAuthorization()
        notificationsDenied = status == .denied
        let delivers: [UNAuthorizationStatus] = [.authorized, .provisional, .ephemeral]
        canNotify = delivers.contains(status)
    }

    /// The recap sends data to Anthropic, so turning it on goes through
    /// the same AI data-sharing consent the Privacy screen revokes.
    private func setEnabled(_ enabled: Bool) {
        if enabled, !AIDataConsent.isGranted {
            showConsent = true
            return
        }
        dataStore.profile.weeklySummaryEnabled = enabled
        if enabled { dataStore.profile.weeklySummaryOptInConfirmed = true }
        dataStore.persistProfile()
        Task { @MainActor in
            if enabled {
                _ = await NotificationService.shared.requestAuthorization()
                await refreshNotificationStatus()
            }
            await WeeklySummaryNotificationScheduler.reconcile(
                dataStore: dataStore,
                isPro: storeService.isProUser
            )
        }
    }

    private func enableIfConsented() {
        if AIDataConsent.isGranted { setEnabled(true) }
    }
}
