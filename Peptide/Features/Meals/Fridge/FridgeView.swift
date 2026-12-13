import SwiftUI

/// "Fridge": everything at home, kept track of.
///
/// The floating shelf on top shows what is in; below it what should be
/// eaten soon, then the fridge, freezer and cupboard, soonest use-by
/// first. Things go in by scanning the whole fridge or a shopping haul, by
/// a photo of one product (its background lifted away), by barcode, or by
/// searching products bought before and tapping one. Recipes that cook
/// from what is here, and what is missing to complete them, close the
/// screen.
struct FridgeView: View {
    @Environment(DataStore.self) private var dataStore
    @State private var store = FridgeStore.shared
    @State private var pantry = PantryStore.shared
    @State private var shoppingList = ShoppingListStore.shared
    @State private var query = ""
    @State private var editor: EditorTarget?
    @State private var showScan = false
    @State private var shelfFloating = false
    @State private var toast: LocalizedStringResource?
    /// Throwing food away is no success: that toast drops the green tick.
    @State private var toastIsLoss = false
    @State private var toastTask: Task<Void, Never>?
    /// The rows as they were before "Used" / "Throw out", for the toast's Undo.
    @State private var undoItems: [FridgeItem] = []
    /// The product as it was before a use taught it a new usual amount,
    /// so Undo forgets the use too.
    @State private var undoProduct: FridgeProduct?
    /// The product just used up, while the toast offers to put it on the
    /// shopping list.
    @State private var usedUp: FridgeProduct?
    /// The fridge right after that take-out. Any other change since (a
    /// move, an edit, an add) makes the snapshot stale, so Undo goes.
    @State private var undoBaseline: [FridgeItem] = []
    /// Swipes can't be seen, so the page says so until the first one.
    @AppStorage("fridge.swipeHintSeen") private var swipeHintSeen = false
    /// Sections opened past their first rows, for this visit.
    @State private var expandedLists: Set<String> = []
    #if DEBUG
    @Environment(\.locale) private var locale
    #endif
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControlEnabled

    private var calendar: Calendar { .current }

    /// Rows a long section shows before "Show N more".
    private static let collapsedRows = 4

    /// Saved products shown in "Buy again" when not searching.
    private static let buyAgainLimit = 12

    var body: some View {
        let now = Date()
        let products = store.productsByID
        let items = FridgeEngine.sorted(store.items, products: products)
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                if !query.isEmpty {
                    searchResults(items: items, products: products, now: now)
                } else if items.isEmpty {
                    emptyState
                    addActions
                    buyAgain
                } else {
                    FridgeShelf(entries: shelfEntries(items, products: products, now: now), isFloating: $shelfFloating) { id in
                        editor = .item(id)
                    }
                    .scrollReveal()
                    summary(items, now: now)
                    sections(items, products: products, now: now)
                    addActions
                    buyAgain
                    cookCard(products: products, now: now)
                }
            }
            // Starting a search, and the first item landing in an empty
            // fridge, swap the page with a fade instead of a cut.
            .appAnimation(AppAnimation.settle, value: query.isEmpty)
            .appAnimation(AppAnimation.settle, value: items.isEmpty)
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.xxxxl)
            .readableContentWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppColor.background.ignoresSafeArea())
        .navigationTitle("Fridge")
        .navigationBarTitleDisplayMode(.large)
        .solidTopScrollEdge()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { addMenu }
        }
        .searchable(text: $query, prompt: Text("Search saved products"))
        .onChange(of: query) { _, _ in expandedLists.remove("search") }
        #if DEBUG
        .onAppear { FridgeFixture.seedIfRequested(locale: locale) }
        #endif
        .overlay(alignment: .bottom) { toastView }
        .onChange(of: store.items) { _, items in
            // Undo would restore a stale snapshot; the toast's cart doesn't
            // depend on it, so it stays.
            if !undoItems.isEmpty, items != undoBaseline { undoItems = [] }
        }
        .closesSheetsForRouting(isPresenting: editor != nil || showScan) {
            editor = nil
            showScan = false
        }
        .sheet(item: $editor) { target in
            editorSheet(target)
                .liquidGlassPresentation()
        }
        .sheet(isPresented: $showScan) {
            FridgeScanFlow(
                onDone: { count in
                    showScan = false
                    show(Self.putInMessage(count))
                },
                onClose: { showScan = false }
            )
            .environment(dataStore)
        }
    }

    // MARK: - Top

    private var emptyState: some View {
        EmptyStateView(
            icon: "refrigerator",
            title: "Your fridge, kept track of",
            message: "Scan the fridge or your shopping and Atlas keeps an eye on use-by dates and cooks from what you have."
        )
    }

    private func shelfEntries(_ items: [FridgeItem], products: [UUID: FridgeProduct], now: Date) -> [FridgeShelf.Entry] {
        items.compactMap { item in
            guard let product = products[item.productID] else { return nil }
            let needsUse = FridgeEngine.freshness(item.expiresOn, now: now, calendar: calendar).needsUse
            return FridgeShelf.Entry(id: item.id, product: product, count: item.count, needsUse: needsUse)
        }
    }

    private func summary(_ items: [FridgeItem], now: Date) -> some View {
        let total = items.reduce(0) { $0 + $1.count }
        let soon = items
            .filter { FridgeEngine.freshness($0.expiresOn, now: now, calendar: calendar).needsUse }
            .reduce(0) { $0 + $1.count }
        // Three pills across leave each one letter wide at accessibility
        // sizes, so there they stack.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.sm))
        return layout {
            StatChip(icon: "basket.fill", text: "\(total) at home", tint: AppColor.accentLight)
            if soon > 0 {
                StatChip(icon: "clock.badge.exclamationmark.fill", text: "\(soon) to use soon", tint: AppColor.warning)
            }
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            FridgeFloatToggle(isFloating: $shelfFloating)
        }
        .appAnimation(AppAnimation.settle, value: [total, soon])
    }

    /// The scan leads on its own full-width row; the three single-item ways
    /// share the row below. Four tiles across cut every label short
    /// ("Skanna kyl…") and gave the main action the same weight as typing.
    private var addActions: some View {
        VStack(spacing: Spacing.sm) {
            ScanFridgeRow { showScan = true }
            HStack(spacing: Spacing.sm) {
                AddTile(icon: "camera.fill", title: "Photo", subtitle: "One item") { editor = .new(.camera) }
                AddTile(icon: "barcode.viewfinder", title: "Barcode", subtitle: "Exact product") { editor = .new(.barcode) }
                AddTile(icon: "plus", title: "Type", subtitle: "By hand") { editor = .new(nil) }
            }
        }
    }

    /// Every way in, from anywhere on the page: the tiles sit under the
    /// lists, so a full fridge would otherwise mean scrolling to add one.
    private var addMenu: some View {
        Menu {
            Button { showScan = true } label: { Label("Scan fridge", systemImage: "camera.viewfinder") }
            Button { editor = .new(.camera) } label: { Label("Photo", systemImage: "camera.fill") }
            Button { editor = .new(.barcode) } label: { Label("Barcode", systemImage: "barcode.viewfinder") }
            Button { editor = .new(nil) } label: { Label("Type", systemImage: "plus") }
        } label: {
            Image(systemName: "plus")
                .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
        }
        .accessibilityLabel(Text("Add"))
    }

    // MARK: - Buy again

    @ViewBuilder
    private var buyAgain: some View {
        let inFridge = Set(store.items.map(\.productID))
        let saved = FridgeEngine.search(store.products, query: "").filter { !inFridge.contains($0.id) }.prefix(Self.buyAgainLimit)
        if !saved.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HomeSectionHeader(eyebrow: "Saved", title: "Bought it again?")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.md) {
                        ForEach(Array(saved)) { product in
                            Button { quickAdd(product) } label: {
                                VStack(spacing: Spacing.xs) {
                                    FridgeProductImage(product: product, size: 64)
                                        .appShadow(AppShadow.glassSubtle)
                                    Text(product.name)
                                        .font(AppFont.caption2.weight(.semibold))
                                        .foregroundStyle(AppColor.textPrimary)
                                        .lineLimit(2)
                                        .minimumScaleFactor(0.8)
                                        .multilineTextAlignment(.center)
                                        .frame(width: 80)
                                }
                                .padding(.vertical, Spacing.xs)
                            }
                            .buttonStyle(ScalePressStyle(pressedScale: 0.92))
                            .contextMenu {
                                Button { editor = .product(product.id) } label: { Label("Edit, then add", systemImage: "pencil") }
                                Button(role: .destructive) { store.forget(product.id) } label: {
                                    Label("Forget this product", systemImage: "xmark.bin")
                                }
                            }
                            .accessibilityLabel(Text(product.displayName))
                            .accessibilityHint("Puts it back in the fridge.")
                        }
                    }
                    .padding(.vertical, Spacing.xs)
                }
                .scrollClipDisabled()
            }
            .scrollReveal()
        }
    }

    // MARK: - Search

    /// What is home that matches comes first, as the same swipeable rows
    /// ("do I have feta?" is the question in the shop); every saved product
    /// that matches follows, to put back in.
    @ViewBuilder
    private func searchResults(items: [FridgeItem], products: [UUID: FridgeProduct], now: Date) -> some View {
        let matches = FridgeEngine.search(store.products, query: query)
        let matchIDs = Set(matches.map(\.id))
        let atHome = items.filter { matchIDs.contains($0.productID) }
        if !atHome.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HomeSectionHeader(title: "At home")
                itemList(atHome, products: products, now: now, key: "search")
            }
        }
        if matches.isEmpty {
            EmptyStateView(
                icon: "magnifyingglass",
                title: "Not saved yet",
                message: "Add it once and it's here next time.",
                action: .init(title: "Add “\(query)”", icon: "plus") {
                    editor = .new(nil, name: query)
                },
                style: .compact
            )
        } else {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if !atHome.isEmpty {
                    HomeSectionHeader(title: "Saved products")
                }
                savedMatches(matches, items: items)
            }
        }
    }

    private func savedMatches(_ matches: [FridgeProduct], items: [FridgeItem]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(matches.enumerated()), id: \.element.id) { index, product in
                if index > 0 {
                    Divider().overlay(AppColor.glassBorder)
                }
                searchRow(product, inFridge: items.filter { $0.productID == product.id }.reduce(0) { $0 + $1.count })
            }
        }
        .padding(.horizontal, Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    private func searchRow(_ product: FridgeProduct, inFridge: Int) -> some View {
        HStack(spacing: Spacing.md) {
            Button { editor = .product(product.id) } label: {
                HStack(spacing: Spacing.md) {
                    FridgeProductImage(product: product)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(product.displayName)
                            .font(AppFont.body.weight(.semibold))
                            .foregroundStyle(AppColor.textPrimary)
                            .multilineTextAlignment(.leading)
                        Group {
                            if inFridge > 0 {
                                Text("\(inFridge) at home")
                            } else {
                                Text(product.place.label)
                            }
                        }
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))

            Button { quickAdd(product) } label: {
                Image(systemName: "plus")
                    .font(AppFont.scaled(16, weight: .bold, in: min(dynamicTypeSize, .xxxLarge)))
                    .foregroundStyle(AppColor.onAccent)
                    .frame(width: 36, height: 36)
                    .background(AppColor.accentFill, in: Circle())
            }
            .buttonStyle(ScalePressStyle())
            .minimumHitArea()
            .accessibilityLabel(Text("Add \(product.name)"))
        }
        .padding(.vertical, Spacing.sm)
    }

    // MARK: - Lists

    @ViewBuilder
    private func sections(_ items: [FridgeItem], products: [UUID: FridgeProduct], now: Date) -> some View {
        let needsUse = items.filter { FridgeEngine.freshness($0.expiresOn, now: now, calendar: calendar).needsUse }
        let expired = needsUse.filter { FridgeEngine.freshness($0.expiresOn, now: now, calendar: calendar).isExpired }
        let soon = needsUse.filter { item in !expired.contains { $0.id == item.id } }
        let kept: (FridgePlace) -> [FridgeItem] = { place in
            items.filter { $0.place == place && !FridgeEngine.freshness($0.expiresOn, now: now, calendar: calendar).needsUse }
        }
        let firstPlace = FridgePlace.allCases.first { !kept($0).isEmpty }
        let hintOnExpired = !swipeHintSeen && !expired.isEmpty
        let hintOnSoon = !swipeHintSeen && expired.isEmpty && !soon.isEmpty
        let hintOnPlace = !swipeHintSeen && needsUse.isEmpty
        if !expired.isEmpty {
            // Beside the title it would squeeze the title to a word a line
            // at accessibility sizes, so there it gets its own line under it.
            let throwAll = expired.count > 1 ? expired : []
            itemSection(
                id: "expired", title: "Check or throw out", items: expired, products: products, now: now,
                underTitle: dynamicTypeSize.isAccessibilitySize ? throwAll : [],
                hint: hintOnExpired
            ) {
                if !throwAll.isEmpty, !dynamicTypeSize.isAccessibilitySize {
                    throwOutAllButton(throwAll)
                }
            }
        }
        if !soon.isEmpty {
            itemSection(id: "soon", title: "About to go off", items: soon, products: products, now: now, hint: hintOnSoon) { EmptyView() }
        }
        ForEach(FridgePlace.allCases) { place in
            let placeItems = kept(place)
            if !placeItems.isEmpty {
                itemSection(
                    id: place.rawValue, title: place.label, items: placeItems, products: products, now: now,
                    hint: hintOnPlace && place == firstPlace
                ) { EmptyView() }
            }
        }
    }

    /// Titles only: an eyebrow's accent dot read as "fine" over the past
    /// use-by list, and "In the kitchen" over every place said nothing.
    private func itemSection<Trailing: View>(
        id: String,
        title: LocalizedStringKey,
        items: [FridgeItem],
        products: [UUID: FridgeProduct],
        now: Date,
        underTitle throwAll: [FridgeItem] = [],
        hint: Bool = false,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HomeSectionHeader(title: title, trailing: trailing)
            if !throwAll.isEmpty {
                throwOutAllButton(throwAll)
            }
            if hint, !dynamicTypeSize.isAccessibilitySize {
                Text("Swipe right when used, left to throw out")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .transition(.opacity)
            }
            itemList(items, products: products, now: now, key: id)
        }
        .scrollReveal()
    }

    private func throwOutAllButton(_ items: [FridgeItem]) -> some View {
        Button { throwOut(items) } label: {
            Text("Throw out all \(items.count)")
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.destructiveInk)
        }
        .buttonStyle(ScalePressStyle())
        .minimumHitArea()
        .accessibilityLabel(Text("Throw out all \(items.count) past use-by"))
        .accessibilityIdentifier("fridge-throw-out-all")
    }

    /// Rows on one glass card. Each swipes right to use and left to throw
    /// out, and ends in its quick action. A long list shows its first rows
    /// and a "Show N more" row, so the sections under it stay in reach.
    private func itemList(_ items: [FridgeItem], products: [UUID: FridgeProduct], now: Date, key: String) -> some View {
        let collapsed = items.count > Self.collapsedRows + 1 && !expandedLists.contains(key)
        let shown = collapsed ? Array(items.prefix(Self.collapsedRows)) : items
        return VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                if let product = products[item.productID] {
                    if index > 0 {
                        Divider().overlay(AppColor.glassBorder)
                    }
                    let freshness = FridgeEngine.freshness(item.expiresOn, now: now, calendar: calendar)
                    FridgeSwipeRow(
                        useTitle: item.count > 1 ? "Used one" : "Used it up",
                        onTap: { editor = .item(item.id) },
                        onUse: { takeOut(item, .used) },
                        onThrowOut: { takeOut(item, .thrownOut) },
                        onSwipe: { if !swipeHintSeen { AppAnimation.with(AppAnimation.settle) { swipeHintSeen = true } } }
                    ) {
                        FridgeItemRow(item: item, product: product, freshness: freshness)
                    } accessory: {
                        FridgeQuickAction(
                            isExpired: freshness.isExpired,
                            asksAmount: FridgeAmountEngine.package(product.amount) != nil,
                            name: product.displayName
                        ) {
                            if freshness.isExpired {
                                takeOut(item, .thrownOut)
                            } else {
                                useSome(item, product: product)
                            }
                        }
                    }
                    .contextMenu { itemMenu(item, product: product, freshness: freshness) }
                    .transition(.opacity.combined(with: .move(edge: .leading)))
                }
            }
            if collapsed {
                Divider().overlay(AppColor.glassBorder)
                Button {
                    Haptics.selection()
                    AppAnimation.with(AppAnimation.springSnappy) { _ = expandedLists.insert(key) }
                } label: {
                    HStack {
                        Text("Show \(items.count - Self.collapsedRows) more")
                            .font(AppFont.subheadline.weight(.semibold))
                            .foregroundStyle(AppColor.accentInkOnWash)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(AppFont.footnote.weight(.semibold))
                            .foregroundStyle(AppColor.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: Spacing.minimumHitTarget)
                    .padding(.vertical, Spacing.xs)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.98))
            }
        }
        .padding(.horizontal, Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .appAnimation(AppAnimation.springSnappy, value: items)
    }

    @ViewBuilder
    private func itemMenu(_ item: FridgeItem, product: FridgeProduct, freshness: FridgeEngine.Freshness) -> some View {
        if FridgeAmountEngine.package(product.amount) != nil {
            Button { editor = .use(item.id) } label: { Label("Use some…", systemImage: "minus.circle") }
        }
        Button { takeOut(item, .used) } label: {
            Label(item.count > 1 ? "Used one" : "Used it up", systemImage: "fork.knife")
        }
        if freshness.isExpired {
            Button { stillGood(item) } label: {
                Label("Still good, \(FridgeEngine.stillGoodDays) more days", systemImage: "checkmark.seal")
            }
        }
        if item.place != .freezer {
            Button { moveToFreezer(item) } label: { Label("Move to freezer", systemImage: "snowflake") }
        }
        Button { addToShoppingList(product, keepingUndo: false) } label: {
            Label("Add to shopping list", systemImage: "cart.badge.plus")
        }
        Button(role: .destructive) { takeOut(item, .thrownOut) } label: {
            Label("Throw out", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func cookCard(products: [UUID: FridgeProduct], now: Date) -> some View {
        let suggestions = FridgeEngine.suggestions(
            recipes: RecipeLibraryEngine.bundled,
            have: pantry.keys,
            fridgeKeys: store.pantryKeys,
            expiringKeys: FridgeEngine.expiringKeys(items: store.items, products: products, now: now, calendar: calendar)
        )
        if !suggestions.isEmpty {
            FridgeCookCard(suggestions: suggestions)
                .scrollReveal()
        }
    }

    // MARK: - Editor

    enum EditorTarget: Identifiable {
        case new(FridgeItemEditor.Shortcut?, name: String = "")
        case item(UUID)
        case product(UUID)
        case use(UUID)

        var id: String {
            switch self {
            case .new(let shortcut, let name): "new-\(String(describing: shortcut))-\(name)"
            case .item(let id): "item-\(id)"
            case .product(let id): "product-\(id)"
            case .use(let id): "use-\(id)"
            }
        }
    }

    @ViewBuilder
    private func editorSheet(_ target: EditorTarget) -> some View {
        switch target {
        case .new(let shortcut, let name):
            FridgeItemEditor(
                product: name.isEmpty ? nil : FridgeProduct(name: name),
                shortcut: shortcut,
                onClose: { editor = nil }
            )
        case .item(let id):
            if let item = store.items.first(where: { $0.id == id }) {
                FridgeItemEditor(
                    item: item,
                    product: store.product(for: item),
                    onTakeOut: takeOut,
                    onClose: { editor = nil }
                )
            }
        case .product(let id):
            FridgeItemEditor(product: store.products.first { $0.id == id }, onClose: { editor = nil })
        case .use(let id):
            if let item = store.items.first(where: { $0.id == id }),
               let product = store.product(for: item),
               let package = FridgeAmountEngine.package(product.amount) {
                FridgeUseSheet(item: item, product: product, package: package, onUse: { amount in
                    editor = nil
                    use(amount, of: item, product: product, package: package)
                }, onClose: { editor = nil })
            } else {
                // Gone while the sheet was up (an Undo, a restore).
                Color.clear.onAppear { editor = nil }
            }
        }
    }

    // MARK: - Actions

    /// Back in, with a use-by date from how long it kept last time.
    private func quickAdd(_ product: FridgeProduct) {
        let days = product.shelfLife(in: product.place)
            ?? FridgeEngine.defaultShelfDays(place: product.place, pantryKey: product.pantryKey)
        let expiresOn = FridgeEngine.expiry(from: .now, shelfDays: days, calendar: calendar)
        AppAnimation.with(AppAnimation.springSnappy) {
            store.add(product, expiresOn: expiresOn)
        }
        if expiresOn != nil { Task { await store.askForRemindersIfNeeded() } }
        Haptics.success()
        show("\(product.name) put in")
    }

    /// A long-press menu item is easy to hit by mistake, and a thrown-out
    /// row takes its use-by date with it, so both come back with Undo.
    private func takeOut(_ item: FridgeItem, _ kind: FridgeTakeOut) {
        let product = store.product(for: item)
        let name = product?.displayName
        let lastOne = item.count <= 1
        AppAnimation.with(AppAnimation.springSnappy) {
            switch kind {
            case .used: store.useOne(item.id)
            case .thrownOut: store.remove(item.id)
            }
        }
        undoBaseline = store.items
        switch kind {
        case .used:
            Haptics.success()
            show(name.map { "Used: \($0)" } ?? "Item used", undo: [item], usedUp: lastOne ? product : nil)
        case .thrownOut:
            Haptics.impact(.light)
            show(name.map { "Thrown out: \($0)" } ?? "Item thrown out", undo: [item], isLoss: true)
        }
    }

    /// The minus at a row's end: with a known package size it asks how
    /// much; without one, one fewer.
    private func useSome(_ item: FridgeItem, product: FridgeProduct) {
        if FridgeAmountEngine.package(product.amount) != nil {
            Haptics.selection()
            editor = .use(item.id)
        } else {
            takeOut(item, .used)
        }
    }

    private func use(_ amount: Double, of item: FridgeItem, product: FridgeProduct, package: FridgeAmountEngine.Package) {
        let rest = FridgeAmountEngine.using(amount, of: item, package: package)
        // A part, not the rest of it nor a whole package, is what the
        // usual amount learns from.
        let learns = rest != nil && abs(amount - package.size) > FridgeAmountEngine.tolerance
        if learns {
            var learned = product
            learned.recentUses = FridgeAmountEngine.remembering(amount, in: product.recentUses)
            store.update(learned)
        }
        AppAnimation.with(AppAnimation.springSnappy) {
            if let rest {
                store.update(rest)
            } else {
                store.remove(item.id)
            }
        }
        undoBaseline = store.items
        Haptics.success()
        let used = FridgeAmountText.quantity(amount, unit: package.unit)
        if let rest {
            let left = FridgeAmountText.quantity(FridgeAmountEngine.left(rest, package: package), unit: package.unit)
            show("Used \(used): \(left) left", undo: [item])
            if learns { undoProduct = product }
        } else {
            show("Used up: \(product.displayName)", undo: [item], usedUp: product)
        }
    }

    /// Everything past its date out in one go, all back with one Undo.
    private func throwOut(_ items: [FridgeItem]) {
        AppAnimation.with(AppAnimation.springSnappy) { store.remove(items.map(\.id)) }
        undoBaseline = store.items
        Haptics.impact(.medium)
        show(Self.thrownOutMessage(items.count), undo: items, isLoss: true)
    }

    /// A past date is a guess; a look and a sniff can say it keeps.
    private func stillGood(_ item: FridgeItem) {
        var kept = item
        kept.expiresOn = FridgeEngine.expiry(from: .now, shelfDays: FridgeEngine.stillGoodDays, calendar: calendar)
        AppAnimation.with(AppAnimation.springSnappy) { store.update(kept) }
        undoBaseline = store.items
        Haptics.success()
        show("Kept \(FridgeEngine.stillGoodDays) more days", undo: [item])
    }

    /// One package on the list, once: a second tap, or a row already
    /// waiting there, adds nothing. Undo for the take-out that offered it
    /// stays on the toast.
    private func addToShoppingList(_ product: FridgeProduct, keepingUndo: Bool = true) {
        let undo = keepingUndo ? undoItems : []
        let key = product.pantryKey ?? ShoppingListEngine.pantryKey(for: product.name, ingredients: RecipeLibraryEngine.allIngredients)
        let listed = shoppingList.entries.contains { entry in
            !entry.isChecked && (key != nil ? entry.pantryKey == key : entry.name.localizedCaseInsensitiveCompare(product.name) == .orderedSame)
        }
        if listed {
            show("\(product.name) is already on the shopping list", undo: undo)
            return
        }
        let quantity = FridgeAmountEngine.package(product.amount).map(ShoppingQuantity.init(package:)) ?? ShoppingQuantity(pieces: 1)
        shoppingList.add([(name: product.name, quantity: quantity)], origin: .manual)
        Haptics.success()
        show("\(product.name) on the shopping list", undo: undo)
    }

    private func undoTakeOut() {
        guard !undoItems.isEmpty else { return }
        AppAnimation.with(AppAnimation.springSnappy) { store.putBack(undoItems) }
        if let undoProduct { store.update(undoProduct) }
        Haptics.impact(.light)
        undoItems = []
        usedUp = nil
        dismissToast()
    }

    /// Undo brings back the use-by day the freezer date replaced.
    private func moveToFreezer(_ item: FridgeItem) {
        var moved = item
        moved.place = .freezer
        moved.expiresOn = FridgeEngine.freezerExpiry(
            from: item.expiresOn, product: store.product(for: item), now: .now, calendar: calendar
        )
        AppAnimation.with(AppAnimation.springSnappy) { store.update(moved) }
        undoBaseline = store.items
        Haptics.impact(.light)
        show("Moved to the freezer", undo: [item])
    }

    private static func putInMessage(_ count: Int) -> LocalizedStringResource {
        if count == 1 { return "1 item put in" }
        return "\(count) items put in"
    }

    private static func thrownOutMessage(_ count: Int) -> LocalizedStringResource {
        if count == 1 { return "1 item thrown out" }
        return "\(count) items thrown out"
    }

    /// A resource rather than a key so the same words reach VoiceOver:
    /// the toast appears at the foot of the screen, away from focus.
    private func show(
        _ message: LocalizedStringResource,
        undo: [FridgeItem] = [],
        usedUp: FridgeProduct? = nil,
        isLoss: Bool = false
    ) {
        undoItems = undo
        undoProduct = nil
        self.usedUp = usedUp
        toastIsLoss = isLoss
        AppAnimation.with(AppAnimation.toast) { toast = message }
        AccessibilityNotification.Announcement(String(localized: message)).post()
        let delay = SyncToast.dismissDelay(
            base: AppAnimation.logSuccessAutoCloseDelay,
            hasAction: !undo.isEmpty,
            assistiveTechRunning: voiceOverEnabled || switchControlEnabled
        )
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            dismissToast()
        }
    }

    private func dismissToast() {
        toastTask?.cancel()
        undoItems = []
        undoProduct = nil
        usedUp = nil
        AppAnimation.with(AppAnimation.toast) { toast = nil }
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast {
            HStack(spacing: Spacing.md) {
                Label {
                    Text(toast)
                } icon: {
                    Image(systemName: toastIsLoss ? "trash.fill" : "checkmark.circle.fill")
                }
                .font(AppFont.headline)
                .foregroundStyle(toastIsLoss ? AppColor.textPrimary : AppColor.success)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(toast))
                .accessibilityAddTraits(.isStaticText)
                .accessibilityActions {
                    if !undoItems.isEmpty {
                        Button(String(localized: "Undo"), action: undoTakeOut)
                    }
                    if let usedUp {
                        Button(String(localized: "Add to shopping list")) { addToShoppingList(usedUp) }
                    }
                }
                // Used up, the next step is buying it again: the cart sits
                // beside Undo as an icon so the capsule keeps its width.
                if let usedUp {
                    toastIconButton("cart.badge.plus", label: "Add to shopping list") { addToShoppingList(usedUp) }
                }
                if !undoItems.isEmpty {
                    Button(action: undoTakeOut) {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                            .labelStyle(.titleAndIcon)
                            .font(AppFont.scaled(16, weight: .semibold))
                            .foregroundStyle(AppColor.textPrimary)
                            .minimumHitArea()
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Spacing.xl)
            .frame(minHeight: Spacing.minimumHitTarget)
            .glassSurfaceCapsule()
            .padding(.bottom, Spacing.lg)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

extension FridgeView {
    fileprivate func toastIconButton(_ icon: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
                .minimumHitArea()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

/// One of the four ways in, as a small glass tile.
private struct ScanFridgeRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "camera.viewfinder")
                    .font(AppFont.scaled(20, weight: .semibold))
                    .foregroundStyle(AppColor.onAccent)
                    .frame(width: 44, height: 44)
                    .background(AppColor.accentFill, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Scan fridge")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("Or a shopping bag")
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(AppFont.footnote.weight(.semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.cardPadding)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius, tinted: true)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
    }
}

private struct AddTile: View {
    let icon: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            VStack(spacing: Spacing.xs) {
                Image(systemName: icon)
                    .font(AppFont.scaled(20, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                    .foregroundStyle(AppColor.accentLight)
                    .frame(width: 40, height: 40)
                    .background(AppColor.accentPrimary.opacity(0.15), in: Circle())
                    .accessibilityHidden(true)
                Text(title)
                    .font(AppFont.footnote.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(subtitle)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.md)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.97))
        .accessibilityElement(children: .combine)
    }
}

/// A count with its icon, as a soft pill.
/// Neutral text on a quiet pill; only the icon carries the colour, so the
/// row doesn't add a second and third accent to the page.
private struct StatChip: View {
    let icon: String
    let text: LocalizedStringKey
    let tint: Color

    var body: some View {
        Label {
            Text(text).foregroundStyle(AppColor.textPrimary)
        } icon: {
            Image(systemName: icon).foregroundStyle(tint)
        }
        .font(AppFont.chipText)
        .monospacedDigit()
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(AppColor.textPrimary.opacity(0.06), in: Capsule())
    }
}

#Preview {
    NavigationStack {
        FridgeView()
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
