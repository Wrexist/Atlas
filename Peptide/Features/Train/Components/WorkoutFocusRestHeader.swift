import SwiftUI

/// The rest between sets: what it counts down to, the countdown, Skip,
/// ±15 s and undoing the set that started it. Shown in the focus view and
/// the workout overview.
struct WorkoutFocusRestHeader: View {
    let rest: WorkoutRestContext
    let target: String
    let onSkip: () -> Void
    let onAdjust: (TimeInterval) -> Void
    let onUndo: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: rest.frozenSeconds != nil)) { context in
            let seconds = Int(ceil(rest.remaining(at: context.date)))
            let remaining = WorkoutClock.label(seconds)
            VStack(alignment: .leading, spacing: Spacing.sm) {
                // The title gets the full width so a long "Up next" line
                // never squeezes the countdown into one digit per line.
                Text(target)
                    .font(AppFont.callout).foregroundStyle(AppColor.textSecondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.lg) {
                        countdown(remaining, seconds: seconds)
                        Spacer(minLength: Spacing.xs)
                        skipButton
                    }
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        countdown(remaining, seconds: seconds)
                        skipButton
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.sm) {
                        undoButton
                        Spacer()
                        adjustButtons
                    }
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        undoButton
                        HStack(spacing: Spacing.sm) { adjustButtons }
                    }
                }
                .font(AppFont.subheadline)
            }
        }
    }

    private func countdown(_ remaining: String, seconds: Int) -> some View {
        HStack(spacing: Spacing.lg) {
            RestCountdownRing(rest: rest)
                .frame(width: 64, height: 64)
            Text(remaining)
                .font(AppFont.statValueSmall).monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.numericText(countsDown: true))
                .appAnimation(AppAnimation.quick, value: remaining)
                .accessibilityLabel("Rest remaining")
                .accessibilityValue(WorkoutClock.spoken(seconds))
        }
    }

    private var skipButton: some View {
        GlassButton(title: "Skip", icon: "forward.end.fill", style: .secondary, action: onSkip)
            .fixedSize()
    }

    private var undoButton: some View {
        Button(action: onUndo) {
            Label("Undo set", systemImage: "arrow.uturn.backward")
                .lineLimit(1)
                .fixedSize()
                .minimumHitArea()
        }
        .accessibilityLabel("Undo last completed set")
        .accessibilityIdentifier("workout-undo-rest-set")
    }

    @ViewBuilder private var adjustButtons: some View {
        adjustButton("−15s", seconds: -15, label: "Remove 15 seconds")
        adjustButton("+15s", seconds: 15, label: "Add 15 seconds")
    }

    private func adjustButton(_ title: LocalizedStringKey, seconds: TimeInterval, label: LocalizedStringKey) -> some View {
        Button { onAdjust(seconds) } label: {
            Text(title)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Spacing.md)
                .minimumHitArea()
                .background(AppColor.surfaceSecondary, in: Capsule())
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityLabel(label)
    }
}

/// Drains continuously rather than stepping once a second, so the rest
/// reads as time running out instead of a number changing.
private struct RestCountdownRing: View {
    let rest: WorkoutRestContext

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: rest.frozenSeconds != nil)) { context in
            ZStack {
                Circle()
                    .stroke(AppColor.track, lineWidth: 6)
                Circle()
                    .trim(from: 0, to: rest.remainingFraction(at: context.date))
                    .stroke(AppColor.accentPrimary, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .accessibilityHidden(true)
    }
}
