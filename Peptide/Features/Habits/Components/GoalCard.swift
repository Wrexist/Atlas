import SwiftUI

/// One goal on the Goals page: what it is, how far along, and a one-tap
/// way to log a sitting. The card opens the editor; the log button is its
/// own control beside it.
struct GoalCard: View {
    let goal: PersonalGoal
    let progress: GoalEngine.Progress
    let onLog: () -> Void
    let onTap: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            header
            bar
            footer
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .opacity(goal.isPaused ? AppOpacity.disabled : 1)
        // Capped like the Habits rows: past it the title and the progress
        // line fight the log button for the width.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
    }

    // MARK: - Header

    private var header: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.sm))
        return layout {
            Button(action: onTap) {
                HStack(spacing: Spacing.sm) {
                    MilestoneArtwork(
                        symbol: goal.iconSymbol,
                        tint: AppColor.accentPrimary,
                        size: 32,
                        style: .symbol,
                        playsOnArrival: false
                    )
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(verbatim: goal.title)
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(verbatim: progressText)
                            .font(AppFont.footnote)
                            .foregroundStyle(AppColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                            .contentTransition(.numericText())
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(goal.title). \(progressText)."))
            .accessibilityHint("Opens the goal")
            .accessibilityAddTraits(.isButton)

            if !goal.isPaused {
                logButton
            }
        }
    }

    private var progressText: String {
        "\(GoalFormat.progressLine(goal, progress)) \(GoalFormat.cadence(goal.cadence))"
    }

    private var logButton: some View {
        Button {
            Haptics.impact(.light)
            AppAnimation.with(AppAnimation.springSnappy, onLog)
        } label: {
            Text(verbatim: "+\(GoalFormat.amount(goal, goal.step))")
                .font(AppFont.scaled(13, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(AppColor.accentInkOnWash)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, Spacing.md)
                .frame(minHeight: Spacing.minimumHitTarget)
                .background {
                    Capsule().fill(AppColor.accentPrimary.opacity(0.14))
                }
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.94))
        .accessibilityLabel(Text("Log \(GoalFormat.amount(goal, goal.step)) for \(goal.title)"))
    }

    // MARK: - Bar and footer

    private var bar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(AppColor.surfaceSecondary)
                Capsule()
                    .fill(AppColor.accentPrimary)
                    .frame(width: proxy.size.width * progress.fraction)
            }
        }
        .frame(height: 6)
        .appAnimation(AppAnimation.springSmooth, value: progress.fraction)
        .accessibilityHidden(true)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                Text(verbatim: goal.isPaused ? String(localized: "Paused") : GoalFormat.pace(progress.pace))
                    .font(AppFont.scaled(13, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                    .foregroundStyle(progress.isComplete ? AppColor.accentInkOnWash : AppColor.textSecondary)
                if let left = GoalFormat.timeLeft(progress), !goal.isPaused {
                    Text(verbatim: "·")
                        .foregroundStyle(AppColor.textTertiary)
                        .accessibilityHidden(true)
                    Text(verbatim: left)
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textTertiary)
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            if !goal.why.isEmpty {
                Text(verbatim: goal.why)
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textTertiary)
                    .italic()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
