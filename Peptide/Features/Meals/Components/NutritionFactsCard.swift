import SwiftUI

/// The full nutrition label for one portion or one logged meal: energy,
/// each macro with what it is made of indented under it, then
/// cholesterol, salt, sodium and potassium, then whichever vitamins and
/// minerals are known. A single labelled product also shows the EU
/// nutrition claims it meets.
struct NutritionFactsCard: View {
    private typealias Engine = NutritionFactsEngine

    /// What the amounts describe, e.g. "150 g".
    let portionLabel: String?
    private let amounts: [Engine.Nutrient: Double]
    /// Values worked out rather than stated, shown with "≈".
    private let estimates: Set<Engine.Nutrient>
    /// EU nutrition claims the product meets; see `showsClaims(for:)`.
    /// Never on a logged meal, which may be a mixed dish or an estimate.
    private let claims: [Engine.Claim]
    /// NOVA group 1–4 from Open Food Facts; see `processingGroup(for:)`.
    private let novaGroup: Int?

    @ScaledMetric(relativeTo: .subheadline) private var iconColumn: CGFloat = 20
    @ScaledMetric(relativeTo: .footnote) private var processingStep: CGFloat = 6
    /// The seal and the four processing dots share one leading column so
    /// the two subtitle lines start their text at the same x.
    private var subtitleGlyphWidth: CGFloat { processingStep * 4 + Spacing.xxs * 3 }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(per100g: ScannedProduct.Nutriments, grams: Double, portionLabel: String?, showsClaims: Bool = false, novaGroup: Int? = nil) {
        self.portionLabel = portionLabel
        self.novaGroup = novaGroup
        amounts = Self.collect { Engine.amount($0, per100g: per100g, grams: grams) }
        estimates = Set(Engine.Nutrient.allCases.filter { Engine.isEstimate($0, in: per100g) })
        claims = showsClaims ? Engine.claims(per100g: per100g) : []
    }

    /// A product's label for the portion being logged; a drink's portion
    /// reads in millilitres like its portion picker.
    init(product: ScannedProduct, grams: Double) {
        let label = product.isDrink == true
            ? String(localized: "\(Int(grams.rounded())) mL")
            : Engine.formatted(grams, unit: .grams)
        self.init(
            per100g: product.per100g, grams: grams, portionLabel: label,
            showsClaims: Self.showsClaims(for: product), novaGroup: Self.processingGroup(for: product)
        )
    }

    /// The NOVA processing group, only for an Open Food Facts record: it is
    /// classified from the ingredient list, which own foods and pack reads
    /// don't carry. Out-of-range values are treated as unknown.
    static func processingGroup(for product: ScannedProduct) -> Int? {
        guard product.fromFoodDatabase == true, product.readFromPackage != true,
              let group = product.novaGroup, (1...4).contains(group) else { return nil }
        return group
    }

    /// Claims need values from the product's own label: an Open Food
    /// Facts record with its macros, not a drink, and not read off the
    /// pack by AI. Own foods, OCR reads and rebuilt meals may be estimates
    /// or mixed dishes, even when they carry a real barcode.
    static func showsClaims(for product: ScannedProduct) -> Bool {
        product.fromFoodDatabase == true
            && !product.nutritionMissing
            && product.isDrink != true
            && product.readFromPackage != true
    }

    /// A logged meal's label; a meal of drinks only reads in millilitres
    /// like its portion editor.
    init(components: [MealFoodComponent]) {
        let grams = components.map(\.grams).reduce(0, +)
        let allDrinks = !components.isEmpty && components.allSatisfy { $0.isDrink == true }
        if grams.isFinite, grams > 0 {
            portionLabel = allDrinks ? String(localized: "\(Int(grams.rounded())) mL") : Engine.formatted(grams, unit: .grams)
        } else {
            portionLabel = nil
        }
        novaGroup = nil
        amounts = Self.collect { Engine.amount($0, in: components) }
        estimates = Set(Engine.Nutrient.allCases.filter { nutrient in
            components.contains { Engine.isEstimate(nutrient, in: $0.per100g) }
        })
        claims = []
    }

    private static func collect(_ amount: (Engine.Nutrient) -> Double?) -> [Engine.Nutrient: Double] {
        Engine.Nutrient.allCases.reduce(into: [:]) { result, nutrient in
            result[nutrient] = amount(nutrient)
        }
    }

    private var visibleGroups: [Engine.Group] {
        Engine.groups.filter { group in !group.hidesUnknown || group.parts.contains { amounts[$0] != nil } }
    }

    private var hasUnknown: Bool {
        visibleGroups.contains { group in
            !group.hidesUnknown && ([group.total].compactMap { $0 } + group.parts).contains { amounts[$0] == nil }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                header
                if !claims.isEmpty { claimsRow }
                if let novaGroup { processingRow(novaGroup) }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(visibleGroups.enumerated()), id: \.offset) { index, group in
                    // The known vitamins and minerals continue the mineral rows
                    // above instead of opening a group of their own.
                    if index > 0 && !group.hidesUnknown {
                        Divider()
                            .overlay(AppColor.glassBorder)
                            .padding(.vertical, Spacing.sm)
                    }
                    groupView(group)
                        .padding(.top, index > 0 && group.hidesUnknown ? Spacing.sm : 0)
                }
            }
            if hasUnknown || !estimates.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    if !estimates.isEmpty {
                        Text("≈ Estimated: total fat minus saturated fat. Not on the label.")
                    }
                    if hasUnknown {
                        Text("A dash means the label or scan doesn't state it.")
                    }
                }
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .padding(.leading, iconColumn + Spacing.sm)
                .padding(.top, Spacing.xxs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.lg)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text("Nutrition facts")
                .font(AppFont.scaled(20, weight: .bold, relativeTo: .title3))
                .foregroundStyle(AppColor.textPrimary)
            Spacer(minLength: 0)
            if let portionLabel {
                Text("Per \(portionLabel)")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// The claims as a subtitle under the title: a seal, then "High in
    /// protein · Source of fiber"; VoiceOver hears them as a spoken list.
    private var claimsRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: "checkmark.seal")
                .font(AppFont.scaled(11, weight: .semibold, relativeTo: .footnote))
                .foregroundStyle(AppColor.accentPrimary)
                .frame(width: subtitleGlyphWidth, alignment: .leading)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(claims.map { Self.title($0) }.joined(separator: " · "))
                    .font(AppFont.footnote.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                Text(claimsNote)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(claims.map { Self.title($0) }.formatted(.list(type: .and))))
        .accessibilityValue(Text(claimsNote))
    }

    private var claimsNote: String {
        claims.count == 1
            ? String(localized: "Meets the EU criteria for this nutrition claim.")
            : String(localized: "Meets the EU criteria for these nutrition claims.")
    }

    /// The processing level as a subtitle: four small steps filled up to the
    /// group, then its NOVA name. Described, not graded, like the rest.
    private func processingRow(_ group: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xxs) {
                ForEach(1...4, id: \.self) { step in
                    Circle()
                        .fill(step <= group ? AppColor.textSecondary : Color.clear)
                        .overlay(Circle().strokeBorder(AppColor.textSecondary, lineWidth: 1))
                        .frame(width: processingStep, height: processingStep)
                }
            }
            .frame(width: subtitleGlyphWidth, alignment: .leading)
            // Shapes have no baseline; lift the dots to sit on the x-height.
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + processingStep * 0.4 }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("NOVA \(group) · \(Self.processingTitle(group))")
                    .font(AppFont.footnote.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                Text("Processing level from Open Food Facts, based on the ingredients.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("NOVA \(group) of 4, \(Self.processingTitle(group))"))
        .accessibilityValue(Text("Processing level from Open Food Facts, based on the ingredients."))
    }

    private static func processingTitle(_ group: Int) -> String {
        switch group {
        case 1:  String(localized: "Unprocessed or minimally processed")
        case 2:  String(localized: "Processed culinary ingredient")
        case 3:  String(localized: "Processed")
        default: String(localized: "Ultra-processed")
        }
    }

    private static func title(_ claim: Engine.Claim) -> String {
        switch claim {
        case .highProtein:     String(localized: "High in protein")
        case .sourceOfProtein: String(localized: "Source of protein")
        case .highFiber:       String(localized: "High in fiber")
        case .sourceOfFiber:   String(localized: "Source of fiber")
        }
    }

    @ViewBuilder
    private func groupView(_ group: Engine.Group) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if let total = group.total {
                row(total, style: .total)
            }
            ForEach(group.parts.filter { !group.hidesUnknown || amounts[$0] != nil }) { part in
                row(part, style: group.total == nil ? .standalone : .part)
            }
        }
    }

    private enum RowStyle { case total, part, standalone }

    private func row(_ nutrient: Engine.Nutrient, style: RowStyle) -> some View {
        let amount = amounts[nutrient]
        let emphasis: Font = style == .total ? AppFont.scaled(16, weight: .semibold, relativeTo: .subheadline) : AppFont.subheadline
        let ink = style == .part ? AppColor.textSecondary : AppColor.textPrimary
        let stacked = dynamicTypeSize.isAccessibilitySize
        let label = Text(Self.title(nutrient))
            .font(emphasis)
            .foregroundStyle(ink)
            .padding(.leading, style == .part ? Spacing.md : 0)
            .fixedSize(horizontal: false, vertical: true)
        let value = Text(verbatim: amount.map { (estimates.contains(nutrient) ? "≈ " : "") + Engine.formatted($0, nutrient: nutrient) } ?? "–")
            .font(emphasis)
            .foregroundStyle(amount == nil ? AppColor.textTertiary : (stacked ? AppColor.textSecondary : ink))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
        return Group {
            if stacked {
                // Stacked: the value sits close under its label in a quieter
                // ink, and the gap below keeps it from reading as the next row's.
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: Spacing.sm) {
                        icon(for: nutrient)
                            .frame(width: iconColumn, alignment: .center)
                        label
                    }
                    value
                        .padding(.leading, iconColumn + Spacing.sm + (style == .part ? Spacing.md : 0))
                }
                .padding(.bottom, Spacing.sm)
            } else {
                HStack(alignment: .center, spacing: Spacing.sm) {
                    icon(for: nutrient)
                        .frame(width: iconColumn, alignment: .center)
                    label
                    Spacer(minLength: Spacing.md)
                    value
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Self.title(nutrient)))
        .accessibilityValue(accessibilityValue(nutrient, amount: amount))
    }

    private func accessibilityValue(_ nutrient: Engine.Nutrient, amount: Double?) -> String {
        guard let amount else { return String(localized: "Not stated") }
        let value = Engine.formatted(amount, nutrient: nutrient)
        return estimates.contains(nutrient) ? String(localized: "About \(value), estimated") : value
    }

    @ViewBuilder
    private func icon(for nutrient: Engine.Nutrient) -> some View {
        switch nutrient {
        case .energy:
            Image(systemName: "flame.fill")
                .font(AppFont.scaled(13, weight: .semibold, relativeTo: .subheadline))
                .foregroundStyle(AppColor.macroCalories)
                .accessibilityHidden(true)
        case .carbs: MacroIcon(.carbs, size: 15, relativeTo: .subheadline).foregroundStyle(AppColor.macroCarbs)
        case .protein: MacroIcon(.protein, size: 15, relativeTo: .subheadline).foregroundStyle(AppColor.macroProtein)
        case .fat: MacroIcon(.fat, size: 15, relativeTo: .subheadline).foregroundStyle(AppColor.macroFat)
        default: Color.clear.frame(height: 1)
        }
    }

    private static func title(_ nutrient: Engine.Nutrient) -> LocalizedStringKey {
        switch nutrient {
        case .energy: "Energy"
        case .carbs: "Carbs"
        case .fiber: "Fiber"
        case .sugars: "Sugars"
        case .protein: "Protein"
        case .fat: "Fat"
        case .saturatedFat: "Saturated fat"
        case .unsaturatedFat: "Unsaturated fat"
        case .cholesterol: "Cholesterol"
        case .salt: "Salt"
        case .sodium: "Sodium"
        case .potassium: "Potassium"
        case .calcium: "Calcium"
        case .iron: "Iron"
        case .vitaminD: "Vitamin D"
        case .vitaminB12: "Vitamin B12"
        }
    }
}
