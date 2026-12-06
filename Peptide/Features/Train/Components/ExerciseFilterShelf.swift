import SwiftUI

/// The exercise filters, shared by the library and the workout picker:
/// one scrolling row of body tiles (each a small figure with its muscles
/// lit) and, under it, an equipment menu that lists only the kit the
/// current filters still hold, with counts, plus whatever the screen adds
/// after the menu and at the trailing end. One row of tiles plus one
/// compact row replaces two scrolling chip rows that both ran off the
/// screen edge.
struct ExerciseFilterShelf<Accessory: View, Trailing: View>: View {
    @Binding var muscle: MuscleGroup?
    @Binding var equipment: EquipmentKind?
    /// Exercises per kind under the search and muscle filter.
    let equipmentCounts: [EquipmentKind: Int]
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            muscleRow
            HStack(spacing: Spacing.chipSpacing) {
                EquipmentMenu(selection: $equipment, counts: equipmentCounts)
                accessory()
                Spacer(minLength: 0)
                trailing()
            }
            .padding(.horizontal, Spacing.screenPadding)
        }
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.xs)
        // A hairline where the pinned shelf meets the scrolling list, so
        // rows slide under an edge rather than being cut off in mid-air.
        .overlay(alignment: .bottom) {
            Rectangle().fill(AppColor.glassBorder).frame(height: 0.5)
        }
    }

    private var muscleRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.chipSpacing) {
                    MuscleGroupTile(group: nil, isSelected: muscle == nil) { muscle = nil }
                    ForEach(MuscleGroup.allCases) { group in
                        MuscleGroupTile(group: group, isSelected: muscle == group) {
                            muscle = (muscle == group) ? nil : group
                        }
                        .id(group)
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
            }
            // A pick made elsewhere (the body map) can land on a tile
            // that's scrolled off-screen; bring it into view.
            .onChange(of: muscle) { _, group in
                guard let group else { return }
                AppAnimation.with(AppAnimation.springSnappy) {
                    proxy.scrollTo(group, anchor: .center)
                }
            }
        }
    }
}

extension ExerciseFilterShelf where Accessory == EmptyView, Trailing == EmptyView {
    init(muscle: Binding<MuscleGroup?>, equipment: Binding<EquipmentKind?>, equipmentCounts: [EquipmentKind: Int]) {
        self.init(muscle: muscle, equipment: equipment, equipmentCounts: equipmentCounts,
                  accessory: { EmptyView() }, trailing: { EmptyView() })
    }
}

/// One body-region filter: the figure with the region lit over its name.
/// Every tile is the same width so the row keeps one rhythm. A selected
/// tile keeps its neutral fill and takes an accent ring and label; an
/// accent wash would sit under the lit muscles and swallow them.
private struct MuscleGroupTile: View {
    let group: MuscleGroup?
    let isSelected: Bool
    let action: () -> Void

    @ScaledMetric(relativeTo: .footnote) private var width: CGFloat = 76
    private static let figureHeight = Spacing.xxxxl + Spacing.xl

    var body: some View {
        Button {
            if !isSelected { Haptics.selection() }
            action()
        } label: {
            VStack(spacing: Spacing.xs) {
                MuscleGroupFigure(group: group)
                    .frame(height: Self.figureHeight)
                Text(group?.displayName ?? String(localized: "All"))
                    .font(AppFont.chipText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(isSelected ? AppColor.accentInkOnWash : AppColor.textSecondary)
            }
            .padding(.vertical, Spacing.sm)
            .padding(.horizontal, Spacing.xs)
            .frame(width: width)
            .glassControl(.rect(cornerRadius: Spacing.smallCornerRadius), interactive: false)
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                        .stroke(AppColor.accentPrimary, lineWidth: 1.5)
                }
            }
            .appAnimation(AppAnimation.quick, value: isSelected)
        }
        .buttonStyle(.scalePress)
        .accessibilityLabel(group?.displayName ?? String(localized: "All muscles"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("muscle-tile-\(group?.rawValue ?? "all")")
    }
}

/// Equipment as one menu instead of a second scrolling row. Kinds the
/// current filters leave empty are left out; the picked kind always stays.
private struct EquipmentMenu: View {
    @Binding var selection: EquipmentKind?
    let counts: [EquipmentKind: Int]

    private var kinds: [EquipmentKind] {
        EquipmentKind.allCases.filter { counts[$0, default: 0] > 0 || $0 == selection }
    }

    var body: some View {
        Menu {
            Picker(selection: $selection) {
                Text("Any equipment").tag(EquipmentKind?.none)
                ForEach(kinds) { kind in
                    // Two texts: the menu shows the count as a muted subtitle
                    // instead of run on after the name.
                    VStack {
                        Text(kind.displayName)
                        Text(verbatim: counts[kind, default: 0].formatted())
                    }
                    .tag(Optional(kind))
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: Spacing.xs) {
                GlyphImage(glyph: selection?.glyph ?? .system("dumbbell"))
                Text(selection?.displayName ?? String(localized: "Equipment"))
                    .font(AppFont.chipText)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(AppFont.scaled(11, weight: .semibold))
            }
            .foregroundStyle(selection == nil ? AppColor.textSecondary : AppColor.accentInkOnWash)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.xs + Spacing.xxs)
            .glassControl(
                .capsule,
                tint: selection == nil ? nil : AppColor.accentPrimary.opacity(0.18),
                border: selection == nil ? AppColor.glassBorder : AppColor.accentPrimary.opacity(0.4),
                interactive: false
            )
            .appAnimation(AppAnimation.quick, value: selection)
            .minimumHitArea()
        }
        .accessibilityLabel("Equipment")
        .accessibilityValue(selection?.displayName ?? String(localized: "Any equipment"))
        .accessibilityIdentifier("exercise-equipment-menu")
    }
}
