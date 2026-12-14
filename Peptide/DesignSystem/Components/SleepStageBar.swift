import SwiftUI

/// The night's stages as rounded segments with clear gaps between them,
/// growing in from the leading edge one after another on appear.
struct SleepStageBar: View {
    let shares: [(Double, Color)]
    /// Seconds to wait before the first segment grows, so a bar under a
    /// filling ring starts once the ring has the eye.
    var delay: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    private static let gap: CGFloat = Spacing.xs

    var body: some View {
        GeometryReader { proxy in
            let usable = max(0, proxy.size.width - Self.gap * CGFloat(max(shares.count - 1, 0)))
            HStack(spacing: Self.gap) {
                ForEach(shares.indices, id: \.self) { index in
                    Capsule()
                        .fill(shares[index].1)
                        .frame(width: usable * shares[index].0)
                        .scaleEffect(x: grown || reduceMotion ? 1 : 0.02, y: 1, anchor: .leading)
                        .animation(
                            AppAnimation.motionAware(AppAnimation.staggered(index: index).delay(delay), reduceMotion: reduceMotion),
                            value: grown
                        )
                }
            }
        }
        .onAppear { grown = true }
    }
}
