import SwiftUI

/// The whole supplement catalog: search by name, narrow by goal, open one
/// to read how and when to take it, add it from there.
struct SupplementCatalogView: View {
    let onAdd: (SupplementCatalogEntry) -> Void

    @Environment(DataStore.self) private var dataStore
    @Environment(\.locale) private var locale
    @State private var query = ""
    @State private var goal: SupplementCatalogEntry.Goal?

    private var results: [SupplementCatalogEntry] {
        SupplementCatalog.search(query, goal: goal, locale: locale)
    }

    private var onListIDs: Set<String> {
        Set(dataStore.profile.supplements.compactMap { SupplementCatalog.entry(for: $0)?.id })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                goalChips
                let matches = results
                if matches.isEmpty {
                    EmptyStateView(
                        icon: "magnifyingglass",
                        title: "No match",
                        message: "Try another name, or add it as your own from the list.",
                        style: .compact
                    )
                } else {
                    LazyVStack(spacing: Spacing.sm) {
                        ForEach(matches) { entry in
                            row(entry)
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.xxxl)
            .readableContentWidth()
        }
        .background(AppColor.background.ignoresSafeArea())
        .navigationTitle("All supplements")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search supplements"))
    }

    // MARK: - Goals

    private var goalChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                goalChip(nil, title: String(localized: "All"))
                ForEach(SupplementCatalogEntry.Goal.allCases) { option in
                    goalChip(option, title: option.title)
                }
            }
        }
        .scrollClipDisabled()
    }

    private func goalChip(_ option: SupplementCatalogEntry.Goal?, title: String) -> some View {
        let isSelected = goal == option
        return Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.springSnappy) { goal = option }
        } label: {
            Text(title)
                .font(AppFont.chipText)
                .foregroundStyle(isSelected ? AppColor.accentInkOnWash : AppColor.textPrimary)
                .padding(.horizontal, Spacing.md)
                .frame(minHeight: Spacing.minimumHitTarget)
                .glassControl(
                    .capsule,
                    tint: isSelected ? AppColor.accentPrimary.opacity(0.18) : nil,
                    border: isSelected ? AppColor.glassBorderActive : AppColor.glassBorder,
                    interactive: false
                )
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    // MARK: - Rows

    private func row(_ entry: SupplementCatalogEntry) -> some View {
        let isOnList = onListIDs.contains(entry.id)
        let isAvoided = SupplementSafetyEngine.isAdvisedAgainst(entry, facts: dataStore.profile.healthFacts)
        return NavigationLink {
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
                    HStack(spacing: Spacing.sm) {
                        Text(entry.name.text(locale))
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        if isOnList {
                            Text("On your list")
                                .font(AppFont.chipText)
                                .foregroundStyle(AppColor.accentInkOnWash)
                        } else if isAvoided {
                            Text("Not for you")
                                .font(AppFont.chipText)
                                .foregroundStyle(AppColor.warning)
                        }
                    }
                    Text(entry.benefit.text(locale))
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    EvidenceMeter(evidence: entry.evidence)
                }
                Spacer(minLength: Spacing.sm)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: Spacing.controlCornerRadius)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("supplementCatalogRow-\(entry.id)")
    }
}
