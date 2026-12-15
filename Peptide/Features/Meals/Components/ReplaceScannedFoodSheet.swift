import SwiftUI

/// Reuses the food search service without logging a second meal: to
/// replace a scanned food's nutrition, or to add a food to a logged meal.
struct ReplaceScannedFoodSheet: View {
    enum Purpose: Equatable {
        /// Keeps the portion, in mL for a drink; only the nutrition changes.
        case replace(grams: Double, isDrink: Bool)
        /// Adds the food at a label serving, or 100 g.
        case add
    }

    let purpose: Purpose
    /// The chosen food and the grams it was chosen at.
    let onReplace: (ScannedProduct, Double) -> Void
    @Environment(DataStore.self) private var dataStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [ScannedProduct] = []
    @State private var selected: ScannedProduct?
    @State private var loading = false
    @State private var errorText: String?
    @State private var retry = 0
    @State private var candidates: [SmartFoodSearchEngine.Candidate] = []

    init(grams: Double, isDrink: Bool = false, onReplace: @escaping (ScannedProduct) -> Void) {
        self.init(purpose: .replace(grams: grams, isDrink: isDrink)) { product, _ in onReplace(product) }
    }

    init(purpose: Purpose, onReplace: @escaping (ScannedProduct, Double) -> Void) {
        self.purpose = purpose
        self.onReplace = onReplace
    }

    private var isAdding: Bool { purpose == .add }

    private func grams(for product: ScannedProduct?) -> Double {
        switch purpose {
        case .replace(let grams, _): grams
        case .add:
            // "200 g kyckling" adds 200 g; else a label serving or 100 g.
            product.flatMap { item in
                SmartFoodSearchEngine.portion(for: smartQuery, product: item).flatMap { item.grams(for: $0) }
            } ?? product.map { MealFoodEditEngine.defaultGrams(for: $0) } ?? 100
        }
    }

    /// Whether the amount reads in mL: the scanned drink being replaced,
    /// or a drink being added.
    private func amountIsDrink(_ product: ScannedProduct?) -> Bool {
        switch purpose {
        case .replace(_, let isDrink): isDrink
        case .add: product?.isDrink == true
        }
    }

    private func gramsText(_ grams: Double) -> String { grams.formatted(.number.precision(.fractionLength(0...1))) }

    private var smartQuery: SmartFoodSearchEngine.Query { SmartFoodSearchEngine.parse(query) }

    /// Your foods while the box is empty; then the best matches among
    /// your foods, earlier meals and products logged before.
    private var local: [ScannedProduct] {
        guard !smartQuery.text.isEmpty else { return dataStore.profile.customFoods.map { $0.toScannedProduct() } }
        return SmartFoodSearchEngine.rank(candidates, query: smartQuery, now: Date()).map(\.product)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    intro
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: Spacing.xs, bottom: 0, trailing: Spacing.xs))
                }
                if !local.isEmpty {
                    Section {
                        rows(local)
                    } header: {
                        sectionHeader(smartQuery.text.isEmpty ? "Your foods" : "Best matches")
                    }
                }
                if loading {
                    statusRow { ProgressView("Searching foods…") }
                }
                if let errorText {
                    statusRow {
                        VStack(spacing: Spacing.sm) {
                            Text(errorText)
                                .multilineTextAlignment(.center)
                            Button("Retry search") { retry += 1 }
                                .fontWeight(.semibold)
                        }
                    }
                }
                if !results.isEmpty {
                    Section {
                        rows(results)
                    } header: {
                        sectionHeader("Food database")
                    }
                }
                if !loading && errorText == nil && results.isEmpty && local.isEmpty {
                    statusRow {
                        Text(query.count < 2 ? "Type at least two characters to search." : "No matches. Try another food name.")
                    }
                }
            }
            .editorListStyle()
            .appAnimation(AppAnimation.quick, value: loading)
            .appAnimation(AppAnimation.quick, value: selected?.barcode)
            .scrollDismissesKeyboard(.interactively)
            .searchable(text: $query, prompt: isAdding ? Text("Search foods") : Text("Find the correct food"))
            .navigationTitle(isAdding ? Text("Add food") : Text("Replace food"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .pinnedFooter { footer }
            .task(id: "\(query)|\(retry)") { await search() }
            .task { await loadCandidates() }
        }
    }

    private var intro: Text {
        if isAdding { return Text("Choose a food. You can change the amount afterwards.") }
        let amount = gramsText(grams(for: nil))
        return amountIsDrink(nil)
            ? Text("Choose the correct food. Your current \(amount) mL portion stays the same; nutrition is replaced.")
            : Text("Choose the correct food. Your current \(amount) g portion stays the same; nutrition is replaced.")
    }

    private func chosenAmount(_ selected: ScannedProduct, calories: Int) -> Text {
        let amount = gramsText(grams(for: selected))
        return amountIsDrink(selected)
            ? Text("\(selected.name) · \(calories) kcal for \(amount) mL")
            : Text("\(selected.name) · \(calories) kcal for \(amount) g")
    }

    @ViewBuilder
    private var footer: some View {
        if let selected, selected.hasNutrition, let meal = selected.loggable(for: .grams(grams(for: selected))) {
            VStack(spacing: Spacing.sm) {
                chosenAmount(selected, calories: meal.calories)
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                GlassButton(title: isAdding ? LocalizedStringKey("Add food") : LocalizedStringKey("Replace food"), isFullWidth: true) {
                    onReplace(selected, grams(for: selected))
                    dismiss()
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.xl)
            .padding(.bottom, Spacing.sm)
        }
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        EditorSectionHeader(title: Text(title))
            .textCase(nil)
    }

    /// Loading, error and empty copy, centred in the list instead of
    /// sitting in a lone grey row.
    private func statusRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .font(AppFont.subheadline)
            .foregroundStyle(AppColor.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.lg)
            .listRowBackground(Color.clear)
    }

    /// Picture, name and brand on the left; energy on the right, so every
    /// row reads the same way and the numbers line up in one column.
    private func rows(_ products: [ScannedProduct]) -> some View {
        ForEach(products, id: \.barcode) { product in
            let isSelected = selected?.barcode == product.barcode
            Button {
                Haptics.selection()
                selected = product
            } label: {
                HStack(spacing: Spacing.md) {
                    FoodThumbnail(product: product, size: 44)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(product.name)
                            .font(AppFont.body)
                            .foregroundStyle(AppColor.textPrimary)
                            .lineLimit(2)
                        if let brand = product.brand, !brand.isEmpty {
                            Text(brand)
                                .font(AppFont.footnote)
                                .foregroundStyle(AppColor.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: Spacing.sm)
                    VStack(alignment: .trailing, spacing: Spacing.xxs) {
                        Text("\(product.per100g.calories.formatted(.number.precision(.fractionLength(0)))) kcal")
                            .font(AppFont.subheadline.weight(.semibold))
                            .foregroundStyle(AppColor.textPrimary)
                            .monospacedDigit()
                        (product.isDrink == true ? Text("per 100 mL") : Text("per 100 g"))
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                    }
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(AppFont.scaled(20))
                        .foregroundStyle(isSelected ? AppColor.accentPrimary : AppColor.textTertiary)
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: Spacing.minimumHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .editorListRow()
        }
    }

    private func loadCandidates() async {
        let cached = await OpenFoodFactsService.shared.recent(limit: 300)
        guard !Task.isCancelled else { return }
        candidates = SmartFoodSearchEngine.candidates(
            customFoods: dataStore.profile.customFoods, history: dataStore.profile.mealHistory, cachedProducts: cached
        )
    }

    private func search() async {
        let value = smartQuery.text
        results = []
        errorText = nil
        selected = nil
        guard value.count >= OpenFoodFactsService.minimumSearchQueryLength else { loading = false; return }
        loading = true
        do {
            try await Task.sleep(for: AppAnimation.searchDebounceDelay)
            let found = try await OpenFoodFactsService.shared.search(query: value)
            try Task.checkCancellation()
            // A crowd record with no energy or macros would replace the
            // item with a silent 0 kcal, as the barcode review refuses to.
            var seen = Set<String>()
            let usable = found.filter { $0.hasNutrition && seen.insert($0.barcode).inserted }
            let ranked = SmartFoodSearchEngine.rank(
                usable.map { SmartFoodSearchEngine.Candidate(product: $0, origin: .database) },
                query: smartQuery, now: Date(), limit: usable.count
            ).map(\.product)
            let localIDs = Set(local.map(\.barcode))
            results = (ranked + usable.filter { item in !ranked.contains { $0.barcode == item.barcode } })
                .filter { !localIDs.contains($0.barcode) }
            loading = false
        } catch {
            guard !Task.isCancelled else { return }
            loading = false
            // The local throttle and rate limits carry their own "try
            // again in Ns" copy; an immediate Retry would just fail again.
            errorText = (error as? OpenFoodFactsService.LookupError)?.errorDescription
                ?? String(localized: "Couldn't search the food database. Retry, or choose one of your saved foods.")
        }
    }
}
