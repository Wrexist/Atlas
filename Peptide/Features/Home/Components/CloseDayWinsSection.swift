import SwiftUI

/// The close's first look back: today's wins in one line, so tomorrow's
/// plan stays in view, and, on its two evenings a week, an optional line
/// for one good thing, with today's wins offered as one-tap answers.
/// Left empty, nothing is kept.
struct CloseDayWinsSection: View {
    let wins: [WinsEngine.Win]
    let asksOneGoodThing: Bool
    @Binding var goodThing: String

    /// A chip's longest label; past it a win shortens to an ellipsis
    /// rather than filling the row on its own.
    private static let suggestionMaxLength = 28

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if !wins.isEmpty {
                winsLine
            }
            if asksOneGoodThing {
                goodThingField
            }
        }
    }

    /// Two wins by name, three or more as a count.
    private var winsLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Image(systemName: "star.fill")
                .foregroundStyle(AppColor.accentPrimary)
                .accessibilityHidden(true)
            Group {
                if wins.count > 2 {
                    Text("\(wins.count) wins today", comment: "Close-the-day line summing up today's wins, shown from 3 wins")
                } else {
                    Text(verbatim: wins.map(\.title).formatted(.list(type: .and)))
                }
            }
            .foregroundStyle(AppColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(AppFont.subheadline.weight(.semibold))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("close-day-wins")
    }

    private var goodThingField: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("One good thing today")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            GlassTextField(
                placeholder: "Write one line, if you like",
                text: $goodThing,
                icon: nil,
                characterLimit: 80,
                countShownAfter: 60,
                label: "One good thing today"
            )
            .font(AppFont.body)
            .submitLabel(.done)
            .accessibilityIdentifier("close-day-good-thing")
            let suggestions = WinsEngine.goodThingSuggestions(wins)
            if !suggestions.isEmpty {
                // Full-bleed with the screen margin inside, so the first
                // chip lines up with the field and the last scrolls clear
                // of the edge instead of being cut at it.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.chipSpacing) {
                        ForEach(suggestions, id: \.self) { suggestion in
                            GlassChip(verbatim: Self.shortened(suggestion), isSelected: goodThing == suggestion) {
                                goodThing = goodThing == suggestion ? "" : suggestion
                            }
                            .lineLimit(1)
                            .accessibilityIdentifier("close-day-good-thing-suggestion")
                        }
                    }
                }
                .contentMargins(.horizontal, Spacing.screenPadding, for: .scrollContent)
                .padding(.horizontal, -Spacing.screenPadding)
                .scrollClipDisabled()
            }
        }
    }

    private static func shortened(_ suggestion: String) -> String {
        guard suggestion.count > suggestionMaxLength else { return suggestion }
        return suggestion.prefix(suggestionMaxLength - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}
