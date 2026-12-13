import SwiftUI

/// The foods an Ask Atlas answer mentions, checked against the shopping
/// list first: what's already on it or at home starts unticked and says
/// so, the rest starts ticked. One tap adds the ticked ones.
struct AddToShoppingSheet: View {
    let mentions: [FoodMentionEngine.Mention]
    let onAdded: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var store = ShoppingListStore.shared
    @State private var picked: Set<String>
    /// Worked out once when the sheet opens rather than per row on every
    /// tick: matching each food to a recipe ingredient is fuzzy and slow.
    private let statuses: [String: Status]

    private enum Status { case onList, atHome, new }

    init(mentions: [FoodMentionEngine.Mention], onAdded: @escaping () -> Void) {
        self.mentions = mentions
        self.onAdded = onAdded
        let statuses = Dictionary(
            mentions.map { ($0.id, Self.status(of: $0, entries: ShoppingListStore.shared.entries, pantry: PantryStore.shared)) },
            uniquingKeysWith: { first, _ in first }
        )
        self.statuses = statuses
        _picked = State(initialValue: Set(mentions.filter { statuses[$0.id] == .new }.map(\.id)))
    }

    private static func status(of mention: FoodMentionEngine.Mention, entries: [ShoppingEntry], pantry: PantryStore) -> Status {
        let key = ShoppingListEngine.pantryKey(for: mention.name, ingredients: RecipeLibraryEngine.allIngredients)
        let name = ShoppingListEngine.normalizedName(mention.name)
        let onList = entries.contains { entry in
            !entry.isChecked && (key != nil ? entry.pantryKey == key : ShoppingListEngine.normalizedName(entry.name) == name)
        }
        if onList { return .onList }
        if let key, pantry.has(key) { return .atHome }
        return .new
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text("From this answer. Already on your list or at home is left unticked.")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: Spacing.xs) {
                        ForEach(mentions) { mention in
                            row(mention)
                        }
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.vertical, Spacing.lg)
            }
            .background(AppColor.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                PrimaryCTAButton(title: picked.count == 1 ? "Add 1 item" : "Add \(picked.count) items", icon: "cart.fill.badge.plus") {
                    add()
                }
                .disabled(picked.isEmpty)
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.vertical, Spacing.sm)
                .background { GlassBarBackground() }
            }
            .navigationTitle("Add to shopping list")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func row(_ mention: FoodMentionEngine.Mention) -> some View {
        let isPicked = picked.contains(mention.id)
        let status = statuses[mention.id] ?? .new
        return Button {
            AppAnimation.with(AppAnimation.springSnappy) {
                if picked.remove(mention.id) == nil { picked.insert(mention.id) }
            }
            Haptics.selection()
        } label: {
            HStack(spacing: Spacing.md) {
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .font(AppFont.scaled(24, weight: .regular))
                    .foregroundStyle(isPicked ? AppColor.accentPrimary : AppColor.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(mention.name)
                        .font(AppFont.body.weight(.medium))
                        .foregroundStyle(AppColor.textPrimary)
                    switch status {
                    case .onList:
                        Label("Already on your list", systemImage: "cart.fill")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                    case .atHome:
                        Label("At home", systemImage: "house.fill")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.success)
                    case .new:
                        EmptyView()
                    }
                }
                Spacer(minLength: Spacing.sm)
                if !mention.quantity.isEmpty {
                    Text(ShoppingListEngine.quantityText(mention.quantity))
                        .font(AppFont.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textSecondary)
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

    private func add() {
        let items = mentions.filter { picked.contains($0.id) }.map { (name: $0.name, quantity: $0.quantity) }
        store.add(items, origin: .askAtlas)
        Haptics.success()
        onAdded()
        dismiss()
    }
}
