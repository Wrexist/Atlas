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
    /// The diary's food-picture size, so the two columns line up.
    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 44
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
        HStack(spacing: Spacing.md) {
            flameIcon
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                headlineRow
                subtitleRow
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(voiceOverLabel)
        .onChange(of: currentStreak) { oldValue, newValue in
            guard !reduceMotion, newValue > oldValue, Self.milestones.contains(newValue) else { return }
            pulseTrigger &+= 1
        }
    }

    /// The flame set in a tile like the rest of the page's icons, so it
    /// lines up with the food pictures above instead of floating loose.
    private var flameIcon: some View {
        MilestoneArtwork(
            symbol: "flame.fill",
            tint: flameTint,
            size: 18,
            style: .symbol,
            trigger: pulseTrigger,
            playsOnArrival: false
        )
        .frame(width: tileSize, height: tileSize)
        .background {
            RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                .fill(LinearGradient(colors: [AppColor.tileTop, AppColor.tileBottom], startPoint: .top, endPoint: .bottom))
        }
    }

    @ViewBuilder
    private var headlineRow: some View {
        if currentStreak > 0 {
            Text(streakHeadline)
                .foregroundStyle(AppColor.textPrimary)
                .contentTransition(.numericText())
        } else {
            Text("Streak paused")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
        }
    }

    /// One localized phrase, so the hyphen and Swedish word order come
    /// from the catalog, with the number set larger inside it.
    private var streakHeadline: AttributedString {
        var text = AttributedString(localized: "\(currentStreak)-day streak")
        text.font = AppFont.scaled(13, weight: .semibold)
        if let number = text.range(of: currentStreak.formatted()) {
            text[number].font = AppFont.scaled(16, weight: .semibold).monospacedDigit()
        }
        return text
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
