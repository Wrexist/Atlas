import SwiftUI

/// A product's picture: its own cut-out when one was taken, else the
/// packshot or artwork every food row uses.
struct FridgeProductImage: View {
    let product: FridgeProduct
    var size: CGFloat = 48

    @State private var store = FridgeStore.shared
    /// Decoded off the main thread by `loadPhoto`; the packshot shows until then.
    @State private var loaded: UIImage?

    var body: some View {
        Group {
            if let photo = store.cachedPhoto(for: product) ?? loaded {
                Image(uiImage: photo)
                    .resizable()
                    .accessibilityIgnoresInvertColors()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .accessibilityHidden(true)
            } else {
                FoodThumbnail(name: product.name, imageURL: product.imageURL, barcode: product.barcode, size: size)
            }
        }
        .task(id: product.id) { loaded = await store.loadPhoto(for: product) }
    }
}

/// How fresh an item is, in words and colour. Plain text under the name
/// rather than a pill beside it: a pill as wide as "Gick ut för 36 dagar
/// sedan" left the name a column too narrow for one word.
struct FridgeFreshnessLabel: View {
    let freshness: FridgeEngine.Freshness

    var body: some View {
        if let text = Self.text(freshness) {
            Text(text)
                .font(AppFont.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Self.color(freshness))
        }
    }

    private static func text(_ freshness: FridgeEngine.Freshness) -> LocalizedStringKey? {
        switch freshness {
        case .expired(let days):
            if days == 1 { return "Expired yesterday" }
            return "Expired \(days) days ago"
        case .today:
            return "Use today"
        case .soon(1):
            return "Use by tomorrow"
        case .soon(let days), .fresh(let days):
            return "\(days) days left"
        case .unknown:
            return nil
        }
    }

    private static func color(_ freshness: FridgeEngine.Freshness) -> Color {
        switch freshness {
        case .expired: AppColor.destructiveInk
        case .today, .soon: AppColor.warning
        case .fresh, .unknown: AppColor.textSecondary
        }
    }
}

/// How much of an item is home, as one short line: "2 × 500 g", or
/// "350 g left" once one package is opened.
enum FridgeAmountText {
    static func line(item: FridgeItem, product: FridgeProduct) -> String? {
        if let package = FridgeAmountEngine.package(product.amount), item.openLeft != nil {
            let left = FridgeAmountEngine.left(item, package: package)
            return String(localized: "\(quantity(left, unit: package.unit)) left")
        }
        switch (item.count > 1, product.amount) {
        case (true, let amount?): return "\(item.count) × \(amount)"
        case (true, nil): return quantity(Double(item.count), unit: .piece)
        case (false, let amount): return amount
        }
    }

    /// "350 g", "1,2 kg", "750 ml", "1,5 l", "3 st", in the locale's digits.
    static func quantity(_ value: Double, unit: FridgeAmountEngine.Unit) -> String {
        func number(_ value: Double) -> String {
            value.formatted(.number.precision(.fractionLength(0...1)))
        }
        switch unit {
        case .gram:
            return value.rounded() >= 1000 ? "\(number(value / 1000)) kg" : "\(number(value.rounded())) g"
        case .millilitre:
            return value.rounded() >= 1000 ? "\(number(value / 1000)) l" : "\(number(value.rounded())) ml"
        case .piece:
            return String(localized: "\(number(value)) pcs")
        }
    }
}

/// One line in the fridge: picture, name, amount and how long it keeps.
/// Name and details get the row's whole width; the quick action is
/// `FridgeQuickAction`, beside it.
struct FridgeItemRow: View {
    let item: FridgeItem
    let product: FridgeProduct
    let freshness: FridgeEngine.Freshness

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: Spacing.md) {
            FridgeProductImage(product: product, size: 44)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(product.displayName)
                    .font(AppFont.body.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                    .multilineTextAlignment(.leading)
                detail
                FridgeFreshnessLabel(freshness: freshness)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Spacing.sm)
        .frame(minHeight: Spacing.minimumHitTarget)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var detail: some View {
        let amount = FridgeAmountText.line(item: item, product: product)
        if amount != nil || product.pantryKey != nil {
            HStack(spacing: Spacing.xs) {
                if let amount {
                    Text(amount).monospacedDigit()
                }
                if product.pantryKey != nil {
                    Image(systemName: "fork.knife")
                        .imageScale(.small)
                        .accessibilityLabel("Used in recipes")
                }
            }
            .font(AppFont.footnote)
            .foregroundStyle(AppColor.textSecondary)
        }
    }
}

/// The one-tap action at a row's end: a cross that throws out what is
/// past its date, else a minus that uses some.
struct FridgeQuickAction: View {
    let isExpired: Bool
    let name: String
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Glyph and circle grow together, up to the largest non-accessibility
    /// size, so the circle never crowds the name at AX sizes.
    private var typeSize: DynamicTypeSize { min(dynamicTypeSize, .xxxLarge) }

    var body: some View {
        let side = AppFont.scaledValue(32, in: typeSize)
        Button(action: action) {
            Image(systemName: isExpired ? "xmark" : "minus")
                .font(AppFont.scaled(13, weight: .bold, in: typeSize))
                .foregroundStyle(isExpired ? AppColor.destructiveInk : AppColor.textPrimary)
                .frame(width: side, height: side)
                .background(Circle().fill(isExpired ? AppColor.destructive.opacity(0.14) : AppColor.surfaceSecondary))
        }
        .buttonStyle(ScalePressStyle())
        .minimumHitArea()
        .accessibilityLabel(isExpired ? Text("Throw out \(name)") : Text("Use some of \(name)"))
        .accessibilityIdentifier(isExpired ? "fridge-throw-out" : "fridge-use")
    }
}
