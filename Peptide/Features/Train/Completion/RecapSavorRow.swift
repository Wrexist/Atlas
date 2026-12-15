import SwiftUI

/// One optional question under a fresh recap: what felt best. A moment
/// named is a moment savored; one pick, kept on this phone with the day's
/// wins, and a second tap takes it back.
struct RecapSavorRow: View {
    let day: Date

    @State private var store = WinsJournalStore.shared

    private var picked: WinsDay.Savor? {
        store.day(on: day)?.savors.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("What felt best?")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.chipSpacing) {
                    ForEach(WinsDay.Savor.allCases) { savor in
                        GlassChip(verbatim: savor.title, isSelected: picked == savor) {
                            store.setSavor(picked == savor ? nil : savor, on: day)
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recap-savor")
    }
}
