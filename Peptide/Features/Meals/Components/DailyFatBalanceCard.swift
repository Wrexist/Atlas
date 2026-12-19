import SwiftUI

/// The day's saturated and unsaturated fat side by side, with the
/// saturated share of energy against the guideline. Neutral colours:
/// it describes the day, it does not grade it.
struct DailyFatBalanceCard: View {
    let entries: [MealEntry]

    static func hasData(_ entries: [MealEntry]) -> Bool {
        FatBalanceEngine.balance(entries) != nil
    }

    var body: some View {
        if let balance = FatBalanceEngine.balance(entries) {
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Fat balance").font(AppFont.headline).accessibilityAddTraits(.isHeader)
                    DayNutrientRow(title: "Saturated fat", value: Self.grams(balance.saturatedG), swatch: FatSplitBar.color)
                    DayNutrientRow(
                        title: "Unsaturated fat",
                        value: (balance.isUnsaturatedEstimate ? "≈ " : "") + Self.grams(balance.unsaturatedG),
                        swatch: FatSplitBar.color,
                        swatchOutlined: true
                    )
                    FatSplitBar(saturatedG: balance.saturatedG, unsaturatedG: balance.unsaturatedG)
                    if let share = balance.saturatedShareOfEnergy {
                        Text("Saturated fat is \(Self.percent(share)) of energy, guideline under \(Self.percent(FatBalanceEngine.saturatedLimitShare))")
                            .font(AppFont.footnote).foregroundStyle(AppColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let note = Self.note(balance) {
                        note
                            .font(AppFont.caption2).foregroundStyle(AppColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// One quiet line on where the numbers come from: the estimate mark
    /// and how many foods the balance covers.
    private static func note(_ balance: FatBalanceEngine.Balance) -> Text? {
        let total = balance.countedFoods + balance.missingFoods
        switch (balance.isUnsaturatedEstimate, balance.missingFoods > 0) {
        case (true, true):
            return Text("≈ fat minus saturated where the label leaves it out · based on \(balance.countedFoods) of \(total) foods")
        case (true, false):
            return Text("≈ fat minus saturated where the label leaves it out")
        case (false, true):
            return Text("Based on \(balance.countedFoods) of \(total) foods")
        case (false, false):
            return nil
        }
    }

    private static func grams(_ value: Double) -> String {
        NutritionFactsEngine.formatted(value, unit: .grams)
    }

    private static func percent(_ share: Double) -> String {
        share.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// A day nutrient's title and amount on one line, stacked at
/// accessibility sizes so a long title never breaks mid-word. An
/// optional dot ties the row to a colour on a bar below it.
struct DayNutrientRow: View {
    let title: LocalizedStringKey
    let value: String
    var swatch: Color?
    /// A ring instead of a filled dot, for the outlined part of a split bar.
    var swatchOutlined = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var dot: CGFloat = 8

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    label
                    amount.padding(.leading, swatch == nil ? 0 : dot + Spacing.sm)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                    label
                    Spacer(minLength: Spacing.sm)
                    amount
                }
            }
        }
        .font(AppFont.subheadline)
        .accessibilityElement(children: .combine)
    }

    private var label: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            if let swatch {
                Group {
                    if swatchOutlined {
                        Circle().strokeBorder(swatch, lineWidth: 1.5)
                    } else {
                        Circle().fill(swatch)
                    }
                }
                .frame(width: dot, height: dot)
                .accessibilityHidden(true)
            }
            Text(title).foregroundStyle(AppColor.textPrimary)
        }
    }

    private var amount: some View {
        Text(value).foregroundStyle(AppColor.textSecondary).monospacedDigit()
    }
}

/// Saturated and unsaturated fat as one bar split by their grams. Both
/// parts share one neutral grey, so they weigh the same and neither reads
/// as a warning, a goal or the empty track of a progress bar: saturated
/// is filled, unsaturated is outlined, matching the filled and ring dots
/// in the rows above.
private struct FatSplitBar: View {
    static let color = AppColor.textSecondary
    private static let gap: CGFloat = 3

    let saturatedG: Double
    let unsaturatedG: Double

    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 8
    @ScaledMetric(relativeTo: .subheadline) private var stroke: CGFloat = 1.5

    private var saturatedShare: Double {
        let total = saturatedG + unsaturatedG
        return total > 0 ? saturatedG / total : 0
    }

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: Self.gap) {
                Capsule()
                    .fill(Self.color)
                    .frame(width: max(0, (proxy.size.width - Self.gap) * saturatedShare))
                Capsule()
                    .strokeBorder(Self.color, lineWidth: stroke)
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(Text("Saturated share of fat"))
        .accessibilityValue(Text(saturatedShare.formatted(.percent.precision(.fractionLength(0)))))
    }
}
