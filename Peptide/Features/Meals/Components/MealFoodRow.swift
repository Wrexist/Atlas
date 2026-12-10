import SwiftUI

/// One food of a logged meal: name and energy, a minus/plus stepper for
/// quick weighing, the amount itself opens the exact editor, and a cross
/// removes the food. At accessibility sizes the controls go under the name.
struct MealFoodRow: View {
    let component: MealFoodComponent
    /// False on the last food left: a meal without foods is deleted, not emptied.
    let canRemove: Bool
    let onChange: (Double) -> Void
    let onExact: () -> Void
    let onRemove: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Glyphs and circles grow with text up to the largest non-accessibility
    /// size, so the controls never crowd the name.
    private var controlSize: DynamicTypeSize { min(dynamicTypeSize, .xxxLarge) }
    private var range: ClosedRange<Double> { FoodPortionInput.gramsRange }
    private var isDrink: Bool { component.isDrink == true }

    private var amountText: String {
        let value = component.grams.formatted(.number.precision(.fractionLength(0...1)))
        return isDrink ? "\(value) \(String(localized: "mL"))" : "\(value) g"
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.sm))
        layout {
            nameBlock
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(spacing: Spacing.sm) {
                stepper
                if dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if canRemove { removeButton }
            }
        }
        .padding(.leading, Spacing.md)
        .padding(.trailing, Spacing.sm)
        .padding(.vertical, Spacing.sm)
        .frame(minHeight: Spacing.minimumHitTarget)
        .background {
            RoundedRectangle(cornerRadius: Spacing.smallCornerRadius, style: .continuous)
                .fill(AppColor.surfaceSecondary.opacity(0.45))
        }
    }

    private var nameBlock: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(component.name)
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let kcal = component.macros?.calories {
                Text("\(kcal) kcal")
                    .font(AppFont.caption2)
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textSecondary)
                    .contentTransition(.numericText(value: Double(kcal)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var stepper: some View {
        HStack(spacing: 0) {
            nudgeButton(up: false)
            Button(action: onExact) {
                Text(verbatim: amountText)
                    .font(AppFont.scaled(13, weight: .semibold, in: controlSize))
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textPrimary)
                    .contentTransition(.numericText(value: component.grams))
                    .lineLimit(1)
                    .frame(minWidth: AppFont.scaledValue(56, in: controlSize))
                    .frame(minHeight: Spacing.minimumHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Amount of \(component.name)"))
            .accessibilityValue(Text(verbatim: amountText))
            .accessibilityHint(Text("Opens the exact amount"))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: nudge(up: true)
                case .decrement: nudge(up: false)
                @unknown default: break
                }
            }
            nudgeButton(up: true)
        }
        .background(Capsule().fill(AppColor.textPrimary.opacity(0.06)))
    }

    private func nudgeButton(up: Bool) -> some View {
        let side = AppFont.scaledValue(32, in: controlSize)
        let atLimit = up ? component.grams >= range.upperBound : component.grams <= range.lowerBound
        return Button { nudge(up: up) } label: {
            Image(systemName: up ? "plus" : "minus")
                .font(AppFont.scaled(13, weight: .bold, in: controlSize))
                .foregroundStyle(atLimit ? AppColor.textTertiary : AppColor.textPrimary)
                .frame(width: side, height: side)
                .contentShape(Circle())
        }
        .buttonStyle(ScalePressStyle())
        .minimumHitArea()
        .disabled(atLimit)
        .accessibilityLabel(up ? Text("More \(component.name)") : Text("Less \(component.name)"))
        .accessibilityIdentifier(up ? "meal-food-more" : "meal-food-less")
    }

    private var removeButton: some View {
        let side = AppFont.scaledValue(32, in: controlSize)
        return Button(action: onRemove) {
            Image(systemName: "xmark")
                .font(AppFont.scaled(13, weight: .bold, in: controlSize))
                .foregroundStyle(AppColor.textPrimary)
                .frame(width: side, height: side)
                .background(Circle().fill(AppColor.textPrimary.opacity(0.08)))
        }
        .buttonStyle(ScalePressStyle())
        .minimumHitArea()
        .accessibilityLabel(Text("Remove \(component.name)"))
        .accessibilityIdentifier("meal-food-remove")
    }

    private func nudge(up: Bool) {
        let next = MealFoodEditEngine.nudged(component.grams, up: up, in: range)
        guard next != component.grams else { return }
        Haptics.selection()
        onChange(next)
    }
}
