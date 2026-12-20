import SwiftUI

/// "Data behind it": how sure the estimate is, which signals it counted,
/// and — for each one it couldn't — the single thing that would add it.
/// The same card serves the building state, where it is the answer to
/// "why don't I have a number yet?".
struct BioAgeCoverageCard: View {
    let inputs: BiologicalAgeEngine.Inputs
    let healthConnected: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private var presentKinds: [BiologicalAgeEngine.Driver.Kind] {
        BiologicalAgeEngine.drivers(for: inputs).map(\.kind)
    }

    /// Missing signals first: each carries the one step that would add
    /// it, and those steps are what this card is for. Counted ones
    /// follow, in the engine's order.
    private var orderedKinds: [BiologicalAgeEngine.Driver.Kind] {
        let present = Set(presentKinds)
        let all = BiologicalAgeEngine.Driver.Kind.allCases
        return all.filter { !present.contains($0) } + all.filter { present.contains($0) }
    }

    private var confidence: Double {
        BiologicalAgeEngine.confidenceScore(
            coverage: BiologicalAgeEngine.coverage(of: presentKinds),
            healthDataDays: inputs.healthDataDays
        )
    }

    /// Before the first estimate, the day it unlocks with the signals
    /// present, the same count the hero shows; the full window once
    /// only more signals can unlock it.
    private var firstEstimateDays: Int {
        BiologicalAgeEngine.minimumDays(forCoverage: BiologicalAgeEngine.coverage(of: presentKinds))
            ?? BiologicalAgeEngine.windowDays
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HomeSectionHeader(
                title: "Data behind it",
                subtitle: "More signals and more days make the estimate steadier."
            )

            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    confidenceHeader
                    VStack(spacing: Spacing.md) {
                        ForEach(Array(orderedKinds.enumerated()), id: \.element) { index, kind in
                            signalRow(kind, index: index)
                        }
                    }
                }
            }
        }
        .onAppear {
            guard !appeared else { return }
            withAnimation(reduceMotion ? nil : AppAnimation.springSmooth) { appeared = true }
        }
    }

    private var confidenceHeader: some View {
        let total = BiologicalAgeEngine.Driver.Kind.allCases.count
        let ready = confidence >= BiologicalAgeEngine.minConfidence
        let dayTarget = ready ? BiologicalAgeEngine.windowDays : firstEstimateDays
        let title = Text(ready ? BioAgeHeroSection.confidenceLabel(confidence) : String(localized: "Not enough data yet"))
            .font(AppFont.scaled(16, weight: .semibold))
            .foregroundStyle(AppColor.textPrimary)
        let count = Text("\(presentKinds.count) of \(total) signals")
            .font(AppFont.scaled(13, weight: .medium))
            .foregroundStyle(AppColor.textSecondary)
            .monospacedDigit()
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    title
                    Spacer()
                    count
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    title
                    count
                }
            }
            GlassProgressBar(progress: confidence)
            Text("\(min(inputs.healthDataDays, dayTarget)) of \(dayTarget) days of heart and sleep data")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func signalRow(_ kind: BiologicalAgeEngine.Driver.Kind, index: Int) -> some View {
        let present = presentKinds.contains(kind)
        return HStack(alignment: .top, spacing: Spacing.md) {
            // The drivers card's key, so a signal looks the same in both;
            // a missing one recedes instead of changing colour.
            IconTile(kind.icon, size: 32)
                .opacity(present ? 1 : 0.4)

            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(kind.displayName)
                    .font(AppFont.scaled(16, weight: present ? .semibold : .regular))
                    .foregroundStyle(present ? AppColor.textPrimary : AppColor.textSecondary)
                if !present {
                    Text(guidance(for: kind))
                        .font(AppFont.scaled(13))
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 0)

            Image(systemName: present ? "checkmark.circle.fill" : "circle.dashed")
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(present ? AppColor.textSecondary : AppColor.textTertiary)
                .scaleEffect(appeared || reduceMotion ? 1 : 0.4)
                .opacity(appeared ? 1 : 0)
                .animation(reduceMotion ? nil : AppAnimation.staggered(index: index), value: appeared)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(present ? String(localized: "Counted") : String(localized: "Not counted")))
    }

    private func guidance(for kind: BiologicalAgeEngine.Driver.Kind) -> String {
        if kind.comesFromHealth && !healthConnected {
            return String(localized: "Connect Apple Health to include this.")
        }
        return kind.guidance
    }
}

#Preview {
    ScrollView {
        BioAgeCoverageCard(
            inputs: .init(chronologicalAge: 35, hrvMedian30d: 48, rhrMedian30d: 58,
                          sleepHoursMedian30d: 7.1, stepsMedian30d: 8_400, healthDataDays: 22),
            healthConnected: true
        )
        .padding(Spacing.screenPadding)
    }
    .background(AppColor.background)
}
