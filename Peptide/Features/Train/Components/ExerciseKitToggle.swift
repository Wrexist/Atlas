import SwiftUI

/// Bar | dumbbells switch on the workout's exercise card. The lit side is
/// the kit the exercise uses now; one tap anywhere swaps to the twin on
/// the other kit. It sits in the pill row, so it wears the same glass.
struct ExerciseKitToggle: View {
    /// The bar the pair uses: barbell, or EZ bar for the EZ lifts.
    let bar: EquipmentKind
    let isOnDumbbells: Bool
    let onSwitch: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            onSwitch()
        } label: {
            HStack(spacing: 0) {
                segment(bar.glyph, isOn: !isOnDumbbells)
                segment(EquipmentKind.dumbbell.glyph, isOn: isOnDumbbells)
            }
            .padding(Spacing.xxs)
            .glassControl(.capsule, interactive: false)
            .appAnimation(AppAnimation.quick, value: isOnDumbbells)
            .fixedSize()
            .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityLabel("Equipment")
        .accessibilityValue(isOnDumbbells ? EquipmentKind.dumbbell.displayName : bar.displayName)
        .accessibilityHint("Switches this exercise between the bar and dumbbells")
        .accessibilityIdentifier("workout-kit-toggle")
    }

    private func segment(_ glyph: AppGlyph, isOn: Bool) -> some View {
        GlyphImage(glyph: glyph, size: 13)
            .foregroundStyle(isOn ? AppColor.accentInkOnWash : AppColor.textSecondary)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.xs + Spacing.xxs)
            .background {
                if isOn { Capsule(style: .continuous).fill(AppColor.accentPrimary.opacity(0.18)) }
            }
    }
}
