import SwiftUI

/// Profile's read of the Atlas Score: the level ring filling toward the
/// next level, and the numbers behind it. The ring and tier pill are
/// the same `AtlasLevelRing` / `AtlasTierBadge` as Today's `AtlasScoreCard`.
/// Tapping opens the full progress view, where the badges live.
struct ProfileLevelCard: View {
    @Environment(DataStore.self) private var dataStore
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) { card }
            .buttonStyle(ScalePressStyle())
            .accessibilityHint("Opens your progress")
    }

    private var card: some View {
        let momentum = dataStore.momentum

        return HStack(spacing: Spacing.lg) {
            AtlasLevelRing(momentum: momentum, diameter: 68, strokeWidth: 7)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.sm) {
                    Text("Winday Score")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    AtlasTierBadge(tier: momentum.tier)
                }
                Text(momentum.score == 0 ? "Log anything today to start your score." : "Grows with every day you log.")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(momentum.score) pts · \(momentum.pointsToNextLevel) to level \(momentum.level + 1)")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .contentTransition(.numericText())
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.textTertiary)
        }
        .padding(Spacing.cardPadding)
        .glanceSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("profile-level")
        .accessibilityLabel(String(
            localized: "Winday Score: level \(momentum.level), \(momentum.tier.name) tier, \(momentum.score) points. \(momentum.pointsToNextLevel) to the next level."
        ))
    }
}
