import SwiftUI

/// Today's "Atlas Score" showcase — the earned level ring, prestige tier,
/// lifetime score, and points banked today. Reads the cheap
/// `dataStore.momentum` snapshot (pure arithmetic over stored profile
/// state, safe in a body). This is the "you're improving" identity the
/// rest of the motivation system feeds.
struct AtlasScoreCard: View {
    @Environment(DataStore.self) private var dataStore
    /// When set, the card becomes tappable (opens the progress surface)
    /// and shows a trailing chevron.
    var onTap: (() -> Void)? = nil
    /// Built per parent render, so the card's "+N today" drops at
    /// midnight even though no profile property it reads changed.
    var day: Date = Calendar.current.startOfDay(for: Date())

    var body: some View {
        if let onTap {
            Button(action: onTap) { card }
                .buttonStyle(ScalePressStyle())
                .accessibilityHint("Opens your progress")
        } else {
            card
        }
    }

    private var card: some View {
        let momentum = dataStore.momentumSnapshot(on: day)

        return HStack(spacing: Spacing.lg) {
            MetricRing(
                progress: momentum.progressInLevel,
                diameter: 72,
                strokeWidth: 8,
                gradient: [AppColor.accentDark, AppColor.accentPrimary, AppColor.accentLight],
                appearAnimated: true,
                raised: true
            ) {
                VStack(spacing: 0) {
                    Text("LV")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(AppColor.textSecondary)
                    Text("\(momentum.level)")
                        .font(AppFont.scaled(26, weight: .medium, relativeTo: .largeTitle))
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textPrimary)
                        .contentTransition(.numericText())
                }
            }

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.sm) {
                    Text("Atlas Score")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    AtlasTierBadge(tier: momentum.tier)
                }
                Text("\(momentum.score) pts")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
                    .contentTransition(.numericText())
                Text(progressLine(momentum))
                    .font(AppFont.caption2)
                    .foregroundStyle(momentum.todayEarned > 0 ? AppColor.accentPrimary : AppColor.textTertiary)
                    .contentTransition(.numericText())
            }

            Spacer(minLength: 0)

            if onTap != nil {
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
            }
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(
            localized: "Atlas Score: level \(momentum.level), \(momentum.tier.name) tier, \(momentum.score) points. \(momentum.pointsToNextLevel) to the next level."
        ))
    }

    private func progressLine(_ momentum: MomentumEngine.Snapshot) -> String {
        let toNext = String(localized: "\(momentum.pointsToNextLevel) to level \(momentum.level + 1)")
        return momentum.todayEarned > 0 ? String(localized: "+\(momentum.todayEarned) today · \(toNext)") : toNext
    }
}

/// The Atlas Score tier as a neutral capsule, the one treatment Today and
/// Profile share, so the ring's accent stays the card's only colour.
struct AtlasTierBadge: View {
    let tier: MomentumEngine.Tier

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            Image(systemName: tier.symbol)
                .accessibilityHidden(true)
            Text(tier.name)
        }
        .font(AppFont.badgeSmall)
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(AppColor.textSecondary)
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xxs)
        .background(Capsule().fill(AppColor.textTertiary.opacity(0.15)))
    }
}
