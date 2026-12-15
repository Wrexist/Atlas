import SwiftUI

/// A curated habit the user can create in one tap from an empty state, so
/// the first win (and first streak) is seconds away instead of a trip
/// through the full editor. Icons + tints are drawn from
/// `HabitIconCatalog` / `HabitTintCatalog` so a starter habit opens
/// cleanly in the editor afterward.
struct HabitTemplate: Identifiable {
    let id = UUID()
    let name: String
    let iconSymbol: String
    let tintHex: UInt32
    let targetValue: Int?
    let category: HabitCategory
    let schedule: HabitSchedule = .daily

    /// Builds the habit; `sortIndex` 0 lets `DataStore.addHabit` append it
    /// to the bottom.
    func makeHabit() -> Habit {
        Habit(
            name: name,
            iconSymbol: iconSymbol,
            tintHex: tintHex,
            schedule: schedule,
            targetValue: targetValue,
            category: category
        )
    }

    static let starters: [HabitTemplate] = [
        HabitTemplate(name: String(localized: "Drink water"), iconSymbol: "drop.fill", tintHex: 0x6B8AFF, targetValue: 8, category: .health),
        HabitTemplate(name: String(localized: "10-min walk"), iconSymbol: "shoeprints.fill", tintHex: 0x5BC489, targetValue: nil, category: .fitness),
        HabitTemplate(name: String(localized: "Read"), iconSymbol: "book.fill", tintHex: 0xC59FFF, targetValue: nil, category: .learning),
        HabitTemplate(name: String(localized: "Stretch"), iconSymbol: "figure.cooldown", tintHex: 0x4CB8C4, targetValue: nil, category: .fitness),
        HabitTemplate(name: String(localized: "Meditate"), iconSymbol: "leaf.fill", tintHex: 0x9B72CF, targetValue: nil, category: .mindfulness),
        HabitTemplate(name: String(localized: "Vitamins"), iconSymbol: "pills.fill", tintHex: 0xD4A844, targetValue: nil, category: .health),
    ]
}

/// Horizontal row of one-tap "quick start" habit chips for the habits
/// empty state. Presentational — the parent supplies `onPick` (which
/// creates the habit via `DataStore.addHabit`). Sits inside a card with
/// `Spacing.cardPadding` insets: the scroller bleeds to the card's edges
/// and clips there, so chips scroll under the edge instead of over it.
struct StarterHabitSuggestions: View {
    var templates: [HabitTemplate] = HabitTemplate.starters
    let onPick: (HabitTemplate) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Quick start")
                .font(AppFont.eyebrow)
                .textCase(.uppercase)
                .tracking(1.2)
                .foregroundStyle(AppColor.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.chipSpacing) {
                    ForEach(templates) { template in
                        chip(template)
                    }
                }
            }
            .contentMargins(.horizontal, Spacing.cardPadding, for: .scrollContent)
            .padding(.horizontal, -Spacing.cardPadding)
        }
    }

    private func chip(_ template: HabitTemplate) -> some View {
        Button {
            AppAnimation.with(AppAnimation.springSnappy) { onPick(template) }
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: template.iconSymbol)
                    .font(AppFont.scaled(11, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(AppColor.textSecondary)
                    .accessibilityHidden(true)
                Text(template.name)
                    .font(AppFont.scaled(13, weight: .medium))
                    .foregroundStyle(AppColor.textPrimary)
                Image(systemName: "plus")
                    .font(AppFont.scaled(11, weight: .medium))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .glassSurfaceCapsule()
            .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.95))
        .accessibilityLabel("Add habit: \(template.name)")
    }
}

/// Vertical "quick start" list for the Habits tab's empty state: one row
/// per featured template with an add glyph, so every option is visible
/// without a sideways scroll, and a last row into the whole library.
/// Presentational: the parent adds the habit or opens its editor.
struct HabitTemplateList: View {
    var templates: [HabitCatalogTemplate] = HabitTemplateCatalog.featured
    let onPick: (HabitCatalogTemplate) -> Void
    let onSeeAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Quick start")
                .font(AppFont.eyebrow)
                .textCase(.uppercase)
                .tracking(1.2)
                .foregroundStyle(AppColor.textSecondary)

            VStack(spacing: 0) {
                ForEach(templates) { template in
                    row(template)
                    divider
                }
                seeAllRow
            }
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        }
    }

    private var divider: some View {
        Divider()
            .overlay(AppColor.glassBorder)
            .padding(.horizontal, Spacing.cardPadding)
    }

    private func row(_ template: HabitCatalogTemplate) -> some View {
        Button {
            AppAnimation.with(AppAnimation.springSnappy) { onPick(template) }
        } label: {
            HStack(spacing: Spacing.md) {
                IconTile(template.iconSymbol)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(template.title)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(template.summary)
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                }
                .multilineTextAlignment(.leading)

                Spacer(minLength: 0)

                Image(systemName: "plus.circle.fill")
                    .font(AppFont.scaled(20, weight: .semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.cardPadding)
            .padding(.vertical, Spacing.md)
            .contentShape(.rect)
        }
        .buttonStyle(.cardPress)
        .accessibilityElement(children: .combine)
        .accessibilityHint(template.opensEditor ? Text("Opens it to check the reminder") : Text("Adds it to your habits"))
        .accessibilityIdentifier("template-\(template.id)")
    }

    private var seeAllRow: some View {
        Button(action: onSeeAll) {
            HStack(spacing: Spacing.md) {
                IconTile("square.grid.2x2")
                Text("See all templates")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Spacing.cardPadding)
            .padding(.vertical, Spacing.md)
            .contentShape(.rect)
        }
        .buttonStyle(.cardPress)
        .accessibilityIdentifier("see-all-templates")
    }
}
