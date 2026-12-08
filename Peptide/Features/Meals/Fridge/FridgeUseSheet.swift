import SwiftUI

/// "How much did you use?": takes grams, millilitres or pieces off an
/// item without opening the full editor. One tap on a suggested amount
/// does it and closes; another amount can be typed. What is left shows on
/// the row afterwards ("350 g left"), and the fridge's toast can undo it.
struct FridgeUseSheet: View {
    let item: FridgeItem
    let product: FridgeProduct
    let package: FridgeAmountEngine.Package
    let onUse: (Double) -> Void
    let onClose: () -> Void

    @State private var typed = ""
    /// The content's height, so the sheet opens just tall enough for it
    /// instead of a half screen with a quarter of it empty.
    @State private var contentHeight: CGFloat = 380
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var left: Double { FridgeAmountEngine.left(item, package: package) }

    /// The amount usually taken, when it has been learned and is less
    /// than what is left.
    private var usual: Double? {
        FridgeAmountEngine.usual(product.recentUses, unit: package.unit)
            .flatMap { $0 < left - FridgeAmountEngine.tolerance ? $0 : nil }
    }

    /// Suggested amounts, plus one whole package while several are home,
    /// and the usual amount, which always keeps its tile.
    private var amounts: [Double] {
        var amounts = FridgeAmountEngine.quickAmounts(left: left, package: package)
        if item.count > 1, item.openLeft == nil, !amounts.contains(package.size), package.size < left {
            amounts.append(package.size)
        }
        guard let usual else { return Array(amounts.sorted().suffix(4)) }
        let others = amounts.filter { abs($0 - usual) > FridgeAmountEngine.tolerance }
        return (others.sorted().suffix(3) + [usual]).sorted()
    }

    /// A typed amount the item has; more than is left isn't one.
    private var typedAmount: Double? {
        Double(typed.replacingOccurrences(of: ",", with: "."))
            .flatMap { $0 > 0 && $0 <= left + FridgeAmountEngine.tolerance ? $0 : nil }
    }

    /// Tiles and the typed row share one height, a little over a hit target.
    private static let controlHeight = Spacing.minimumHitTarget + Spacing.sm
    /// The inline navigation bar above the measured content.
    private static let barHeight: CGFloat = 56

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    header
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text("How much did you use?")
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        if !amounts.isEmpty {
                            tiles
                        }
                        typedRow
                    }
                    // As heavy as the amounts, not heavier: using it all is
                    // one choice among them, not the sheet's goal.
                    Button { use(left) } label: {
                        Label("Used it all", systemImage: "checkmark")
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.accentInkOnWash)
                            .frame(maxWidth: .infinity, minHeight: Self.controlHeight)
                            .background(
                                RoundedRectangle(cornerRadius: Spacing.controlCornerRadius, style: .continuous)
                                    .fill(AppColor.accentPrimary.opacity(0.15))
                            )
                    }
                    .buttonStyle(ScalePressStyle(pressedScale: 0.97))
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.md)
                .padding(.bottom, Spacing.xl)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle("Use some")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onClose)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    if let typedAmount {
                        Button("Use \(FridgeAmountText.quantity(typedAmount, unit: package.unit))") { use(typedAmount) }
                            .fontWeight(.semibold)
                    } else {
                        Button("Done") { typing = false }
                    }
                }
            }
        }
        // The bar above the content is about 56 pt; the sheet never sizes
        // the content it measures, so the two can't feed each other.
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(contentHeight + Self.barHeight), .large])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(spacing: Spacing.md) {
            FridgeProductImage(product: product, size: 56)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(product.displayName)
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(FridgeAmountText.quantity(left, unit: package.unit)) left")
                    .font(AppFont.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// Side by side; stacked at accessibility sizes, where two across
    /// leave the amounts touching their edges.
    private var tiles: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.sm))
        return layout {
            ForEach(amounts, id: \.self) { amount in
                let isUsual = amount == usual
                Button { use(amount) } label: {
                    VStack(spacing: 0) {
                        Text(FridgeAmountText.quantity(amount, unit: package.unit))
                            .font(AppFont.headline)
                            .monospacedDigit()
                            .foregroundStyle(AppColor.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        if isUsual {
                            Text("Usual")
                                .font(AppFont.caption2)
                                .foregroundStyle(AppColor.accentInkOnWash)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: Self.controlHeight)
                    .glassSurface(cornerRadius: Spacing.controlCornerRadius)
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.95))
                .accessibilityLabel(
                    isUsual
                        ? Text("Used \(FridgeAmountText.quantity(amount, unit: package.unit)), your usual")
                        : Text("Used \(FridgeAmountText.quantity(amount, unit: package.unit))")
                )
            }
        }
    }

    private var typedRow: some View {
        HStack(spacing: Spacing.sm) {
            TextField("Other amount", text: $typed, prompt: Text("Other amount").foregroundStyle(AppColor.textSecondary))
                .keyboardType(package.unit == .piece ? .numberPad : .decimalPad)
                .focused($typing)
                .font(AppFont.body)
                .monospacedDigit()
            Text(unitSymbol)
                .font(AppFont.body)
                .foregroundStyle(AppColor.textSecondary)
                .padding(.leading, Spacing.xs)
            if let typedAmount {
                Button { use(typedAmount) } label: {
                    Text("Use")
                        .font(AppFont.subheadline.weight(.semibold))
                        .foregroundStyle(AppColor.accentInkOnWash)
                        .padding(.horizontal, Spacing.md)
                        .frame(minHeight: 36)
                        .background(Capsule().fill(AppColor.accentPrimary.opacity(0.15)))
                }
                .buttonStyle(ScalePressStyle())
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Spacing.md)
        .frame(minHeight: Self.controlHeight)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
        .appAnimation(AppAnimation.quick, value: typedAmount == nil)
    }

    private var unitSymbol: LocalizedStringKey {
        switch package.unit {
        case .gram: "g"
        case .millilitre: "ml"
        case .piece: "pcs"
        }
    }

    private func use(_ amount: Double) {
        typing = false
        onUse(min(amount, left))
    }
}
