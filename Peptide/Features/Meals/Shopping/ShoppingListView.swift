import SwiftUI
import UIKit

/// The one shopping list, built for the shop floor: what's left to buy by
/// aisle in the order a Swedish supermarket is walked, rows big enough to
/// tick with a thumb while the other hand pushes the trolley, and a tick
/// that drops the row into the basket at the bottom with a haptic tap.
/// The add field and Finish sit in the thumb zone; the screen stays awake
/// while the list is open; nothing needs a network.
///
/// Weekly prep keeps its ingredients on here by itself; "Plan my day",
/// recipes and Ask Atlas add to it; whatever the fridge or an "At home"
/// tick has waits folded away under "At home already".
struct ShoppingListView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var store = ShoppingListStore.shared
    @State private var pantry = PantryStore.shared
    @State private var prep = WeeklyPrepStore.shared
    @State private var newItem = ""
    @FocusState private var isAdding: Bool
    @State private var showsAtHome = false
    @State private var isToastShowing = false
    @State private var toastMessage: LocalizedStringResource = ""
    @State private var toastID = 0
    @State private var undo: Undo?
    @State private var showsFinish = false
    @State private var fridge = FridgeStore.shared
    @Namespace private var rowSpace

    /// What the toast's Undo takes back.
    private enum Undo {
        case checked(ShoppingListEngine.Row)
        /// The emptied basket, and the fridge as it was before the bought
        /// food went in.
        case finished([ShoppingEntry], fridge: (products: [FridgeProduct], items: [FridgeItem])?)
        case removed([ShoppingEntry])
    }

    var body: some View {
        let layout = store.layout(pantry: pantry.keys)
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                ShoppingTripHeader(layout: layout)
                if layout.isEmpty {
                    emptyState
                } else {
                    ForEach(layout.toBuy) { group in
                        aisleCard(group)
                    }
                    if !layout.atHome.isEmpty {
                        atHomeCard(layout.atHome)
                    }
                    if !layout.inBasket.isEmpty {
                        basketCard(layout.inBasket)
                    }
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.vertical, Spacing.lg)
            .readableContentWidth()
        }
        .accessibilityIdentifier("shopping-list")
        .scrollDismissesKeyboard(.interactively)
        .background(AppColor.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomBar(layout)
        }
        .navigationTitle("Shopping list")
        .navigationBarTitleDisplayMode(.inline)
        // In the store the add field and Finish sit where the thumb is;
        // the tab bar under them is only a mis-tap away from leaving.
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                // The bar sizes its own glyph; a scaled font overflows the
                // glass button at accessibility sizes.
                ShareLink(item: ShoppingListEngine.plainText(layout)) {
                    Label("Share list", systemImage: "square.and.arrow.up")
                        .labelStyle(.iconOnly)
                }
                .disabled(layout.toBuy.isEmpty)
            }
        }
        .overlay(alignment: .top) {
            SyncToast(
                isShowing: $isToastShowing,
                message: toastMessage,
                autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                action: .init(label: "Undo", perform: performUndo),
                presentationID: toastID
            )
            .padding(.top, Spacing.sm)
        }
        // A phone that locks between aisles costs a Face ID per tick.
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            #if DEBUG
            ShoppingListFixture.seedIfRequested(locale: locale)
            #endif
            store.syncWeeklyPrep(prep, locale: locale)
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .sheet(isPresented: $showsFinish) {
            FinishTripSheet(rows: layout.inBasket, onFinish: finishTrip)
                // At accessibility sizes half a screen holds only the buttons.
                .liquidGlassPresentation(detents: typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        }
    }

    // MARK: - Aisles

    private func aisleCard(_ group: ShoppingListEngine.AisleGroup) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                CardEyebrow(title: Text(group.aisle.title), icon: group.aisle.icon, tint: AppColor.accentLight)
                Spacer(minLength: Spacing.sm)
                Text("\(group.rows.count)")
                    .font(AppFont.chipText)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(AppColor.textTertiary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            VStack(spacing: Spacing.xs) {
                ForEach(group.rows) { row in
                    ShoppingItemRow(row: row, sources: sources(of: row), style: .toBuy) { toggle(row) }
                        .matchedGeometryEffect(id: row.id, in: rowSpace)
                        .contextMenu { rowMenu(row) }
                }
            }
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
    }

    @ViewBuilder
    private func rowMenu(_ row: ShoppingListEngine.Row) -> some View {
        Button(role: .destructive) {
            remove(row)
        } label: {
            Label("Remove from list", systemImage: "trash")
        }
    }

    // MARK: - At home

    private func atHomeCard(_ rows: [ShoppingListEngine.Row]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Button {
                AppAnimation.with(AppAnimation.springSnappy) { showsAtHome.toggle() }
                Haptics.selection()
            } label: {
                HStack(spacing: Spacing.sm) {
                    CardEyebrow(title: Text("At home already"), icon: "house.fill", tint: AppColor.textSecondary)
                    Image(systemName: "chevron.down")
                        .font(AppFont.scaled(13, weight: .semibold))
                        .foregroundStyle(AppColor.textTertiary)
                        .rotationEffect(.degrees(showsAtHome ? 180 : 0))
                    Spacer(minLength: Spacing.sm)
                    Text("\(rows.count)")
                        .font(AppFont.chipText)
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textTertiary)
                }
                .frame(minHeight: Spacing.minimumHitTarget)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsAtHome ? Text("Shown") : Text("Hidden"))
            .accessibilityHint(Text("In your fridge or ticked as at home"))
            if showsAtHome {
                VStack(spacing: Spacing.xs) {
                    ForEach(rows) { row in
                        AtHomeRow(row: row) { buyAnyway(row) }
                            .matchedGeometryEffect(id: row.id, in: rowSpace)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, Spacing.cardPadding)
        .padding(.vertical, showsAtHome ? Spacing.cardPadding : Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    // MARK: - Basket

    private func basketCard(_ rows: [ShoppingListEngine.Row]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                CardEyebrow(title: Text("In the basket"), icon: "basket.fill", tint: AppColor.success)
                Spacer(minLength: Spacing.sm)
                Text("\(rows.count)")
                    .font(AppFont.chipText)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(AppColor.textTertiary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("shopping-basket")
            VStack(spacing: Spacing.xs) {
                ForEach(rows) { row in
                    ShoppingItemRow(row: row, sources: [], style: .inBasket) { toggle(row) }
                        .matchedGeometryEffect(id: row.id, in: rowSpace)
                }
            }
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .transition(.opacity)
    }

    private var emptyState: some View {
        EmptyStateView(
            icon: "cart",
            title: "Nothing to buy",
            message: "Type below, or fill the list from Weekly prep, a recipe, Plan my day or Ask Atlas.",
            style: .compact
        )
    }

    // MARK: - Bottom bar

    private func bottomBar(_ layout: ShoppingListEngine.Layout) -> some View {
        // At accessibility sizes Finish shrinks to its glyph so the bar
        // stays one line and the list keeps the screen.
        let compact = typeSize.isAccessibilitySize
        return HStack(spacing: Spacing.sm) {
            GlassTextField(
                placeholder: "Add, e.g. 2 dl cream",
                text: $newItem,
                icon: "plus",
                focus: $isAdding
            )
            .submitLabel(.done)
            .onSubmit(addTyped)
            if isAdding || !newItem.isEmpty {
                Button(action: addTyped) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(AppFont.scaled(32, weight: .semibold, relativeTo: .title2))
                        .foregroundStyle(canAdd ? AppColor.accentPrimary : AppColor.textTertiary)
                        .minimumHitArea()
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.9))
                .disabled(!canAdd)
                .accessibilityLabel("Add to list")
                .transition(.scale.combined(with: .opacity))
            } else if !layout.inBasket.isEmpty {
                Group {
                    if compact {
                        GlassIconButton(icon: "checkmark", accessibilityLabel: "Finish", tinted: true, action: { startFinish(layout) })
                    } else {
                        GlassButton(title: "Finish", icon: "checkmark", style: .primary, action: { startFinish(layout) })
                    }
                }
                .accessibilityHint(Text("Empties the basket. What's still to buy stays."))
                .accessibilityIdentifier("shopping-finish")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
        // Without the tab bar the bar sits on the home indicator's inset;
        // its glass has to reach the screen edge or rows show beneath it.
        .background { GlassBarBackground().ignoresSafeArea(edges: .bottom) }
        .overlay(alignment: .top) {
            Rectangle().fill(AppColor.glassBorder).frame(height: 0.5)
        }
        .appAnimation(AppAnimation.springSnappy, value: isAdding)
        .appAnimation(AppAnimation.springSnappy, value: layout.inBasket.isEmpty)
    }

    private var canAdd: Bool {
        ShoppingListEngine.parseTyped(newItem) != nil
    }

    // MARK: - Sources

    /// Where a row came from, for its caption: "Weekly prep · Ask Atlas".
    private func sources(of row: ShoppingListEngine.Row) -> [String] {
        var seen: Set<String> = []
        return row.origins.compactMap { origin -> String? in
            let label: String? = switch origin {
            case .manual: nil
            case .weeklyPrep: String(localized: "Weekly prep")
            case .mealPlan: String(localized: "Plan my day")
            case .askAtlas: String(localized: "Ask Atlas")
            case .supplement: String(localized: "Supplements")
            case .recipe(let id): prep.recipes[id]?.displayName(locale: locale)
            }
            guard let label, seen.insert(label).inserted else { return nil }
            return label
        }
    }

    // MARK: - Actions

    private func toggle(_ row: ShoppingListEngine.Row) {
        let checking = !row.isChecked
        let lastOne = checking && store.layout(pantry: pantry.keys).toBuyCount == 1
        AppAnimation.with(AppAnimation.springSnappy) {
            store.setChecked(row.entryIDs, checking)
        }
        syncPrepBought(row, bought: checking)
        if lastOne {
            Haptics.success()
        } else if checking {
            Haptics.impact(.medium)
        } else {
            Haptics.selection()
        }
        if checking {
            showToast("\(row.name) in the basket", undo: .checked(row))
        }
    }

    /// The week's prep remembers what was bought, so finishing the trip
    /// doesn't put those ingredients back on the list.
    private func syncPrepBought(_ row: ShoppingListEngine.Row, bought: Bool) {
        guard let key = row.pantryKey, row.origins.contains(where: { if case .weeklyPrep = $0 { true } else { false } })
        else { return }
        prep.setBought([key], bought)
    }

    /// Prep ingredients taken off the list count as covered for the week,
    /// otherwise the next prep sync would put them straight back.
    private static func openPrepKeys(_ entries: [ShoppingEntry]) -> Set<String> {
        Set(entries.filter { $0.isFromPrep && !$0.isChecked }.compactMap(\.pantryKey))
    }

    private func buyAnyway(_ row: ShoppingListEngine.Row) {
        AppAnimation.with(AppAnimation.springSnappy) {
            store.buyAnyway(row.entryIDs)
        }
        Haptics.selection()
    }

    private func remove(_ row: ShoppingListEngine.Row) {
        let removed = store.entries.filter { row.entryIDs.contains($0.id) }
        AppAnimation.with(AppAnimation.springSnappy) {
            store.remove(row.entryIDs)
        }
        prep.setBought(Self.openPrepKeys(removed), true)
        Haptics.selection()
        showToast("\(row.name) removed", undo: .removed(removed))
    }

    private func addTyped() {
        let text = newItem
        guard ShoppingListEngine.parseTyped(text) != nil else { return }
        AppAnimation.with(AppAnimation.springSnappy) {
            store.addTyped(text)
            newItem = ""
        }
        Haptics.impact(.light)
    }

    /// The sheet only has something to ask when the basket holds food the
    /// fridge tracks; otherwise Finish just empties it.
    private func startFinish(_ layout: ShoppingListEngine.Layout) {
        if layout.inBasket.contains(where: { ShoppingListEngine.homePlace(for: $0.aisle) != nil }) {
            showsFinish = true
        } else {
            finishTrip([])
        }
    }

    /// Empties the basket; the rows in `putAway` go into the fridge,
    /// freezer or cupboard first.
    private func finishTrip(_ putAway: Set<String>) {
        let bought = store.layout(pantry: pantry.keys).inBasket.filter {
            putAway.contains($0.key) && ShoppingListEngine.homePlace(for: $0.aisle) != nil
        }
        let before = (products: fridge.products, items: fridge.items)
        if !bought.isEmpty {
            fridge.add(bought.map(addition))
            // The first dated item is when use-by reminders become useful.
            Task { await fridge.askForRemindersIfNeeded() }
        }
        var finished: [ShoppingEntry] = []
        AppAnimation.with(AppAnimation.settle) {
            finished = store.finishTrip()
        }
        Haptics.success()
        if bought.isEmpty {
            showToast("Shopping done", undo: .finished(finished, fridge: nil))
        } else {
            showToast("Shopping done, \(bought.count) put away", undo: .finished(finished, fridge: before))
        }
    }

    /// A bought row as it goes into the fridge: matched to the product
    /// saved last time so it keeps its shelf life and picture.
    private func addition(_ row: ShoppingListEngine.Row) -> FridgeStore.Addition {
        let place = ShoppingListEngine.homePlace(for: row.aisle) ?? .pantry
        let product = FridgeProduct(
            name: row.name,
            pantryKey: row.pantryKey,
            amount: row.quantity.grams > 0 || row.quantity.millilitres > 0 ? row.quantityText : nil,
            place: place
        )
        let saved = fridge.products.first { FridgeStore.isSame($0, product) }
        return FridgeStore.Addition(
            product: product,
            count: max(1, Int(row.quantity.pieces.rounded(.up))),
            place: place,
            expiresOn: ShoppingListEngine.useBy(row, place: place, saved: saved, now: .now, calendar: .current)
        )
    }

    private func showToast(_ message: LocalizedStringResource, undo: Undo) {
        self.undo = undo
        toastMessage = message
        toastID += 1
        isToastShowing = true
    }

    private func performUndo() {
        guard let undo else { return }
        self.undo = nil
        AppAnimation.with(AppAnimation.springSnappy) {
            switch undo {
            case .checked(let row):
                store.setChecked(row.entryIDs, false)
                syncPrepBought(row, bought: false)
            case .finished(let entries, let before):
                store.putBack(entries)
                if let before { fridge.restore(products: before.products, items: before.items) }
            case .removed(let entries):
                store.putBack(entries)
                prep.setBought(Self.openPrepKeys(entries), false)
            }
        }
        Haptics.selection()
    }
}

// MARK: - Header

/// How far into the trip: a raised ring that fills as rows go in the
/// basket, and what's left in words.
private struct ShoppingTripHeader: View {
    let layout: ShoppingListEngine.Layout
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let headerLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.md))
            : AnyLayout(HStackLayout(spacing: Spacing.lg))
        headerLayout {
            MetricRing(
                progress: layout.progress,
                diameter: 64,
                strokeWidth: 8,
                gradient: [AppColor.accentDark, AppColor.accentPrimary, AppColor.accentLight],
                celebrateAtCompletion: true,
                raised: true
            ) {
                Image(systemName: layout.toBuy.isEmpty && !layout.inBasket.isEmpty ? "checkmark" : "cart.fill")
                    // The ring is a fixed 64 pt, so its glyph stops growing
                    // where it would spill over the stroke.
                    .font(AppFont.scaled(20, weight: .semibold, in: min(typeSize, .xxxLarge)))
                    .foregroundStyle(AppColor.accentLight)
                    .contentTransition(.symbolEffect(.replace))
            }
            .tiltParallax(depth: 3)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Group {
                    if layout.toBuy.isEmpty && !layout.inBasket.isEmpty {
                        Text("All in the basket")
                    } else {
                        Text("\(layout.toBuyCount) to buy")
                    }
                }
                .font(AppFont.title2)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(AppColor.textPrimary)
                Text("In store order: fruit and veg first, frozen last.")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .combine)
    }
}

/// A card's label: the icon sits in a fixed column so every title starts
/// at the same x, whatever the glyph's width.
private struct CardEyebrow: View {
    let title: Text
    let icon: String
    let tint: Color

    @ScaledMetric(relativeTo: .footnote) private var iconWidth: CGFloat = 20

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: icon)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            title
                .textCase(.uppercase)
        }
        .font(AppFont.eyebrow)
        .foregroundStyle(tint)
    }
}

// MARK: - Rows

/// One food to pick up. The whole row is the target, at least 60 pt tall
/// so it can be hit while walking; the check fills with a bounce.
private struct ShoppingItemRow: View {
    enum Style { case toBuy, inBasket }

    let row: ShoppingListEngine.Row
    let sources: [String]
    let style: Style
    let onToggle: () -> Void

    private static let minHeight: CGFloat = 60

    @Environment(\.dynamicTypeSize) private var typeSize

    private var isChecked: Bool { style == .inBasket }

    var body: some View {
        // At accessibility sizes the amount moves under the name, so the
        // name keeps the row's width instead of breaking mid-word.
        let stacks = typeSize.isAccessibilitySize
        Button(action: onToggle) {
            HStack(spacing: Spacing.md) {
                if !stacks { check }
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .font(AppFont.body.weight(isChecked ? .regular : .medium))
                        .strikethrough(isChecked, color: AppColor.textTertiary)
                        .foregroundStyle(isChecked ? AppColor.textTertiary : AppColor.textPrimary)
                        .multilineTextAlignment(.leading)
                    if !sources.isEmpty {
                        Text(sources.joined(separator: " · "))
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                            .lineLimit(stacks ? 2 : 1)
                    }
                    if stacks {
                        HStack(spacing: Spacing.sm) {
                            check
                            quantity
                        }
                    }
                }
                Spacer(minLength: Spacing.sm)
                if !stacks { quantity }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .frame(minHeight: Self.minHeight)
            .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
            .contentShape(.rect)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.97))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: row.quantity.isEmpty ? row.name : "\(row.name), \(row.quantityText)"))
        .accessibilityAddTraits(isChecked ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(isChecked ? Text("Puts it back on the list") : Text("Puts it in the basket"))
    }

    private var check: some View {
        Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
            .font(AppFont.scaled(24, weight: .regular, in: min(typeSize, .accessibility1)))
            .foregroundStyle(isChecked ? AppColor.success : AppColor.textTertiary)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: isChecked)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var quantity: some View {
        if !row.quantity.isEmpty {
            Text(row.quantityText)
                .font(AppFont.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(isChecked ? AppColor.textTertiary : AppColor.textSecondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// Something the fridge or an "At home" tick says is home, with a way to
/// buy it anyway when there isn't enough.
private struct AtHomeRow: View {
    let row: ShoppingListEngine.Row
    let onBuyAnyway: () -> Void

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "house.fill")
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.success)
                .frame(width: 26)
                .accessibilityHidden(true)
            Text(row.name)
                .font(AppFont.body)
                .foregroundStyle(AppColor.textSecondary)
            Spacer(minLength: Spacing.sm)
            Button(action: onBuyAnyway) {
                Text("Buy anyway")
                    .font(AppFont.chipText)
                    .foregroundStyle(AppColor.accentLight)
                    .padding(.horizontal, Spacing.md)
                    .padding(.vertical, Spacing.xs)
                    .glassControl(.capsule)
                    .minimumHitArea()
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.94))
            .accessibilityLabel(Text("Buy \(row.name) anyway"))
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .frame(minHeight: Spacing.minimumHitTarget)
        .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
    }
}
