import SwiftUI

/// Says the calorie target moved on its own with the adaptive estimate,
/// so a ring that grew or shrank overnight has a reason beside it, with
/// Undo and the targets editor one tap away.
struct AdaptiveTargetNote: View {
    let change: AdaptiveTargetChange
    let currentCalories: Int
    var onUndo: () -> Void
    var onDetails: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            IconTile("chart.line.uptrend.xyaxis", size: 36)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Calorie target updated to \(currentCalories) kcal")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Moved from \(change.previous.calories) kcal to follow your logged intake and weight trend.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Spacing.lg) {
                    Button("Undo", action: onUndo)
                        .minimumHitArea()
                    Button("Details", action: onDetails)
                        .minimumHitArea()
                }
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.accentInkOnWash)
                .padding(.top, Spacing.xs)
            }

            Spacer(minLength: 0)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
                    .minimumHitArea()
            }
            .accessibilityLabel("Dismiss")
        }
        .buttonStyle(.plain)
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassControl(
            .rect(cornerRadius: Spacing.cardCornerRadius),
            tint: AppColor.accentPrimary.opacity(0.10),
            border: AppColor.accentPrimary.opacity(0.35),
            // A note, not a control: only its buttons act.
            interactive: false
        )
    }
}
