import SwiftUI

/// The close's first look back: today's wins and, on its two evenings a
/// week, an optional line for one good thing, with today's wins offered
/// as one-tap answers. Left empty, nothing is kept.
struct CloseDayWinsSection: View {
    let wins: [WinsEngine.Win]
    let asksOneGoodThing: Bool
    @Binding var goodThing: String

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if !wins.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Today's wins")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    WinsList(wins: wins)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("close-day-wins")
            }
            if asksOneGoodThing {
                goodThingField
            }
        }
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
                label: "One good thing today"
            )
            .font(AppFont.body)
            .submitLabel(.done)
            .accessibilityIdentifier("close-day-good-thing")
            let suggestions = WinsEngine.goodThingSuggestions(wins)
            if !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.chipSpacing) {
                        ForEach(suggestions, id: \.self) { suggestion in
                            GlassChip(verbatim: suggestion, isSelected: goodThing == suggestion) {
                                goodThing = goodThing == suggestion ? "" : suggestion
                            }
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }
}
