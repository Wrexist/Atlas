import SwiftUI

/// Everything the catalog knows about one supplement: what it's for, how
/// strong the evidence is, the dose, when to take it, what it goes with,
/// what to keep apart and what to watch out for, with the source it was
/// checked against. Pushed from the catalog and from a supplement's
/// settings.
struct SupplementInfoView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let entry: SupplementCatalogEntry
    /// Nil hides the add button (opened from the supplement itself).
    var onAdd: (() -> Void)?

    @Environment(DataStore.self) private var dataStore
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL

    private struct Relation: Identifiable {
        let id: String
        let why: String
        let hours: Int?
    }

    /// The user's list, to mark which pairings they already take.
    private var supplements: [Supplement] {
        dataStore.profile.supplements
    }

    private var isOnList: Bool {
        supplements.contains { SupplementCatalog.entry(for: $0)?.id == entry.id }
    }

    private var onListIDs: Set<String> {
        Set(supplements.compactMap { SupplementCatalog.entry(for: $0)?.id })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                header
                let personal = SupplementSafetyEngine.warnings(for: entry, facts: dataStore.profile.healthFacts)
                if !personal.isEmpty {
                    personalWarnings(personal)
                }
                factsCard
                if !entry.pairsWith.isEmpty {
                    relationSection(
                        title: "Goes well with",
                        symbol: "plus.circle",
                        rows: entry.pairsWith.map { Relation(id: $0.id, why: $0.why.text(locale), hours: nil) }
                    )
                }
                if !entry.separateFrom.isEmpty {
                    relationSection(
                        title: "Keep apart from",
                        symbol: "arrow.left.arrow.right",
                        rows: entry.separateFrom.map { Relation(id: $0.id, why: $0.why.text(locale), hours: $0.hours) }
                    )
                }
                if !entry.cautions.isEmpty {
                    cautionsSection
                }
                sourceFooter
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.lg)
            .padding(.bottom, Spacing.xxxl)
            .readableContentWidth()
        }
        .background(AppColor.background.ignoresSafeArea())
        .navigationTitle(entry.name.text(locale))
        .navigationBarTitleDisplayMode(.inline)
        .pinnedFooter {
            if let onAdd {
                PrimaryCTAButton(title: isOnList ? "On your list" : "Add to my supplements", icon: isOnList ? "checkmark" : "plus") {
                    onAdd()
                }
                .disabled(isOnList)
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.xl)
                .padding(.bottom, Spacing.sm)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: Spacing.lg) {
            Image(systemName: entry.symbol)
                .font(AppFont.scaled(24, weight: .semibold, relativeTo: .title2, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(AppColor.accentLight)
                .frame(width: 64, height: 64)
                .background(Circle().fill(AppColor.accentPrimary.opacity(0.15)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                EvidenceMeter(evidence: entry.evidence)
                Text(entry.benefit.text(locale))
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Dose and timing

    private var factsCard: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            factRow(symbol: "scalemass", title: Text("Usual dose"), text: entry.dose.text(locale))
            Divider().overlay(AppColor.glassBorder)
            factRow(symbol: entry.timing.symbol, title: Text(entry.timing.title), text: entry.timingNote.text(locale))
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
    }

    private func factRow(symbol: String, title: Text, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Image(systemName: symbol)
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.accentLight)
                .frame(width: Spacing.xxl)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                title
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                Text(text)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Pairings and separations

    private func relationSection(
        title: LocalizedStringKey,
        symbol: String,
        rows: [Relation]
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            sectionTitle(title)
            VStack(alignment: .leading, spacing: Spacing.md) {
                ForEach(rows) { row in
                    relationRow(id: row.id, why: row.why, hours: row.hours, symbol: symbol)
                }
            }
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: Spacing.controlCornerRadius)
        }
    }

    private func relationRow(id: String, why: String, hours: Int?, symbol: String) -> some View {
        let other = SupplementCatalog.entry(id: id)
        let name = other?.name.text(locale) ?? id
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Image(systemName: other?.symbol ?? symbol)
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.accentLight)
                .frame(width: Spacing.xxl)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.sm) {
                    Text(name)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    if let hours {
                        Text("\(hours) h apart")
                            .font(AppFont.chipText)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    if onListIDs.contains(id) {
                        Text("On your list")
                            .font(AppFont.chipText)
                            .foregroundStyle(AppColor.accentInkOnWash)
                    }
                }
                Text(why)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - For you

    private func personalWarnings(_ warnings: [SupplementSafetyEngine.Warning]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("For you")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
            ForEach(warnings) { warning in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                    Image(systemName: warning.level == .avoid ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(AppColor.warning)
                        .frame(width: Spacing.xxl)
                        .accessibilityHidden(true)
                    Text(warning.text)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("supplementPersonalWarnings")
    }

    // MARK: - Cautions and source

    private var cautionsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            sectionTitle("Good to know")
            VStack(alignment: .leading, spacing: Spacing.md) {
                ForEach(entry.cautions, id: \.self) { caution in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(AppFont.scaled(11, weight: .semibold))
                            .foregroundStyle(AppColor.warning)
                            .frame(width: Spacing.xxl)
                            .accessibilityHidden(true)
                        Text(caution.text(locale))
                            .font(AppFont.subheadline)
                            .foregroundStyle(AppColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: Spacing.controlCornerRadius)
        }
    }

    private var sourceFooter: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Button {
                openURL(entry.source)
            } label: {
                Label("Read the source: \(entry.source.host() ?? "")", systemImage: "arrow.up.right.square")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.accentInkOnWash)
                    .frame(minHeight: Spacing.minimumHitTarget)
            }
            .buttonStyle(.plain)
            Text("General information, not medical advice. Talk to a doctor or pharmacist if you take medicine, are pregnant or have a health condition.")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(AppFont.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(AppColor.textSecondary)
    }
}

/// Three dots and a label: how well studied a supplement is.
struct EvidenceMeter: View {
    let evidence: SupplementCatalogEntry.Evidence

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(0..<3, id: \.self) { index in
                Group {
                    if index < evidence.dots {
                        Circle().fill(AppColor.accentPrimary)
                    } else {
                        Circle().strokeBorder(AppColor.textTertiary, lineWidth: 1)
                    }
                }
                .frame(width: 6, height: 6)
            }
            Text(evidence.title)
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(evidence.title))
    }
}
