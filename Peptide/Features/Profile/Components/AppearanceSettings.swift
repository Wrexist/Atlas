import SwiftUI

/// Width of the leading icon column shared by every settings row, so copy on
/// a second line can align under the title rather than under the icon.
/// Shared with `TrainingSettingsSection`.
let settingsIconColumnWidth: CGFloat = 24

struct AppearanceSettings: View {
    @Environment(DataStore.self) private var dataStore
    @State private var biometricService = BiometricService.shared
    @State private var themeManager = ThemeManager.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var store = dataStore
        @Bindable var themeBinding = themeManager

        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SettingsToggleRow(
                    icon: "hand.tap.fill",
                    title: "Haptic feedback",
                    subtitle: "Vibrate on interactions",
                    isOn: $store.profile.hapticFeedbackEnabled
                )
                .onChange(of: dataStore.profile.hapticFeedbackEnabled) { _, _ in
                    dataStore.persistProfile()
                }

                if biometricService.isAvailable || dataStore.profile.biometricLockEnabled {
                    Divider().overlay(AppColor.glassBorder)

                    SettingsToggleRow(
                        icon: biometricService.biometryIcon,
                        title: "\(biometricService.biometryName) lock",
                        subtitle: "Require \(biometricService.biometryName) to open Winday.",
                        isOn: $store.profile.biometricLockEnabled
                    )
                    .onChange(of: dataStore.profile.biometricLockEnabled) { _, enabled in
                        handleBiometricLockToggle(enabled)
                    }
                }

                Divider().overlay(AppColor.glassBorder)

                ThemePickerRow(
                    selection: $themeBinding.theme
                )

                Divider().overlay(AppColor.glassBorder)

                DisplayModeRow(selection: $themeBinding.displayMode)

                if AppLanguage.shipped.count > 1 {
                    Divider().overlay(AppColor.glassBorder)

                    LanguagePickerRow()
                }
            }
        }
        .task(id: scenePhase) {
            // Face ID can be enrolled, or allowed for Atlas, in iOS
            // Settings while the app runs.
            guard scenePhase == .active else { return }
            biometricService.checkAvailability()
        }
    }

    /// Turning the lock on proves the user can pass it first, so nobody
    /// locks themselves behind a check they can't clear.
    private func handleBiometricLockToggle(_ enabled: Bool) {
        guard enabled else {
            dataStore.persistProfile()
            return
        }
        Task {
            if await biometricService.authenticate() == .success {
                dataStore.persistProfile()
            } else {
                dataStore.profile.biometricLockEnabled = false
            }
        }
    }
}

struct SettingsToggleRow: View {
    let icon: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    @Binding var isOn: Bool

    /// The label lives inside the `Toggle` so VoiceOver reads the row as
    /// one switch with its title, subtitle and value.
    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: Spacing.md) {
                Image(systemName: icon)
                    .font(AppFont.scaled(13))
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(width: settingsIconColumnWidth)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(subtitle)
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                }
            }
        }
        .tint(AppColor.accentPrimary)
    }
}

private struct ThemePickerRow: View {
    @Binding var selection: AppThemeColor

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "paintpalette.fill")
                    .font(AppFont.scaled(13))
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(width: settingsIconColumnWidth)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Accent color")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(selection.displayName)
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                }

                Spacer()
            }

            // No extra spacing: each swatch's 44 pt hit area already
            // leaves 14 pt between circles. With more, the row outgrew the
            // card on a 402 pt phone and pushed every Settings card out
            // to a 5 pt gutter.
            HStack(spacing: 0) {
                ForEach(AppThemeColor.allCases) { theme in
                    swatch(for: theme)
                }
            }
            .padding(.leading, settingsIconColumnWidth + Spacing.md)
        }
    }

    private func swatch(for theme: AppThemeColor) -> some View {
        let isSelected = selection == theme
        return Button {
            guard selection != theme else { return }
            AppAnimation.with(AppAnimation.quick) {
                selection = theme
            }
            Haptics.selection()
        } label: {
            Circle()
                .fill(theme.primary)
                .frame(width: 30, height: 30)
                .overlay(
                    Circle()
                        .strokeBorder(AppColor.textPrimary.opacity(isSelected ? 0.95 : 0.0), lineWidth: 2)
                        .padding(-3)
                )
                .overlay(
                    // The swatch is the theme's ink stop, bright in dark
                    // mode, so the check takes the scheme's inverse ink.
                    Image(systemName: "checkmark")
                        .font(AppFont.scaled(11, weight: .bold))
                        .foregroundStyle(AppColor.inverseInk)
                        .opacity(isSelected ? 1 : 0)
                )
                .minimumHitArea()
                .accessibilityLabel(theme.displayName)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
        .buttonStyle(.plain)
    }
}

/// Auto / Light / Dark. Replaces the static "Appearance — Dark" info row that
/// stood in while `AppColor` was dark-only; every surface token now resolves
/// per trait collection, so all three modes are live.
private struct DisplayModeRow: View {
    @Binding var selection: DisplayMode

    var body: some View {
        SettingsPickerRow(
            icon: selection.iconName,
            title: "Mode",
            subtitle: LocalizedStringKey(selection.displayName)
        ) {
            GlassSegmentedControl(
                options: DisplayMode.allCases,
                selected: $selection,
                label: { LocalizedStringKey($0.displayName) }
            )
        }
    }
}

/// Shared skeleton for a settings row whose control is wide enough to need
/// its own line beneath the label (matches `ThemePickerRow`'s layout).
/// Also used by `TrainingSettingsSection`.
struct SettingsPickerRow<Control: View>: View {
    let icon: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    @ViewBuilder var control: () -> Control

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.md) {
                Image(systemName: icon)
                    .font(AppFont.scaled(13))
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(width: settingsIconColumnWidth)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(subtitle)
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                }

                Spacer()
            }

            control()
                .padding(.leading, settingsIconColumnWidth + Spacing.md)
        }
    }
}

#Preview {
    ZStack {
        AppColor.background.ignoresSafeArea()
        AppearanceSettings()
            .padding(Spacing.screenPadding)
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
