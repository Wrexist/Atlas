import SwiftUI

/// The end of a shop: what was bought can go straight into the fridge,
/// freezer or cupboard with a use-by day, so the fridge, recipes and next
/// week's list all know it's home. Only food the fridge tracks is
/// offered; household things and supplements just leave the basket.
struct FinishTripSheet: View {
    let rows: [ShoppingListEngine.Row]
    /// The keys of the rows to put away; empty for "just empty the basket".
    let onFinish: (Set<String>) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picked: Set<String>

    init(rows: [ShoppingListEngine.Row], onFinish: @escaping (Set<String>) -> Void) {
        let food = rows.filter { ShoppingListEngine.homePlace(for: $0.aisle) != nil }
        self.rows = food
        self.onFinish = onFinish
        _picked = State(initialValue: Set(food.map(\.key)))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text("Put what you bought away, and the fridge, recipes and your next list know it's home.")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: Spacing.xs) {
                        ForEach(rows) { row in
                            rowView(row)
                        }
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.vertical, Spacing.lg)
            }
            .background(AppColor.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: Spacing.sm) {
                    PrimaryCTAButton(
                        title: picked.isEmpty ? "Empty the basket" : "Put \(picked.count) away",
                        icon: picked.isEmpty ? "basket.fill" : "refrigerator.fill"
                    ) {
                        finish(picked)
                    }
                    if !picked.isEmpty {
                        GlassButton(title: "Just empty the basket", style: .ghost) {
                            finish([])
                        }
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.vertical, Spacing.sm)
                .background { GlassBarBackground().ignoresSafeArea(edges: .bottom) }
            }
            .navigationTitle("Shopping done")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func rowView(_ row: ShoppingListEngine.Row) -> some View {
        let isPicked = picked.contains(row.key)
        let place = ShoppingListEngine.homePlace(for: row.aisle) ?? .pantry
        return Button {
            AppAnimation.with(AppAnimation.springSnappy) {
                if picked.remove(row.key) == nil { picked.insert(row.key) }
            }
            Haptics.selection()
        } label: {
            HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: Spacing.md) {
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .font(AppFont.scaled(24, weight: .regular, in: min(typeSize, .accessibility1)))
                    .foregroundStyle(isPicked ? AppColor.accentPrimary : AppColor.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                textLayout {
                    Text(row.name)
                        .font(AppFont.body.weight(.medium))
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Label(place.label, systemImage: place.icon)
                        .font(AppFont.caption2.weight(.semibold))
                        .foregroundStyle(isPicked ? AppColor.textSecondary : AppColor.textTertiary)
                        .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil, alignment: .leading)
                }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .frame(minHeight: 60)
            .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
            .contentShape(.rect)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.97))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }

    /// Name and place side by side; stacked at accessibility sizes so a
    /// long name keeps its words whole.
    private var textLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xxs))
            : AnyLayout(HStackLayout(spacing: Spacing.sm))
    }

    private func finish(_ keys: Set<String>) {
        onFinish(keys)
        dismiss()
    }
}
