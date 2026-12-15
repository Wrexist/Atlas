import SwiftUI

/// A whole number that counts up from zero the first time it appears and
/// counts to each new value after that, passing through every integer on
/// the way. Pair it with a `MetricRing` given the same `delay` and the
/// number lands with the arc, because both ride `AppAnimation.springSmooth`.
/// Under Reduce Motion it shows the value straight away.
struct CountUpNumber: View {
    let value: Int
    var delay: Double = 0
    /// Match the paired ring's `fillAnimation` so both land together.
    var animation: Animation = AppAnimation.springSmooth
    /// Builds the text for one step of the count, e.g. `Text("\($0)%")`.
    let text: (Int) -> Text

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0
    /// The highest target so far in this count. The spring overshoots a
    /// little, and a ring at 100% must never read 101%.
    @State private var ceiling: Double = 0
    @State private var hasAppeared = false

    var body: some View {
        CountingText(value: shown, ceiling: ceiling, text: text)
            .onAppear { appear() }
            .onChange(of: value) { _, newValue in count(to: newValue, delay: 0) }
    }

    private func appear() {
        guard !hasAppeared else { return }
        hasAppeared = true
        count(to: value, delay: delay)
    }

    private func count(to target: Int, delay: Double) {
        let target = Double(target)
        ceiling = max(shown, target)
        withAnimation(AppAnimation.motionAware(animation.delay(delay), reduceMotion: reduceMotion)) {
            shown = target
        }
    }
}

/// Re-renders the number on every animation frame: SwiftUI interpolates
/// `animatableData`, and the body rounds it to the integer on screen.
private struct CountingText: View, Animatable {
    var value: Double
    let ceiling: Double
    let text: (Int) -> Text

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        text(Int(min(max(value, 0), ceiling).rounded()))
    }
}

#Preview {
    VStack(spacing: Spacing.lg) {
        CountUpNumber(value: 69) { Text("\($0)%") }
        CountUpNumber(value: 100, delay: 0.2) { Text("\($0)%") }
    }
    .font(AppFont.scaled(28, weight: .semibold))
    .monospacedDigit()
    .foregroundStyle(AppColor.textPrimary)
    .padding(Spacing.lg)
}
