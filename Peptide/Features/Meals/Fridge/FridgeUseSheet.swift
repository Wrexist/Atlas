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
    @FocusState private var typing: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var left: Double { FridgeAmountEngine.left(item, package: package) }

    /// Suggested amounts, plus one whole package while several are home.
    private var amounts: [Double] {
        var amounts = FridgeAmountEngine.quickAmounts(left: left, package: package)
        if item.count > 1, item.openLeft == nil, !amounts.contains(package.size), package.size < left {
            amounts.append(package.size)
        }
        return Array(amounts.sorted().suffix(4))
    }

    private var typedAmount: Double? {
        Double(typed.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 ? $0 : nil }
    }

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
                    PrimaryCTAButton(title: "All of it", icon: "checkmark") { use(left) }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.sm)
                .padding(.bottom, Spacing.xl)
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
                    Button("Done") { typing = false }
                }
            }
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(spacing: Spacing.md) {
            FridgeProductImage(product: product, size: 56)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(product.displayName)
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(2)
                Text("\(FridgeAmountText.quantity(left, unit: package.unit)) left")
                    .font(AppFont.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var tiles: some View {
        HStack(spacing: Spacing.sm) {
            ForEach(amounts, id: \.self) { amount in
                Button { use(amount) } label: {
                    Text(FridgeAmountText.quantity(amount, unit: package.unit))
                        .font(AppFont.headline)
                        .monospacedDigit()
                        .foregroundStyle(AppColor.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.95))
                .accessibilityLabel(Text("Used \(FridgeAmountText.quantity(amount, unit: package.unit))"))
            }
        }
    }

    private var typedRow: some View {
        HStack(spacing: Spacing.sm) {
            TextField("Other amount", text: $typed)
                .keyboardType(package.unit == .piece ? .numberPad : .decimalPad)
                .focused($typing)
                .font(AppFont.body)
                .monospacedDigit()
            Text(unitSymbol)
                .font(AppFont.body)
                .foregroundStyle(AppColor.textSecondary)
            Button {
                if let typedAmount { use(typedAmount) }
            } label: {
                Text("Use")
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(typedAmount == nil ? AppColor.textTertiary : AppColor.accentInkOnWash)
                    .padding(.horizontal, Spacing.md)
                    .frame(minHeight: 36)
                    .background(Capsule().fill(AppColor.accentPrimary.opacity(typedAmount == nil ? 0.06 : 0.15)))
            }
            .buttonStyle(ScalePressStyle())
            .disabled(typedAmount == nil)
        }
        .padding(.horizontal, Spacing.md)
        .frame(minHeight: 52)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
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
