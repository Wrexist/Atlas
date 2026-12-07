import SwiftUI

/// The supplement list laid out over the day: which ones go fasted, with
/// each meal, before training and before bed, which pairs on the list
/// clash or go well together, and a one-tap suggestion that puts every
/// supplement at its best moment.
struct SupplementDayPlanCard: View {
    let supplements: [Supplement]
    let times: SupplementPlanEngine.Times
    /// A typical day's vitamin D, iron and calcium from logged food.
    var foodIntake: [String: Double] = [:]
    let onApply: ([Supplement]) -> Void

    @Environment(\.locale) private var locale

    private var suggestedPlan: [UUID: SupplementMoment] {
        SupplementPlanEngine.suggestion(for: supplements, times: times)
    }

    var body: some View {
        let slots = SupplementPlanEngine.slots(supplements, times: times)
        let clashes = SupplementPlanEngine.clashes(supplements, times: times)
        let matches = SupplementPlanEngine.matches(supplements)
        let suggestion = suggestedPlan
        let unplaced = supplements.filter { $0.moment == nil }
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("Your day")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)

            if slots.isEmpty {
                Text("Place them on your day: what to take fasted, with which meal and before bed.")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    ForEach(slots) { slot in
                        slotRow(slot)
                    }
                }
            }

            if !unplaced.isEmpty, !slots.isEmpty {
                Text("Not placed yet: \(names(unplaced))")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(SupplementLabelEngine.excesses(supplements, food: foodIntake)) { excess in
                noteRow(
                    symbol: "exclamationmark.octagon.fill",
                    tint: AppColor.warning,
                    title: Text("\(nutrientName(excess.catalogID)): \(amountText(excess.total)) \(excess.unit) a day, above the \(amountText(excess.limit)) \(excess.unit) upper limit"),
                    detail: excessDetail(excess)
                )
            }

            ForEach(clashes) { clash in
                noteRow(
                    symbol: "exclamationmark.triangle.fill",
                    tint: AppColor.warning,
                    title: Text("Keep \(clash.first.name) and \(clash.second.name) \(clash.hours) h apart"),
                    detail: clash.why.text(locale)
                )
            }

            ForEach(matches) { match in
                noteRow(
                    symbol: "plus.circle.fill",
                    tint: AppColor.accentPrimary,
                    title: Text("\(match.first.name) and \(match.second.name) go well together"),
                    detail: match.why.text(locale)
                )
            }

            if SupplementPlanEngine.differs(suggestion, from: supplements) {
                GlassButton(title: "Use the suggested times", icon: "wand.and.stars", style: .secondary, isFullWidth: true) {
                    Haptics.success()
                    onApply(SupplementPlanEngine.applying(suggestion, to: supplements, times: times))
                }
                .accessibilityHint(Text("Moves each supplement to the moment that suits it, apart from those that shouldn't be taken together"))
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
    }

    private func slotRow(_ slot: SupplementPlanEngine.Slot) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Image(systemName: slot.moment.symbol)
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.accentLight)
                .frame(width: Spacing.xxl)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.sm) {
                    Text(slot.moment.title)
                        .font(AppFont.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(Supplement(name: "", minuteOfDay: slot.minute).timeText() ?? "")
                        .font(AppFont.chipText)
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textTertiary)
                }
                Text(names(slot.supplements))
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func noteRow(symbol: String, tint: Color, title: Text, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Image(systemName: symbol)
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: Spacing.xxl)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                title
                    .font(AppFont.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textPrimary)
                Text(detail)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func nutrientName(_ catalogID: String) -> String {
        SupplementCatalog.entry(id: catalogID)?.name.text(locale) ?? catalogID
    }

    private func amountText(_ amount: Double) -> String {
        amount.formatted(.number.precision(.fractionLength(0)))
    }

    private func excessDetail(_ excess: SupplementLabelEngine.Excess) -> String {
        guard excess.fromFood > 0 else {
            return String(localized: "From \(names(excess.sources)). Ask a doctor or pharmacist before taking this much.")
        }
        return String(localized: "From \(names(excess.sources)), plus about \(amountText(excess.fromFood)) \(excess.unit) a day from your food. Ask a doctor or pharmacist before taking this much.")
    }

    private func names(_ supplements: [Supplement]) -> String {
        supplements.map(\.name).formatted(.list(type: .and))
    }
}
