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
                    LabeledContent("Saturated fat", value: Self.grams(balance.saturatedG))
                    LabeledContent(
                        "Unsaturated fat",
                        value: (balance.isUnsaturatedEstimate ? "≈ " : "") + Self.grams(balance.unsaturatedG)
                    )
                    if let share = balance.saturatedShareOfEnergy {
                        GlassProgressBar(progress: share / FatBalanceEngine.saturatedLimitShare)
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

    private static func grams(_ value: Double) -> String {
        NutritionFactsEngine.formatted(value, unit: .grams)
    }
}
