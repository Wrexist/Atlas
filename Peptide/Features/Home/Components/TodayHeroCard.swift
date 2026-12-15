import SwiftUI

/// Today's summary card: one ring for how far the whole day has come, and a
/// bar per health goal (calories, steps, water, habits) beside it. It speaks
/// the At a glance language (glass with a lit rim, a glowing ring with its
/// glyph over a counting number, bars in each goal's own colour) and tilts a
/// few degrees as the phone moves or the card scrolls away.
struct TodayHeroCard: View {
    struct Part: Identifiable, Equatable {
        enum Kind: String { case calories, steps, water, habits }
        let kind: Kind
        /// 0…1 toward the day's goal.
        let fraction: Double
        /// What the bar's trailing figure reads, already formatted.
        let value: String
        /// Past a target that is a ceiling, not a floor — the calorie
        /// bar then reads as a warning instead of a met goal.
        let isOverTarget: Bool
        var id: Kind { kind }

        init(kind: Kind, fraction: Double, value: String, isOverTarget: Bool = false) {
            self.kind = kind
            self.fraction = min(max(fraction, 0), 1)
            self.value = value
            self.isOverTarget = isOverTarget
        }

        /// A goal read as a share of its target.
        init(kind: Kind, amount: Double, goal: Double) {
            self.init(
                kind: kind,
                fraction: goal > 0 ? amount / goal : 0,
                value: (goal > 0 ? amount / goal : 0).formatted(.percent.precision(.fractionLength(0)))
            )
        }

        /// Share of the target eaten past which the day counts as over.
        static let calorieTolerance = 1 + CalorieBudget.tolerance

        /// Calories peak at the target: within the tolerance the bar is
        /// full, and beyond it the bar drains by the overshoot, so eating
        /// 150% of a cut's target doesn't count as a met goal. The
        /// figure still reads the true share.
        static func calories(amount: Double, goal: Double) -> Part {
            guard goal > 0 else { return Part(kind: .calories, amount: amount, goal: goal) }
            let ceiling = goal * calorieTolerance
            let isOver = amount > ceiling
            let fraction = isOver ? 1 - (amount - ceiling) / goal : amount / goal
            return Part(
                kind: .calories,
                fraction: fraction,
                value: (amount / goal).formatted(.percent.precision(.fractionLength(0))),
                isOverTarget: isOver
            )
        }

        /// A count of things to tick off, read as a share like the rest
        /// so every bar's figure scans the same way.
        init(kind: Kind, done: Int, total: Int) {
            self.init(kind: kind, amount: Double(done), goal: Double(total))
        }
    }

    let parts: [Part]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Grows with the percent inside it, so "68%" never truncates.
    @ScaledMetric(relativeTo: .title3) private var ringSize: CGFloat = 96
    @State private var drawn = false
    @State private var isOnScreen = true
    @State private var isShown = false

    /// Every goal weighs the same, so a full water bottle counts as
    /// much as a full plate.
    private var progress: Double {
        parts.isEmpty ? 0 : parts.reduce(0) { $0 + $1.fraction } / Double(parts.count)
    }

    /// Tilt runs only while the card is on screen, and never for reduce
    /// motion or screenshot captures, which need still frames.
    private var isLive: Bool {
        isOnScreen && isShown && !reduceMotion && !ScreenshotMode.shared.isEnabled
    }

    var body: some View {
        content
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glanceSurface()
            .heroTilt(isLive: isLive)
            .onScrollVisibilityChange { isOnScreen = $0 }
            .onAppear {
                isShown = true
                AppAnimation.with(AppAnimation.draw) { drawn = true }
            }
            .onDisappear { isShown = false }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Daily goals"))
            .accessibilityValue(accessibilityValue)
            .accessibilityIdentifier("today-hero")
    }

    @ViewBuilder
    private var content: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                heading
                ring
                bars
            }
        } else {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                heading
                HStack(alignment: .center, spacing: Spacing.xl) {
                    ring
                    bars
                }
            }
        }
    }

    private var heading: some View {
        Text("Daily goals")
            .font(AppFont.eyebrow)
            .textCase(.uppercase)
            .tracking(0.8)
            .foregroundStyle(AppColor.textSecondary)
    }

    private var ring: some View {
        TodayHeroRing(progress: progress, diameter: ringSize)
    }

    private var bars: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            ForEach(Array(parts.enumerated()), id: \.element.id) { offset, part in
                TodayHeroBar(part: part, drawn: drawn, order: offset)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var accessibilityValue: String {
        let percent = progress.formatted(.percent.precision(.fractionLength(0)))
        let lines = parts.map { part in
            let line = "\(String(localized: part.title)) \(part.value)"
            return part.isOverTarget ? String(localized: "\(line), over target") : line
        }
        return ([percent] + lines).joined(separator: ", ")
    }
}

private extension TodayHeroCard.Part {
    var title: LocalizedStringResource {
        switch kind {
        case .calories: "Calories"
        case .steps: "Steps"
        case .water: "Water"
        case .habits: "Habits"
        }
    }

    var symbol: String {
        switch kind {
        case .calories: "flame.fill"
        case .steps: "figure.walk"
        case .water: "drop.fill"
        case .habits: "checkmark.seal.fill"
        }
    }

    /// Each goal's own data colour, the same one it wears on Meals.
    var tint: Color {
        switch kind {
        case .calories: AppColor.macroCalories
        case .steps: AppColor.ringRecoveryStart
        case .water: AppColor.macroWater
        case .habits: AppColor.accentPrimary
        }
    }
}

// MARK: - Ring

/// The day's ring in the glance language: a glowing accent arc that fills
/// as the card lands, a target glyph over the percent, and the percent
/// counting up with the arc.
private struct TodayHeroRing: View {
    let progress: Double
    let diameter: CGFloat

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let strokeRatio: CGFloat = 10 / 96

    var body: some View {
        MetricRing(
            progress: progress,
            diameter: diameter,
            strokeWidth: diameter * Self.strokeRatio,
            gradient: [AppColor.accentLight, AppColor.accentPrimary],
            appearAnimated: true,
            celebrateAtCompletion: true,
            raised: true,
            glows: true
        ) {
            VStack(spacing: Spacing.xxs) {
                if !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: "target")
                        .font(AppFont.scaled(16, weight: .semibold))
                        .foregroundStyle(progress > 0 ? AppColor.accentPrimary : AppColor.textSecondary)
                        .accessibilityHidden(true)
                }
                // The bars' own percent style, so sv reads "58 %" like them.
                CountUpNumber(value: Int((progress * 100).rounded())) {
                    Text(Double($0) / 100, format: .percent.precision(.fractionLength(0)))
                }
                    // The trio's size: "100 %" with its space fits the ring.
                    .font(AppFont.scaled(20, weight: .semibold, relativeTo: .title3))
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textPrimary)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                // The ring is every goal together, not one of the bars.
                if !dynamicTypeSize.isAccessibilitySize {
                    Text("Total")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(AppColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, diameter * Self.strokeRatio)
        }
        .tiltParallax(depth: 3)
    }
}

// MARK: - Bar

/// One goal: its glyph and name in the goal's colour, the figure, and a
/// bar that grows in on its own beat after the ring.
private struct TodayHeroBar: View {
    let part: TodayHeroCard.Part
    let drawn: Bool
    let order: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let barHeight: CGFloat = 6

    private var fill: Color {
        part.isOverTarget ? AppColor.warning : part.tint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: part.symbol)
                    .font(AppFont.chipText)
                    .foregroundStyle(part.fraction > 0 ? part.tint : AppColor.textSecondary)
                    .accessibilityHidden(true)
                Text(part.title)
                    .font(AppFont.chipText)
                    .foregroundStyle(AppColor.textPrimary)
                Spacer(minLength: Spacing.xs)
                if part.isOverTarget {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(AppFont.chipText)
                        .foregroundStyle(AppColor.warning)
                        .accessibilityHidden(true)
                }
                Text(verbatim: part.value)
                    .font(AppFont.chipText)
                    .foregroundStyle(AppColor.textSecondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            Capsule()
                .fill(part.tint.opacity(0.14))
                .frame(height: Self.barHeight)
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        Capsule()
                            .fill(fill)
                            .frame(width: max(Self.barHeight, geo.size.width * (drawn ? part.fraction : 0)))
                            .opacity(part.fraction > 0 && drawn ? 1 : 0)
                    }
                }
                .animation(
                    AppAnimation.motionAware(AppAnimation.staggered(index: order + 1), reduceMotion: reduceMotion),
                    value: drawn
                )
        }
        .appAnimation(AppAnimation.springSmooth, value: part.fraction)
    }
}

// MARK: - Backdrop

/// Today's page: the shared backdrop plus, in dark mode, a pool of
/// accent light behind the hero that dims as the page scrolls. Light
/// mode keeps the plain warm page; green over cream turned it grey.
struct TodayBackdrop: View {
    /// 0 at rest, 1 once the header has scrolled away. A binding, so a
    /// scroll frame re-renders the backdrop and not the whole page.
    @Binding var fade: Double

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        PageBackdrop()
            .overlay {
                RadialGradient(
                    colors: [AppColor.accentPrimary.opacity(colorScheme == .dark ? 0.13 : 0), AppColor.accentPrimary.opacity(0)],
                    center: UnitPoint(x: 0.3, y: 0.08),
                    startRadius: 0,
                    endRadius: 300
                )
                .opacity(1 - fade * 0.7)
            }
    }
}

#Preview {
    TodayHeroCard(parts: [
        .calories(amount: 1620, goal: 2400),
        .init(kind: .steps, amount: 6210, goal: 8000),
        .init(kind: .water, amount: 48, goal: 100),
        .init(kind: .habits, done: 3, total: 5),
    ])
    .padding()
    .pageBackground()
}
