import SwiftUI

/// One quiet line under the day's macros: the last week's average balance
/// against what the body burned, and how it sits against the plan. Taps
/// open the targets editor, where the plan lives.
struct EnergyBalanceRow: View {
    let balance: EnergyBalanceEngine.Balance
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Image(systemName: "scalemass")
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
                sentence
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .font(AppFont.footnote)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(sentence)
        .accessibilityHint(Text("Opens your targets"))
        .accessibilityIdentifier("meals-energy-balance")
    }

    private var sentence: Text {
        let perDay = Self.signed(balance.perDay)
        switch balance.verdict {
        case .noPlan:
            return balance.isMeasured
                ? Text("Your last \(balance.days) logged days: about \(perDay) kcal a day against what you burned.")
                : Text("Your last \(balance.days) logged days: about \(perDay) kcal a day against your estimated burn.")
        case .onPlan:
            return Text("Your last \(balance.days) logged days: about \(perDay) kcal a day, on plan.")
        case .above:
            return Text("Your last \(balance.days) logged days: about \(perDay) kcal a day, \(Self.gap(balance)) more than planned.")
        case .below:
            return Text("Your last \(balance.days) logged days: about \(perDay) kcal a day, \(Self.gap(balance)) less than planned.")
        }
    }

    /// "+150" or "−250", with a true minus sign.
    static func signed(_ kcal: Int) -> String {
        kcal > 0 ? "+\(kcal)" : kcal < 0 ? "−\(abs(kcal))" : "0"
    }

    private static func gap(_ balance: EnergyBalanceEngine.Balance) -> String {
        "\(abs(balance.perDay - (balance.planned ?? 0))) kcal"
    }
}
