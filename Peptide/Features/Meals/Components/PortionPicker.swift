import SwiftUI

/// The portion control shared by the barcode and food-library review
/// screens: a segmented switch between serving, package and grams,
/// over the matching detail — a servings or package count with −/+
/// halves, or a gram slider with quick picks. A tap or a hold on the
/// amount opens a wheel to scroll it (quarters, or 5 g steps). One copy so the two flows can't drift.
/// A drink reads in millilitres with glass, can and bottle picks; a
/// millilitre counts as a gram, close enough for anything drinkable.
struct PortionPicker: View {
    let product: ScannedProduct
    @Binding var portion: ScannedProduct.Portion

    static let gramsStep: Double = 5
    static let quickGrams: [Double] = [50, 100, 200, 500]

    struct QuickPick: Sendable {
        let amount: Double
        let label: LocalizedStringResource
    }

    static let foodPicks: [QuickPick] = quickGrams.map {
        QuickPick(amount: $0, label: "\(Int($0)) g")
    }

    static let drinkPicks: [QuickPick] = [
        QuickPick(amount: 250, label: LocalizedStringResource("Glass", comment: "Drink quick pick, 25 cl")),
        QuickPick(amount: 330, label: LocalizedStringResource("Can 33 cl", comment: "Drink quick pick")),
        QuickPick(amount: 500, label: LocalizedStringResource("Bottle 50 cl", comment: "Drink quick pick")),
        QuickPick(amount: 1000, label: LocalizedStringResource("1 L", comment: "Drink quick pick, one litre")),
    ]

    private var isDrink: Bool { product.isDrink == true }
    private var unit: LocalizedStringKey { isDrink ? "mL" : "g" }

    private enum Mode: Hashable {
        case serving, wholePack, grams
    }

    /// The wheel under the amount, opened by a tap or a hold on it.
    @State private var wheelOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            if modes.count > 1 {
                GlassSegmentedControl(options: modes, selected: modeBinding, label: label)
            }
            detail
        }
        .appAnimation(AppAnimation.springSnappy, value: wheelOpen)
        .preference(key: PortionWheelOpenKey.self, value: wheelOpen)
    }

    private var modes: [Mode] {
        var modes: [Mode] = []
        if product.servingGrams != nil { modes.append(.serving) }
        if product.packageGrams != nil { modes.append(.wholePack) }
        modes.append(.grams)
        return modes
    }

    private var modeBinding: Binding<Mode> {
        Binding(
            get: {
                switch portion {
                case .servings: .serving
                case .wholePackage, .packages: .wholePack
                case .grams: .grams
                }
            },
            set: { mode in
                switch mode {
                case .serving: portion = .servings(1)
                case .wholePack: portion = .wholePackage
                case .grams: portion = .grams(currentGrams)
                }
            }
        )
    }

    /// Switching to grams keeps the amount already chosen, not 100 g.
    private var currentGrams: Double {
        guard let grams = product.grams(for: portion), grams.isFinite else { return 100 }
        let range = FoodPortionInput.gramsRange
        return min(range.upperBound, max(range.lowerBound, grams.rounded()))
    }

    private func label(_ mode: Mode) -> LocalizedStringKey {
        switch mode {
        case .serving: "Serving"
        case .wholePack: "Package"
        case .grams: isDrink ? "mL" : "Grams"
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch portion {
        case .servings(let count):
            countDetail(count, caption: product.servingSizeText.map { Text("1 serving = \($0)") }) {
                portion = .servings($0)
            }
        case .wholePackage, .packages:
            countDetail(portion.packageCount ?? 1, caption: packageCaption) {
                portion = .ofPackages($0)
            }
        case .grams(let grams):
            gramsDetail(grams)
        }
    }

    private var packageCaption: Text? {
        guard let grams = product.packageGrams else { return nil }
        return Text(isDrink ? "1 package = \(Int(grams.rounded())) mL" : "1 package = \(Int(grams.rounded())) g")
    }

    /// Servings or packages: the count with −/+ halves beside it; a tap
    /// or a hold on the count opens a wheel in quarters.
    private func countDetail(_ count: Double, caption: Text?, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                PortionAmountButton(isOpen: $wheelOpen, accessibilityValue: countPhrase(count)) {
                    countPhrase(count)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .contentTransition(.numericText(value: count))
                }
                Spacer(minLength: 0)
                nudgeButton(up: false, count: count, set: set)
                nudgeButton(up: true, count: count, set: set)
            }
            if wheelOpen {
                PortionWheel(
                    values: PortionWheelEngine.countValues(including: count),
                    selection: Binding(get: { count }, set: set),
                    unit: { Self.countUnit($0, servings: portion.isServings) },
                    accessibilityLabel: portion.isServings ? Text("Servings") : Text("Packages")
                ) { Self.countText($0) }
            }
            if let caption {
                caption
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .monospacedDigit()
            }
        }
    }

    /// The noun beside the wheel's middle row, singular only at exactly 1.
    private static func countUnit(_ count: Double, servings: Bool) -> Text {
        switch (servings, count == 1) {
        case (true, true): Text("serving")
        case (true, false): Text("servings")
        case (false, true): Text("package")
        case (false, false): Text("packages")
        }
    }

    private static func countText(_ count: Double) -> String {
        count.formatted(.number.precision(.fractionLength(0...2)))
    }

    /// One phrase per plural form, so a translation can place the number
    /// and inflect the noun. Only exactly 1 takes the singular in English
    /// and Swedish; 0.5 and 1.5 are plural. One package reads "1 whole
    /// package", as before counts existed.
    private func countPhrase(_ count: Double) -> Text {
        let number = Text(Self.countText(count))
            .font(AppFont.title2)
            .monospacedDigit()
            .foregroundStyle(AppColor.textPrimary)
        let phrase: LocalizedStringKey = switch (portion.isServings, count == 1) {
        case (true, true): "\(number) serving"
        case (true, false): "\(number) servings"
        case (false, true): "\(number) whole package"
        case (false, false): "\(number) packages"
        }
        return Text(phrase)
    }

    private func nudgeButton(up: Bool, count: Double, set: @escaping (Double) -> Void) -> some View {
        let next = PortionWheelEngine.nudged(count, up: up)
        return Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.quick) { set(next) }
        } label: {
            Image(systemName: up ? "plus" : "minus")
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
                .frame(width: Spacing.minimumHitTarget, height: Spacing.minimumHitTarget)
                .glassControl(.circle)
        }
        .buttonStyle(.plain)
        .disabled(next == count)
        .accessibilityLabel(up ? Text("Half more") : Text("Half less"))
        .accessibilityIdentifier(up ? "portion-more" : "portion-less")
    }

    private func gramsDetail(_ grams: Double) -> some View {
        VStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.xs) {
                PortionAmountButton(isOpen: $wheelOpen, accessibilityValue: gramsText(grams)) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                        Text("\(Int(grams.rounded()))")
                            .font(AppFont.title2)
                            .monospacedDigit()
                            .foregroundStyle(AppColor.textPrimary)
                            .contentTransition(.numericText(value: grams))
                        Text(unit)
                            .font(AppFont.subheadline)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
                Spacer(minLength: 0)
            }
            if wheelOpen {
                PortionWheel(
                    values: PortionWheelEngine.gramValues(including: grams),
                    selection: Binding(get: { grams }, set: { portion = .grams($0) }),
                    unit: { _ in Text(unit) },
                    accessibilityLabel: isDrink ? Text("Milliliters") : Text("Grams")
                ) { "\(Int($0.rounded()))" }
            } else {
                gramsSlider(grams)
            }
            HStack(spacing: Spacing.xs) {
                ForEach(isDrink ? Self.drinkPicks : Self.foodPicks, id: \.amount) { quick in
                    quickPick(quick, isActive: grams == quick.amount)
                }
            }
        }
    }

    private func gramsText(_ grams: Double) -> Text {
        isDrink ? Text("\(Int(grams.rounded())) mL") : Text("\(Int(grams.rounded())) g")
    }

    private func gramsSlider(_ grams: Double) -> some View {
        Slider(
            value: Binding(get: { grams }, set: { portion = .grams($0) }),
            in: FoodPortionInput.gramsRange,
            step: Self.gramsStep
        )
        .tint(AppColor.accentPrimary)
        .accessibilityLabel(isDrink ? "Milliliters" : "Grams")
        // A slider's default value is the percentage of its range,
        // which for 5…2000 g turns 120 g into "6 percent".
        .accessibilityValue(gramsText(grams))
        // A tick every 25 g so dragging has a feel without buzzing
        // on each 5 g step.
        .appSensoryFeedback(.selection, trigger: Int(grams / 25))
    }

    private func quickPick(_ pick: QuickPick, isActive: Bool) -> some View {
        Button {
            AppAnimation.with(AppAnimation.quick) { portion = .grams(pick.amount) }
        } label: {
            Text(pick.label)
                .font(AppFont.caption2)
                .fontWeight(isActive ? .semibold : .regular)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isActive ? AppColor.accentInkOnWash : AppColor.textSecondary)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.xs)
                .background {
                    Capsule()
                        .fill(isActive ? AppColor.accentPrimary.opacity(0.2) : AppColor.surfaceSecondary)
                        .overlay {
                            Capsule().strokeBorder(isActive ? Color.clear : AppColor.glassBorder, lineWidth: 0.5)
                        }
                }
                .minimumHitArea()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }
}

/// The amount itself as a control: a tap toggles the wheel, a hold opens
/// it, with a small chevron saying it can be turned.
private struct PortionAmountButton<Label: View>: View {
    @Binding var isOpen: Bool
    let accessibilityValue: Text
    @ViewBuilder let label: () -> Label

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            label()
            Image(systemName: "chevron.up.chevron.down")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(isOpen ? AppColor.accentPrimary : AppColor.textTertiary)
        }
        .frame(minHeight: Spacing.minimumHitTarget)
        .contentShape(Rectangle())
        .onTapGesture { isOpen.toggle() }
        .onLongPressGesture(minimumDuration: 0.25) { isOpen = true }
        .appSensoryFeedback(.selection, trigger: isOpen)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Amount"))
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(isOpen ? Text("Hides the wheel") : Text("Opens a wheel to scroll the amount"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isOpen.toggle() }
        .accessibilityIdentifier("portion-amount")
    }
}

/// One `NumberWheel` on its band, with the unit beside it.
private struct PortionWheel: View {
    let values: [Double]
    @Binding var selection: Double
    let unit: (Double) -> Text
    let accessibilityLabel: Text
    let label: (Double) -> String

    @ScaledMetric(relativeTo: .title2) private var unitOffset: CGFloat = 40

    /// The wheel spans the whole band, so a drag anywhere on it turns the
    /// wheel rather than the page; the unit floats beside the middle row
    /// and lets touches through.
    var body: some View {
        NumberWheel(values: values, selection: $selection,
                    accessibilityLabel: accessibilityLabel, label: label)
            .frame(maxWidth: .infinity)
            .background { NumberWheelBand() }
            .overlay {
                unit(selection)
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: 0, alignment: .leading)
                    .offset(x: unitOffset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            .accessibilityIdentifier("portion-wheel")
    }
}

/// True while a portion wheel is open somewhere below.
private struct PortionWheelOpenKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct HoldsStillWhilePortionWheelTurns: ViewModifier {
    @State private var wheelOpen = false

    func body(content: Content) -> some View {
        content
            .scrollDisabled(wheelOpen)
            .onPreferenceChange(PortionWheelOpenKey.self) { wheelOpen = $0 }
    }
}

extension View {
    /// For the page scroll that holds a `PortionPicker`: while its wheel is
    /// open the page stands still, so a drag on the wheel can only turn the
    /// wheel. A wheel inside a scrolling page otherwise loses the drag to
    /// the page.
    func holdsStillWhilePortionWheelTurns() -> some View {
        modifier(HoldsStillWhilePortionWheelTurns())
    }
}
