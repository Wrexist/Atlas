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
            AtlasLevelRing(momentum: momentum, diameter: 76, strokeWidth: 8)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.sm) {
                    Text("Winday Score")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    AtlasTierBadge(tier: momentum.tier)
                }
                CountUpNumber(value: momentum.score, delay: AtlasLevelRing.countDelay) { Text("\($0) pts") }
                    .font(AppFont.scaled(13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textSecondary)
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
        .glanceSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("atlas-score")
        .accessibilityLabel(String(
            localized: "Winday Score: level \(momentum.level), \(momentum.tier.name) tier, \(momentum.score) points. \(momentum.pointsToNextLevel) to the next level."
        ))
    }

    private func progressLine(_ momentum: MomentumEngine.Snapshot) -> String {
        let toNext = String(localized: "\(momentum.pointsToNextLevel) to level \(momentum.level + 1)")
        return momentum.todayEarned > 0 ? String(localized: "+\(momentum.todayEarned) today · \(toNext)") : toNext
    }
}

/// The Atlas Score tier as a pill washed with the ring's accent, the one
/// treatment Today and Profile share. The ring above already carries the
/// tier's emblem, so the pill is the name alone.
struct AtlasTierBadge: View {
    let tier: MomentumEngine.Tier

    var body: some View {
        GlancePill(text: Text(verbatim: tier.name), tint: AppColor.accentPrimary)
            .fixedSize()
    }
}

/// The level ring both Atlas Score cards share, in the At a glance
/// language: a glowing accent arc, the tier's emblem over the level, and
/// the level counting up as the arc fills.
struct AtlasLevelRing: View {
    let momentum: MomentumEngine.Snapshot
    let diameter: CGFloat
    let strokeWidth: CGFloat

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The arc starts a beat after the card lands, and the numbers with it.
    static let countDelay = AppAnimation.sectionDelay * 2

    var body: some View {
        MetricRing(
            progress: momentum.progressInLevel,
            diameter: diameter,
            strokeWidth: strokeWidth,
            gradient: [AppColor.accentDark, AppColor.accentPrimary, AppColor.accentLight],
            appearAnimated: true,
            raised: true,
            appearDelay: Self.countDelay,
            glows: true
        ) {
            VStack(spacing: Spacing.xxs) {
                // At accessibility sizes the level needs the whole ring.
                if !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: momentum.tier.symbol)
                        .font(AppFont.scaled(13, weight: .semibold))
                        .foregroundStyle(AppColor.accentPrimary)
                        .accessibilityHidden(true)
                }
                CountUpNumber(value: momentum.level, delay: Self.countDelay) { Text("\($0)") }
                    .font(AppFont.scaled(20, weight: .semibold, in: min(dynamicTypeSize, .accessibility1)))
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textPrimary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                // Names the figure, so the level never reads as the score.
                if !dynamicTypeSize.isAccessibilitySize {
                    Text("Level")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(AppColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, strokeWidth)
        }
        .tiltParallax(depth: 3)
    }
}
