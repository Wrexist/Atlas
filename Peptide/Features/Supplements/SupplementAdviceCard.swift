import SwiftUI

/// Suggestions drawn from the user's own last weeks — training, meals,
/// sleep and daylight — each with the numbers behind it, plus the
/// supplements on the list that are mostly not getting taken.
struct SupplementAdviceCard: View {
    let advice: [SupplementAdviceEngine.Advice]
    let slipping: [SupplementAdviceEngine.Slipping]
    let facts: HealthFacts?
    let onAdd: (SupplementCatalogEntry) -> Void
    let onDismiss: (String) -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if !advice.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Suggested for you")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("From your training, meals, sleep and daylight lately.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(advice) { item in
                    if let entry = SupplementCatalog.entry(id: item.catalogID) {
                        adviceRow(item, entry: entry)
                    }
                }
                Text("General information, not medical advice. Talk to a doctor or pharmacist if you take medicine, are pregnant or have a health condition.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !slipping.isEmpty {
                if !advice.isEmpty {
                    Divider().overlay(AppColor.glassBorder)
                }
                slippingSection
            }

        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
    }

    private func adviceRow(_ item: SupplementAdviceEngine.Advice, entry: SupplementCatalogEntry) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            NavigationLink {
                SupplementInfoView(entry: entry, onAdd: { onAdd(entry) })
            } label: {
                HStack(alignment: .center, spacing: Spacing.md) {
                    Image(systemName: entry.symbol)
                        .font(AppFont.scaled(16, weight: .semibold))
                        .foregroundStyle(AppColor.accentLight)
                        .frame(width: Spacing.minimumHitTarget, height: Spacing.minimumHitTarget)
                        .background(Circle().fill(AppColor.accentPrimary.opacity(0.15)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(entry.name.text(locale))
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        EvidenceMeter(evidence: entry.evidence)
                    }
                    Spacer(minLength: Spacing.sm)
                    Image(systemName: "chevron.right")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(AppColor.textTertiary)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))
            .accessibilityElement(children: .combine)

            Text(item.reason)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            // Only "ask first" rules can reach here; "avoid" ones are never suggested.
            ForEach(SupplementSafetyEngine.warnings(for: entry, facts: facts)) { warning in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.warning)
                        .accessibilityHidden(true)
                    Text(warning.text)
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }

            HStack(spacing: Spacing.sm) {
                GlassButton(title: "Add", icon: "plus", style: .primary, fillsRow: true) {
                    Haptics.success()
                    onAdd(entry)
                }
                Button {
                    Haptics.selection()
                    onDismiss(item.catalogID)
                } label: {
                    Text("Not for me")
                        .font(AppFont.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(AppColor.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.97))
            }
        }
        .accessibilityIdentifier("supplementAdvice-\(item.catalogID)")
    }

    /// One heading and one hint for every supplement that is mostly not
    /// getting checked off, so four of them don't repeat the same advice.
    private var slippingSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label {
                Text("Rarely checked off lately")
                    .font(AppFont.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textPrimary)
            } icon: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.accentLight)
            }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                ForEach(slipping) { item in
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: item.supplement.name)
                            .foregroundStyle(AppColor.textPrimary)
                        Spacer(minLength: Spacing.sm)
                        Text("\(item.takenDays) of \(item.window) days")
                            .monospacedDigit()
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    .font(AppFont.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
            Text("Tie each to a meal you never skip and turn on its reminder, or remove the ones you've stopped.")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
