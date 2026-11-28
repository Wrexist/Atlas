import SwiftUI

struct PeptideRow: View {
    let peptide: Peptide

    var body: some View {
        HStack(spacing: Spacing.md) {
            // Ink like every other icon: a hue per category turned the
            // list into a patchwork. The glyph still marks the category,
            // and VoiceOver reads it as the value, so the row stays two
            // lines tall.
            IconTile(peptide.imageSystemName, size: 48)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(peptide.abbreviation)
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)

                Text(peptide.name)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(Spacing.md)
        // A flat inset surface, not a live glass effect: 200+ of these sit
        // in one lazy list, and per-row glass made scrolling heavy and busy.
        .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(peptide.abbreviation), \(peptide.name)")
        .accessibilityValue(peptide.category.displayName)
        .accessibilityHint("Opens peptide details")
    }
}

#Preview {
    ZStack {
        AppColor.background.ignoresSafeArea()
        VStack(spacing: Spacing.md) {
            PeptideRow(peptide: MockPeptides.bpc157)
            PeptideRow(peptide: MockPeptides.semax)
        }
        .padding(Spacing.screenPadding)
    }
    .preferredColorScheme(.dark)
}
