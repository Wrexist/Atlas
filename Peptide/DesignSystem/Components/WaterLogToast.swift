import SwiftUI

/// Top-of-screen pill after a one-tap water log: the body filling to the
/// day's new level, what was added and the day's total, and Undo. Undo
/// keeps the pill up (the caller re-arms it with a new `presentationID`)
/// so several mistaken taps can be taken back one after another.
struct WaterLogToast: View {
    @Binding var isShowing: Bool
    let message: LocalizedStringResource
    /// The day's total against the goal, e.g. "1.3 L of 3.0 L".
    let detail: String
    /// Share of the day's goal now, and before the change that showed
    /// the pill, so a fresh pill can draw the rise.
    let progress: Double
    let startProgress: Double
    /// Shows Undo while this screen still has an add to take back.
    let canUndo: Bool
    let onUndo: @MainActor () -> Void
    var presentationID: Int = 0

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControlEnabled

    private static let figureHeight: CGFloat = 36

    var body: some View {
        Group {
            if isShowing {
                HStack(spacing: Spacing.sm) {
                    HStack(spacing: Spacing.sm) {
                        WaterBodyFigure(progress: progress, startProgress: startProgress)
                            .frame(height: Self.figureHeight)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(message)
                                .font(AppFont.scaled(13, weight: .semibold))
                                .foregroundStyle(AppColor.textPrimary)
                            Text(detail)
                                .font(AppFont.scaled(11, weight: .semibold))
                                .foregroundStyle(AppColor.textSecondary)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(spokenSummary))
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityActions {
                        if canUndo {
                            Button(String(localized: "Undo")) { onUndo() }
                        }
                    }
                    if canUndo {
                        undoButton
                            .transition(.opacity)
                    }
                }
                .padding(.leading, Spacing.md)
                .padding(.trailing, canUndo ? Spacing.md : Spacing.lg)
                .padding(.vertical, Spacing.xs)
                .glassControl(
                    .capsule,
                    tint: AppColor.macroWater.opacity(0.10),
                    border: AppColor.macroWater.opacity(0.35),
                    interactive: false
                )
                .appShadow(AppShadow.toast)
                .appAnimation(AppAnimation.settle, value: canUndo)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: presentationID) { await announceThenDismiss() }
                .accessibilityElement(children: .contain)
            }
        }
        .appAnimation(AppAnimation.toast, value: isShowing)
    }

    private var spokenSummary: String {
        "\(String(localized: message)). \(detail)"
    }

    private var undoButton: some View {
        Button {
            onUndo()
        } label: {
            Label {
                Text("Undo")
            } icon: {
                Image(systemName: "arrow.uturn.backward")
            }
            .labelStyle(.titleAndIcon)
            .font(AppFont.scaled(13, weight: .semibold))
            .foregroundStyle(AppColor.textPrimary)
            .minimumHitArea()
        }
        .buttonStyle(.plain)
    }

    /// Keyed on `presentationID`, so a re-show or an Undo restarts it.
    private func announceThenDismiss() async {
        AccessibilityNotification.Announcement(spokenSummary).post()
        let delay = SyncToast.dismissDelay(
            base: AppAnimation.logSuccessAutoCloseDelay,
            hasAction: canUndo,
            assistiveTechRunning: voiceOverEnabled || switchControlEnabled
        )
        do {
            try await Task.sleep(for: delay)
        } catch { return }
        isShowing = false
    }
}
