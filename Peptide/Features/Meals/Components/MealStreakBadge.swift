import SwiftUI

/// Compact, low-key streak chip under the Meals diary: an accent flame
/// that pulses on crossing a milestone, held in a full-width glass card
/// so it reads as one object rather than loose text, without competing
/// with the macro rings or Log food for attention.
///
/// Hidden entirely when both the active and best streak are zero —
/// a fresh-install Lifestyle tab shouldn't be cluttered with "0 day
/// streak" pessimism. Surfaces once the user has logged at least
/// one meal historically.
struct MealStreakBadge: View {
    let currentStreak: Int
    let bestStreak: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulseTrigger: Int = 0

    /// Streak lengths that warrant the bigger celebration — first
    /// week, two weeks, monthly cadence, half-year, year. Tuned to
    /// avoid celebrating every increment so the milestone moments
    /// stay meaningful.
    private static let milestones: Set<Int> = [3, 7, 14, 30, 60, 90, 180, 365]

    private var flameTint: Color {
        currentStreak == 0 ? AppColor.textTertiary : AppColor.accentPrimary
    }

    private var isNewBest: Bool { currentStreak > 0 && currentStreak >= bestStreak }
    private var isHidden: Bool { currentStreak == 0 && bestStreak == 0 }

    var body: some View {
        if isHidden {
            EmptyView()
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: Spacing.sm) {
            flameIcon
            VStack(alignment: .leading, spacing: 2) {
                headlineRow
                subtitleRow
            }
        }
        .padding(.leading, Spacing.md)
        .padding(.trailing, Spacing.lg)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(voiceOverLabel)
        .onChange(of: currentStreak) { oldValue, newValue in
            guard !reduceMotion, newValue > oldValue, Self.milestones.contains(newValue) else { return }
            pulseTrigger &+= 1
        }
    }

    private var flameIcon: some View {
        MilestoneArtwork(
            symbol: "flame.fill",
            tint: flameTint,
            size: 18,
            style: .symbol,
            trigger: pulseTrigger,
            playsOnArrival: false
        )
    }

    @ViewBuilder
    private var headlineRow: some View {
        if currentStreak > 0 {
            HStack(spacing: 4) {
                Text("\(currentStreak)")
                    .font(AppFont.scaled(16, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textPrimary)
                    .contentTransition(.numericText())
                Text("day streak")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
            }
        } else {
            Text("Streak paused")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
        }
    }

    @ViewBuilder
    private var subtitleRow: some View {
        if currentStreak == 0 && bestStreak > 0 {
            Text("Best: ^[\(bestStreak) day](inflect: true). Log a meal to restart.")
                .font(AppFont.scaled(11))
                .foregroundStyle(AppColor.textSecondary)
        } else if isNewBest && currentStreak > 1 {
            Text("New personal best — keep going.")
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.textSecondary)
        } else if let next = Self.nextMilestone(after: currentStreak),
                  currentStreak > 0, next < bestStreak || bestStreak <= currentStreak {
            // The nearer goal: a milestone ahead of the personal best is
            // closer, so it is the one to count down to.
            Text("^[\(next - currentStreak) day](inflect: true) to a \(next)-day streak")
                .font(AppFont.scaled(11))
                .foregroundStyle(AppColor.textSecondary)
        } else if bestStreak > currentStreak {
            Text("Best: ^[\(bestStreak) day](inflect: true)")
                .font(AppFont.scaled(11))
                .foregroundStyle(AppColor.textTertiary)
        }
    }

    /// The next streak length worth celebrating, or nil past the last.
    static func nextMilestone(after streak: Int) -> Int? {
        milestones.sorted().first { $0 > streak }
    }

    var voiceOverLabel: String {
        if currentStreak == 0 && bestStreak > 0 {
            return String(
                localized: "Meal-logging streak paused. Best streak \(bestStreak) days.",
                comment: "VoiceOver readout when the streak has lapsed but a personal best exists."
            )
        }
        if currentStreak == 0 {
            return String(localized: "No meal-logging streak yet.")
        }
        if isNewBest && currentStreak > 1 {
            return String(
                localized: "\(currentStreak) day meal-logging streak. New personal best.",
                comment: "VoiceOver readout when the current streak ties or beats the previous best."
            )
        }
        // The first day is its own best; "Best 1 days" adds nothing.
        if bestStreak <= currentStreak {
            return String(
                localized: "\(currentStreak) day meal-logging streak.",
                comment: "VoiceOver readout for an active streak that is also the personal best."
            )
        }
        return String(
            localized: "\(currentStreak) day meal-logging streak. Best \(bestStreak) days.",
            comment: "VoiceOver readout for an active streak below the personal best."
        )
    }
}
