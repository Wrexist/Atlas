import SwiftUI

/// The "At a glance" card language, shared by every ring hero: glass lit by
/// a faint accent wash toward the bottom-trailing corner, with a rim that
/// picks up the same light. Isac's design, 2026-12-11.
private struct GlanceSurface: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [.clear, AppColor.accentPrimary.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .glassSurface(cornerRadius: cornerRadius)
            .overlay {
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [AppColor.accentPrimary.opacity(0.2), AppColor.accentPrimary.opacity(0.6)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

extension View {
    /// Glass card with the glance wash and gradient rim.
    func glanceSurface(cornerRadius: CGFloat = Spacing.cardCornerRadius) -> some View {
        modifier(GlanceSurface(cornerRadius: cornerRadius))
    }
}

/// A name in a capsule washed with its ring's colour. `tint` nil is a
/// ring with nothing in it yet, which takes the neutral ink instead.
struct GlancePill: View {
    let text: Text
    let tint: Color?
    /// Past this text size the pill stops growing; it sits beside a
    /// fixed-size ring, so a bigger name would only truncate.
    let sizeCap: DynamicTypeSize
    /// Fills its column, so a row of pills reads as tiles.
    let fillsWidth: Bool

    init(label: LocalizedStringKey, tint: Color?, sizeCap: DynamicTypeSize = .large, fillsWidth: Bool = false) {
        self.init(text: Text(label), tint: tint, sizeCap: sizeCap, fillsWidth: fillsWidth)
    }

    init(text: Text, tint: Color?, sizeCap: DynamicTypeSize = .large, fillsWidth: Bool = false) {
        self.text = text
        self.tint = tint
        self.sizeCap = sizeCap
        self.fillsWidth = fillsWidth
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let washOpacity = 0.14
    private static let edgeOpacity = 0.32

    var body: some View {
        let wash = tint ?? AppColor.textSecondary
        text
            .font(AppFont.scaled(13, weight: .semibold, in: min(dynamicTypeSize, sizeCap)))
            .foregroundStyle(AppColor.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs + Spacing.xxs)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background {
                Capsule(style: .continuous)
                    .fill(wash.opacity(Self.washOpacity))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(wash.opacity(Self.edgeOpacity), lineWidth: 0.5)
                    }
            }
    }
}

/// One glance column: a glowing raised ring with its glyph over a number,
/// and the name in a pill under it. Today's trio and Biology's movement
/// rings share it, so every ring hero fills, glows and counts alike.
struct GlanceRingTile<Number: View>: View {
    let progress: Double
    let diameter: CGFloat
    let strokeWidth: CGFloat
    let gradient: [Color]
    /// Nil for a ring with nothing in it yet: the glyph and pill take the
    /// neutral ink instead of a coloured zero.
    let tint: Color?
    let icon: String
    let label: LocalizedStringKey
    var delay: Double = 0
    var celebrates = false
    @ViewBuilder let number: () -> Number

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The ring is a fixed size, so past these text sizes the number would
    /// clip to "78…" and the pill to "Tränin…" even at their minimum scale.
    private static var numberSizeCap: DynamicTypeSize { .accessibility1 }
    private static var labelSizeCap: DynamicTypeSize { .large }
    /// How far a ring drifts over the card as the phone tips.
    private static var parallaxDepth: CGFloat { 3 }

    var body: some View {
        VStack(spacing: Spacing.sm) {
            MetricRing(
                progress: progress,
                diameter: diameter,
                strokeWidth: strokeWidth,
                gradient: gradient,
                appearAnimated: true,
                celebrateAtCompletion: celebrates,
                raised: true,
                appearDelay: delay,
                glows: true
            ) {
                VStack(spacing: Spacing.xxs) {
                    // At accessibility sizes the number needs the whole
                    // inside of the ring; the pill already names it.
                    if !dynamicTypeSize.isAccessibilitySize {
                        Image(systemName: icon)
                            .font(AppFont.scaled(16, weight: .semibold))
                            .foregroundStyle(tint ?? AppColor.textSecondary)
                            .accessibilityHidden(true)
                    }
                    number()
                        .font(AppFont.scaled(20, weight: .semibold, in: min(dynamicTypeSize, Self.numberSizeCap)))
                        .foregroundStyle(AppColor.textPrimary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .tiltParallax(depth: Self.parallaxDepth)

            GlancePill(label: label, tint: tint, sizeCap: Self.labelSizeCap, fillsWidth: true)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}
