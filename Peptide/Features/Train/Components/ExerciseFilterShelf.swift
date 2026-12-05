import SwiftUI

/// The exercise filters, shared by the library and the workout picker:
/// one scrolling row of body tiles (each a small figure with its muscles
/// lit) and, under it, an equipment menu that lists only the kit the
/// current filters still hold, with counts. One row of tiles plus one
/// compact menu replaces two scrolling chip rows that both ran off the
/// screen edge.
struct ExerciseFilterShelf<Accessory: View>: View {
    @Binding var muscle: MuscleGroup?
    @Binding var equipment: EquipmentKind?
    /// Exercises per kind under the search and muscle filter.
    let equipmentCounts: [EquipmentKind: Int]
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            muscleRow
            HStack(spacing: Spacing.chipSpacing) {
                EquipmentMenu(selection: $equipment, counts: equipmentCounts)
                accessory()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.screenPadding)
        }
        .padding(.vertical, Spacing.sm)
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

extension ExerciseFilterShelf where Accessory == EmptyView {
    init(muscle: Binding<MuscleGroup?>, equipment: Binding<EquipmentKind?>, equipmentCounts: [EquipmentKind: Int]) {
        self.init(muscle: muscle, equipment: equipment, equipmentCounts: equipmentCounts) { EmptyView() }
    }
}

/// One body-region filter: the figure with the region lit over its name.
/// Selected tiles take the accent wash and ink, like a `.glass` chip; a
/// solid accent fill would swallow the lit muscles.
private struct MuscleGroupTile: View {
    let group: MuscleGroup?
    let isSelected: Bool
    let action: () -> Void

    private static let figureHeight = Spacing.xxxxl + Spacing.lg
    private static let minWidth = Spacing.xxxxl + Spacing.xxl

    var body: some View {
        Button {
            if !isSelected { Haptics.selection() }
            action()
        } label: {
            VStack(spacing: Spacing.xs) {
                MuscleGroupFigure(group: group)
                    .frame(height: Self.figureHeight)
                Text(group?.shortName ?? String(localized: "All"))
                    .font(AppFont.chipText)
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(isSelected ? AppColor.accentInkOnWash : AppColor.textSecondary)
            }
            .padding(.vertical, Spacing.sm)
            .padding(.horizontal, Spacing.sm)
            .frame(minWidth: Self.minWidth)
            .glassControl(
                .rect(cornerRadius: Spacing.smallCornerRadius),
                tint: isSelected ? AppColor.accentPrimary.opacity(0.18) : nil,
                border: isSelected ? AppColor.accentPrimary.opacity(0.4) : AppColor.glassBorder,
                interactive: false
            )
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
                    Text(verbatim: "\(kind.displayName)  \(counts[kind, default: 0].formatted())")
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
