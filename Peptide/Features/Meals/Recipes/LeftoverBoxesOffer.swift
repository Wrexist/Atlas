import SwiftUI

/// Asked once after a recipe serving is logged: "Save 3 as boxes?", with
/// the count adjustable, so the rest of the pot joins the fridge boxes
/// that Now, the widget's Done button and the eat-by reminder follow.
struct LeftoverBoxesOffer: View {
    @Binding var count: Int
    let save: () -> Void
    let dismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let range = WeeklyPrepEngine.servingRange

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "shippingbox.fill")
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.accentLight)
                    .accessibilityHidden(true)
                question
                    .font(AppFont.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(AppColor.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(AppFont.scaled(13, weight: .bold))
                        .foregroundStyle(AppColor.textSecondary)
                        .minimumHitArea()
                }
                .buttonStyle(.scalePress)
                .accessibilityLabel("Not now")
            }
            // At accessibility sizes the save button takes its own row:
            // beside the stepper it broke "Save boxes" mid-word.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    stepper
                    GlassButton(title: "Save boxes", icon: "refrigerator.fill", style: .primary,
                                isFullWidth: true, action: save)
                }
            } else {
                HStack(spacing: Spacing.sm) {
                    stepper
                    Spacer(minLength: Spacing.sm)
                    GlassButton(title: "Save boxes", icon: "refrigerator.fill", style: .primary, action: save)
                }
            }
        }
        .padding(Spacing.md)
        .glassSurface(cornerRadius: Spacing.controlCornerRadius)
    }

    /// − count +, the count between the buttons it changes.
    private var stepper: some View {
        HStack(spacing: Spacing.sm) {
            stepButton(icon: "minus", label: "Fewer boxes", delta: -1)
                .disabled(count <= Self.range.lowerBound)
            Text(count, format: .number)
                .font(AppFont.headline)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(AppColor.textPrimary)
                .frame(minWidth: AppFont.scaledValue(24))
                .accessibilityHidden(true)
            stepButton(icon: "plus", label: "More boxes", delta: 1)
                .disabled(count >= Self.range.upperBound)
        }
    }

    @ViewBuilder
    private var question: some View {
        if count == 1 {
            Text("Save 1 as a box?")
        } else {
            Text("Save \(count) as boxes?")
        }
    }

    private func stepButton(icon: String, label: LocalizedStringKey, delta: Int) -> some View {
        Button {
            AppAnimation.with(AppAnimation.springSnappy) {
                count = min(Self.range.upperBound, max(Self.range.lowerBound, count + delta))
            }
            Haptics.selection()
        } label: {
            Image(systemName: icon)
                .font(AppFont.scaled(13, weight: .bold))
                .foregroundStyle(AppColor.accentLight)
                .frame(width: AppFont.scaledValue(32), height: AppFont.scaledValue(32))
                .glassControl(.circle)
                .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.9))
        .accessibilityLabel(label)
    }
}
