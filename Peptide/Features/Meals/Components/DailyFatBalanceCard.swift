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
                    Text("Fat balance").font(AppFont.headline)
                    row("Saturated fat", swatch: AppColor.textTertiary, value: Self.grams(balance.saturatedG))
                    row(
                        "Unsaturated fat", swatch: AppColor.macroFat,
                        value: (balance.isUnsaturatedEstimate ? "≈ " : "") + Self.grams(balance.unsaturatedG)
                    )
                    FatSplitBar(saturatedG: balance.saturatedG, unsaturatedG: balance.unsaturatedG)
                    if let share = balance.saturatedShareOfEnergy {
                        Text("Saturated fat is \(Int((share * 100).rounded()))% of energy · guideline under 10%")
                            .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
                    }
                    if balance.isUnsaturatedEstimate {
                        Text("≈ Unsaturated fat is total fat minus saturated where the label leaves it out.")
                            .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if balance.missingFoods > 0 {
                        Text("Based on \(balance.countedFoods) of \(balance.countedFoods + balance.missingFoods) foods")
                            .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// A labelled amount with a dot in its colour on the split bar below.
    private func row(_ title: LocalizedStringKey, swatch: Color, value: String) -> some View {
        LabeledContent {
            Text(value).monospacedDigit()
        } label: {
            HStack(spacing: Spacing.sm) {
                Circle().fill(swatch).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(title)
            }
        }
    }

    private static func grams(_ value: Double) -> String {
        NutritionFactsEngine.formatted(value, unit: .grams)
    }
}

/// Saturated and unsaturated fat as one bar split by their grams: the
/// saturated part in a quiet neutral, the unsaturated part in the fat
/// colour. It shows the mix, not a score, so it never reads as a goal.
private struct FatSplitBar: View {
    let saturatedG: Double
    let unsaturatedG: Double

    private var saturatedShare: Double {
        let total = saturatedG + unsaturatedG
        return total > 0 ? saturatedG / total : 0
    }

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 2) {
                Rectangle()
                    .fill(AppColor.textTertiary)
                    .frame(width: max(0, (proxy.size.width - 2) * saturatedShare))
                Rectangle()
                    .fill(AppColor.macroFat)
            }
        }
        .frame(height: 8)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}
