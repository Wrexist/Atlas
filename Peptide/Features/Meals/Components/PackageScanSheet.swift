import SwiftUI

/// After a meal photo: scan the barcode of each package used, so the
/// package's exact label values replace the scan's estimate. The amount
/// stays what the scan saw on the plate.
struct PackageScanSheet: View {
    @Binding var items: [EditableFoodItem]
    /// The row whose own "Scan the package" opened this, for the first
    /// package found.
    var preferredTarget: UUID?
    @Environment(DataStore.self) private var dataStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Phase: Equatable {
        case scanning
        case lookingUp
        case found(ScannedProduct)
        case problem(String)
    }

    @State private var phase: Phase = .scanning
    /// The food the found package replaces; nil adds it as a new food.
    @State private var targetID: UUID?
    /// Bumped to re-arm the viewfinder, which stops after one read.
    @State private var scanRound = 0
    @State private var typed = ""
    @State private var cameraFailed = false
    @State private var lookupTask: Task<Void, Never>?
    @State private var usedPreferredTarget = false
    /// Products at home with label values, best match first.
    @State private var fridgePicks: [ScannedProduct] = []

    /// Accessibility sizes stack what sits side by side, so names wrap
    /// at word breaks instead of being squeezed beside a number.
    private var stacks: Bool { dynamicTypeSize.isAccessibilitySize }
    private var rowLayout: AnyLayout {
        stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.md))
    }

    private var canUseCamera: Bool { BarcodeScannerView.canScan && !cameraFailed }
    private var plate: [EditableFoodItem] { items.filter(\.include) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text("Scan the barcode on each package you used. The package’s exact values replace the estimate; the amount stays what the photo showed.")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    reader
                    if phase == .scanning && !fridgePicks.isEmpty { fridgeList }
                    plateList
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.bottom, Spacing.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppColor.background)
            .navigationTitle(Text("Scan packages"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("package-scan-done")
                }
            }
        }
        .onDisappear { lookupTask?.cancel() }
        .task(id: items.map(\.packageBarcode)) { refreshFridgePicks() }
    }

    // MARK: - Reader

    @ViewBuilder
    private var reader: some View {
        switch phase {
        case .scanning:
            if canUseCamera { viewfinder } else { manualEntry }
        case .lookingUp:
            statusCard {
                ProgressView().controlSize(.regular).tint(AppColor.accentPrimary)
                Text("Looking up the package…")
            }
        case .found(let product):
            foundCard(product)
        case .problem(let message):
            statusCard {
                Text(message).multilineTextAlignment(.center)
                GlassButton(title: "Scan another package", icon: "barcode.viewfinder", style: .secondary) { rearm() }
            }
        }
    }

    private var viewfinder: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            BarcodeScannerView(
                onDetected: { code in lookUp(code) },
                onError: { _ in cameraFailed = true }
            )
            .id(scanRound)
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous)
                    .strokeBorder(AppColor.glassBorder, lineWidth: 0.5)
            }
            Text("Hold the barcode inside the frame.")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
        }
    }

    private var manualEntry: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            GlassTextField(placeholder: "Barcode digits", text: $typed, icon: "barcode", label: "Barcode")
                .keyboardType(.numberPad)
                .accessibilityIdentifier("package-scan-digits")
            GlassButton(title: "Look up", icon: "magnifyingglass", style: .primary, isFullWidth: true) {
                lookUp(typed)
            }
            .disabled(typed.filter(\.isNumber).count < 8)
            .accessibilityIdentifier("package-scan-look-up")
        }
    }

    private func statusCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: Spacing.md) { content() }
            .font(AppFont.subheadline)
            .foregroundStyle(AppColor.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(Spacing.lg)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    // MARK: - Found package

    private func foundCard(_ product: ScannedProduct) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            rowLayout {
                FoodThumbnail(product: product, size: 52)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(product.name)
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                        .lineLimit(stacks ? nil : 2)
                    if let brand = product.brand, !brand.isEmpty {
                        Text(brand)
                            .font(AppFont.footnote)
                            .foregroundStyle(AppColor.textSecondary)
                            .lineLimit(1)
                    }
                    if PackageMatchEngine.labelIsComplete(product) {
                        per100Text(product)
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                            .monospacedDigit()
                    }
                }
                if !stacks { Spacer(minLength: 0) }
            }
            .accessibilityElement(children: .combine)

            if PackageMatchEngine.labelIsComplete(product) {
                Divider().overlay(AppColor.glassBorder)
                targetPicker
                amountLine(product)
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                GlassButton(title: "Use package values", icon: "checkmark", style: .primary, isFullWidth: true) {
                    apply(product)
                }
                .accessibilityIdentifier("package-scan-use")
            } else {
                Text("Open Food Facts has no complete nutrition for this product, so it can’t replace the estimate.")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GlassButton(title: "Scan another package", icon: "barcode.viewfinder", style: .ghost) { rearm() }
                .frame(maxWidth: .infinity)
        }
        .padding(Spacing.md)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .overlay {
            RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous)
                .strokeBorder(AppColor.accentPrimary.opacity(0.30), lineWidth: 1)
        }
    }

    private func per100Text(_ product: ScannedProduct) -> Text {
        let kcal = Int(product.per100g.calories.rounded())
        return product.isDrink == true ? Text("\(kcal) kcal per 100 mL") : Text("\(kcal) kcal per 100 g")
    }

    /// Which food on the plate this package is, best guess preselected.
    private var targetPicker: some View {
        rowLayout {
            Text("Replaces")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
            if !stacks { Spacer(minLength: Spacing.sm) }
            Menu {
                Picker(selection: $targetID) {
                    ForEach(plate) { item in
                        Text(item.name).tag(Optional(item.id))
                    }
                    Text("Add as a new food").tag(UUID?.none)
                } label: { EmptyView() }
            } label: {
                HStack(spacing: Spacing.xs) {
                    Text(targetName)
                        .lineLimit(stacks ? nil : 2)
                        .multilineTextAlignment(stacks ? .leading : .trailing)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.accentPrimary)
                .frame(minHeight: Spacing.minimumHitTarget)
            }
            .accessibilityIdentifier("package-scan-target")
        }
        .accessibilityElement(children: .contain)
    }

    private var target: EditableFoodItem? { items.first { $0.id == targetID } }

    private var targetName: String {
        target?.name ?? String(localized: "Add as a new food")
    }

    /// What logging the package will mean: the scan's amount at the
    /// package's values, or a label serving for a new food.
    private func amountLine(_ product: ScannedProduct) -> Text {
        let grams = target?.grams ?? MealFoodEditEngine.defaultGrams(for: product)
        let amount = grams.formatted(.number.precision(.fractionLength(0)))
        let kcal = Int((product.per100g.calories * grams / 100).rounded())
        let drink = (target?.isDrink ?? product.isDrink) == true
        if target == nil {
            return drink ? Text("Adds \(amount) mL · \(kcal) kcal. You can change the amount afterwards.")
                : Text("Adds \(amount) g · \(kcal) kcal. You can change the amount afterwards.")
        }
        return drink ? Text("Keeps \(amount) mL from the photo · \(kcal) kcal")
            : Text("Keeps \(amount) g from the photo · \(kcal) kcal")
    }

    // MARK: - Fridge

    /// Packages already at home, one tap instead of a scan.
    private var fridgeList: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("In your fridge")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
            VStack(spacing: 0) {
                ForEach(Array(fridgePicks.enumerated()), id: \.element.barcode) { index, product in
                    if index > 0 { Divider().overlay(AppColor.glassBorder) }
                    fridgeRow(product)
                }
            }
            .padding(.horizontal, Spacing.md)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        }
    }

    private func fridgeRow(_ product: ScannedProduct) -> some View {
        Button { found(product) } label: {
            HStack(alignment: stacks ? .top : .center, spacing: Spacing.md) {
                FoodThumbnail(product: product, size: 36)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(product.name)
                        .font(AppFont.body)
                        .foregroundStyle(AppColor.textPrimary)
                        .lineLimit(stacks ? nil : 2)
                        .multilineTextAlignment(.leading)
                    per100Text(product)
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                        .monospacedDigit()
                }
                Spacer(minLength: Spacing.sm)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, Spacing.sm)
            .frame(minHeight: Spacing.minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Uses this product's values")
        .accessibilityIdentifier("package-scan-fridge")
    }

    private func refreshFridgePicks() {
        #if DEBUG
        PackageScanFixture.seedFridgeIfRequested()
        #endif
        let fridge = FridgeStore.shared
        let inStock = Set(fridge.items.map(\.productID))
        fridgePicks = PackageMatchEngine.fridgePicks(fridge.products.filter { inStock.contains($0.id) },
                                                     in: items, now: Date())
    }

    // MARK: - Plate

    private var plateList: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("On the plate")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
            VStack(spacing: 0) {
                ForEach(Array(plate.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider().overlay(AppColor.glassBorder) }
                    plateRow(item)
                }
            }
            .padding(.horizontal, Spacing.md)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        }
    }

    private func plateRow(_ item: EditableFoodItem) -> some View {
        let fromPackage = item.packageBarcode != nil
        let kcal = Text("\(item.calories) kcal")
            .font(AppFont.subheadline.weight(.semibold))
            .foregroundStyle(AppColor.textPrimary)
            .monospacedDigit()
            .contentTransition(.numericText())
        return HStack(alignment: stacks ? .top : .center, spacing: Spacing.md) {
            Image(systemName: fromPackage ? "checkmark.circle.fill" : "circle.dashed")
                .font(AppFont.scaled(20))
                .foregroundStyle(fromPackage ? AppColor.textPrimary : AppColor.textTertiary)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(item.name)
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(stacks ? nil : 2)
                plateCaption(item)
                    .font(AppFont.caption2)
                    .foregroundStyle(fromPackage ? AppColor.textSecondary : AppColor.textTertiary)
                if stacks { kcal }
            }
            if !stacks {
                Spacer(minLength: Spacing.sm)
                kcal
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Spacing.sm)
        .frame(minHeight: Spacing.minimumHitTarget)
        .accessibilityElement(children: .combine)
    }

    private func plateCaption(_ item: EditableFoodItem) -> Text {
        guard item.packageBarcode != nil else { return Text("Estimate from the photo") }
        return item.packageFromMemory == true ? Text("Your package from last time") : Text("From the package")
    }

    // MARK: - Actions

    private func rearm() {
        lookupTask?.cancel()
        typed = ""
        scanRound += 1
        AppAnimation.with(AppAnimation.springSnappy) { phase = .scanning }
    }

    private func apply(_ product: ScannedProduct) {
        if let index = items.firstIndex(where: { $0.id == targetID }) {
            items[index].usePackage(product)
            usedPreferredTarget = true
        } else {
            items.append(PackageMatchEngine.newItem(from: product))
        }
        BarcodeHaptics.logCommitted()
        rearm()
    }

    private func lookUp(_ raw: String) {
        guard case .gtin(let candidates) = BarcodePayload.classify(raw), !candidates.isEmpty else {
            BarcodeHaptics.lookupFailure()
            phase = .problem(String(localized: "That isn’t a product barcode. Scan the barcode on the package."))
            return
        }
        BarcodeHaptics.detected()
        phase = .lookingUp
        lookupTask?.cancel()
        lookupTask = Task { await resolve(candidates) }
    }

    /// My Foods first, then Open Food Facts, trying each GTIN form like
    /// the barcode scanner does.
    private func resolve(_ candidates: [String]) async {
        #if DEBUG
        if PackageScanFixture.isRequested { found(PackageScanFixture.product()); return }
        #endif
        for (index, code) in candidates.enumerated() {
            if let mine = SmartFoodLogic.myFood(forBarcode: code, in: dataStore.profile.customFoods) {
                found(mine.toScannedProduct(barcode: code))
                return
            }
            do {
                let product = try await OpenFoodFactsService.shared.fetch(barcode: code)
                guard !Task.isCancelled else { return }
                found(product)
                return
            } catch let error as OpenFoodFactsService.LookupError
                        where error == .notFound && index < candidates.count - 1 {
                continue
            } catch {
                guard !Task.isCancelled else { return }
                BarcodeHaptics.lookupFailure()
                let lookup = error as? OpenFoodFactsService.LookupError
                phase = .problem(lookup == .notFound
                    ? String(localized: "That package isn’t in Open Food Facts. Keep the estimate, or replace the row with another food.")
                    : lookup?.errorDescription ?? String(localized: "Couldn't look up this product. Check your connection and try again."))
                return
            }
        }
    }

    private func found(_ product: ScannedProduct) {
        BarcodeHaptics.lookupSuccess()
        if let preferredTarget, !usedPreferredTarget, items.contains(where: { $0.id == preferredTarget }) {
            targetID = preferredTarget
        } else {
            targetID = PackageMatchEngine.bestMatch(for: product, in: items)
        }
        AppAnimation.with(AppAnimation.springSnappy) { phase = .found(product) }
    }
}
