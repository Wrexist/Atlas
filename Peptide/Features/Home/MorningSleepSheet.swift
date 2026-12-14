import SwiftUI

/// The first open after a night's sleep: how much energy the body woke up
/// with (the Recovery score) charging up around last night's sleep score,
/// then the night itself — time asleep against the target, bed and wake
/// times, and the stages. Read-only on purpose: the daily check-in stays
/// the one place that asks how the user feels, and this sheet only offers
/// the way there.
struct MorningSleepSheet: View {
    let summary: MorningSleepEngine.Summary
    let greeting: String
    /// False once today's check-in is done, so the sheet never asks twice.
    let offersCheckIn: Bool
    let onCheckIn: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var filled = false
    @State private var chargedTrigger = 0

    // MARK: - Layout

    private static let outerDiameter: CGFloat = 232
    private static let outerStroke: CGFloat = 20
    private static let ringGap: CGFloat = 8
    private static let innerStroke: CGFloat = 14
    private static var innerDiameter: CGFloat { outerDiameter - 2 * (outerStroke + ringGap) }
    /// Waits out the sheet's own slide-up so the charge is seen from empty.
    private static let fillDelay: Duration = .milliseconds(450)
    /// The inner ring trails the outer one, so the two read as layers.
    private static let innerLag = 0.25
    /// The haptic lands as the charge settles.
    private static let settleDelay: Duration = .milliseconds(1700)
    /// The stage bar grows once the rings have the eye.
    private static let stageDelay = 0.9
    /// The ring centre stops growing here; past it the number would clip.
    private static let centreCap: DynamicTypeSize = .accessibility1

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xl) {
                header.sectionAppear(index: 0)
                hero.sectionAppear(index: 1)
                nightCard.sectionAppear(index: 2)
                actions.sectionAppear(index: 3)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.lg)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("morning-sleep")
        .background(alignment: .top) { nightWash }
        .overlay(alignment: .topTrailing) {
            GlassIconButton(icon: "xmark", accessibilityLabel: "Close") { dismiss() }
                .accessibilityIdentifier("morning-sleep-close")
                .padding(Spacing.md)
        }
        .appSensoryFeedback(.success, trigger: chargedTrigger)
        .task { await charge() }
    }

    private func charge() async {
        if !reduceMotion { try? await Task.sleep(for: Self.fillDelay) }
        filled = true
        if !reduceMotion { try? await Task.sleep(for: Self.settleDelay) }
        guard !Task.isCancelled else { return }
        chargedTrigger &+= 1
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: Spacing.sm) {
            Label("Last night", systemImage: "moon.zzz.fill")
                .font(AppFont.scaled(11, weight: .semibold, in: min(dynamicTypeSize, Self.centreCap)))
                .tracking(0.8)
                .textCase(.uppercase)
                .foregroundStyle(AppColor.ringSleepStart)
            Text(greeting)
                .font(AppFont.scaled(30, weight: .bold, relativeTo: .largeTitle, in: min(dynamicTypeSize, .accessibility1)))
                .foregroundStyle(AppColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(headline)
                .font(AppFont.scaled(16, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.xl)
    }

    private var headline: LocalizedStringKey {
        switch summary.energyLevel {
        case .charged: "Your body is charged. A good day to push."
        case .steady: "A solid night. Train as planned."
        case .low: "Running low today. Go lighter and rest well."
        case nil:
            summary.sleepScore >= 75
                ? "A good night's sleep."
                : "A shorter night than you need. Take it easy where you can."
        }
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: Spacing.lg) {
            rings
                .heroTilt(isLive: !reduceMotion && !ScreenshotMode.shared.isEnabled, foldsOnScroll: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(heroAccessibilityLabel)
            pills
            if summary.energy != nil {
                Text("Energy is your Recovery score: HRV, sleep and resting heart rate.")
                    .font(AppFont.scaled(13, in: min(dynamicTypeSize, .xxxLarge)))
                    .foregroundStyle(AppColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var rings: some View {
        ZStack {
            energyAura
            if let energy = summary.energy {
                ring(progress: Double(energy) / 100, diameter: Self.outerDiameter, stroke: Self.outerStroke,
                     gradient: [AppColor.ringRecoveryStart, AppColor.ringRecoveryEnd], lag: 0)
                ring(progress: Double(summary.sleepScore) / 100, diameter: Self.innerDiameter, stroke: Self.innerStroke,
                     gradient: [AppColor.ringSleepStart, AppColor.ringSleepEnd], lag: Self.innerLag)
                centre(icon: "bolt.fill", tint: AppColor.ringRecoveryStart, value: energy, label: "Energy") { Text("\($0)%") }
            } else {
                ring(progress: Double(summary.sleepScore) / 100, diameter: Self.outerDiameter, stroke: Self.outerStroke,
                     gradient: [AppColor.ringSleepStart, AppColor.ringSleepEnd], lag: 0)
                centre(icon: "moon.fill", tint: AppColor.ringSleepStart, value: summary.sleepScore, label: "Sleep score") { Text("\($0)") }
            }
        }
        .frame(width: Self.outerDiameter * 1.2, height: Self.outerDiameter * 1.2)
    }

    private func ring(progress: Double, diameter: CGFloat, stroke: CGFloat, gradient: [Color], lag: Double) -> some View {
        MetricRing(
            progress: filled ? progress : 0,
            diameter: diameter,
            strokeWidth: stroke,
            gradient: gradient,
            raised: true,
            glows: true,
            fillAnimation: AppAnimation.charge.delay(lag)
        ) { EmptyView() }
    }

    private func centre(
        icon: String,
        tint: Color,
        value: Int,
        label: LocalizedStringKey,
        text: @escaping (Int) -> Text
    ) -> some View {
        let cap = min(dynamicTypeSize, Self.centreCap)
        return VStack(spacing: Spacing.xxs) {
            Image(systemName: icon)
                .font(AppFont.scaled(20, weight: .semibold, in: cap))
                .foregroundStyle(tint)
                .symbolEffect(.bounce, value: chargedTrigger)
            CountUpNumber(value: filled ? value : 0, animation: AppAnimation.charge, text: text)
                .font(AppFont.scaled(48, weight: .light, in: cap))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(AppFont.scaled(13, weight: .medium, in: cap))
                .foregroundStyle(AppColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: Self.innerDiameter - 2 * Self.innerStroke - Spacing.md)
        .tiltParallax(depth: 6)
    }

    /// A soft light of the energy colour that swells as the charge fills,
    /// so a charged morning glows brighter than a low one.
    private var energyAura: some View {
        let tint = summary.energy == nil ? AppColor.ringSleepStart : AppColor.ringRecoveryStart
        let strength = Double(summary.energy ?? summary.sleepScore) / 100
        return Circle()
            .fill(RadialGradient(
                colors: [tint.opacity(0.22 * strength), .clear],
                center: .center,
                startRadius: Self.innerDiameter * 0.3,
                endRadius: Self.outerDiameter * 0.6
            ))
            .scaleEffect(filled || reduceMotion ? 1 : 0.7)
            .opacity(filled || reduceMotion ? 1 : 0)
            .animation(AppAnimation.motionAware(AppAnimation.charge, reduceMotion: reduceMotion), value: filled)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var pills: some View {
        let sleep = GlancePill(text: Text("Sleep score \(summary.sleepScore)"), tint: AppColor.ringSleepStart, sizeCap: .accessibility2)
        if let energy = summary.energy {
            HStack(spacing: Spacing.sm) {
                GlancePill(text: Text("Energy \(energy)%"), tint: AppColor.ringRecoveryStart, sizeCap: .accessibility2)
                sleep
            }
            .accessibilityHidden(true)
        }
    }

    private var heroAccessibilityLabel: String {
        guard let energy = summary.energy else {
            return String(localized: "Sleep score \(summary.sleepScore)")
        }
        return String(localized: "Energy \(energy) percent. Sleep score \(summary.sleepScore).")
    }

    // MARK: - Night

    private var nightCard: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: Spacing.md) {
                    asleep
                    Spacer(minLength: Spacing.sm)
                    bedAndWake(alignment: .trailing)
                }
                VStack(alignment: .leading, spacing: Spacing.md) {
                    asleep
                    bedAndWake(alignment: .leading)
                }
            }
            if summary.night.hasStages {
                stages
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glanceSurface()
        .accessibilityElement(children: .combine)
    }

    private var asleep: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("Asleep")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
            Text(Self.duration(summary.night.asleep))
                .font(AppFont.scaled(32, weight: .light, relativeTo: .title1))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
            Text("of \(summary.targetHours.formatted(.number.precision(.fractionLength(0...1)))) h target")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
        }
    }

    private func bedAndWake(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: Spacing.xs) {
            clockRow(icon: "moon.fill", label: "Fell asleep", time: summary.night.start)
            clockRow(icon: "sunrise.fill", label: "Woke up", time: summary.night.end)
        }
    }

    private func clockRow(icon: String, label: LocalizedStringKey, time: Date) -> some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: icon)
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.ringSleepStart)
                .accessibilityHidden(true)
            Text(label)
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
            Text(time.formatted(date: .omitted, time: .shortened))
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
        }
    }

    private var stageParts: [(name: LocalizedStringKey, seconds: TimeInterval, tint: Color)] {
        [
            ("Deep sleep", summary.night.deep, AppColor.sleepDeep),
            ("Core sleep", summary.night.core, AppColor.sleepCore),
            ("REM sleep", summary.night.rem, AppColor.sleepREM),
            ("Awake", summary.night.awake, AppColor.textTertiary),
        ]
    }

    private var stages: some View {
        let parts = stageParts.filter { $0.seconds > 0 }
        let total = max(1, parts.reduce(0) { $0 + $1.seconds })
        return VStack(alignment: .leading, spacing: Spacing.md) {
            SleepStageBar(shares: parts.map { ($0.seconds / total, $0.tint) }, delay: Self.stageDelay)
                .frame(height: 10)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Spacing.sm) {
                    ForEach(parts.indices, id: \.self) { index in
                        stageLegend(parts[index]).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    ForEach(parts.indices, id: \.self) { index in
                        stageLegend(parts[index])
                    }
                }
            }
        }
    }

    private func stageLegend(_ part: (name: LocalizedStringKey, seconds: TimeInterval, tint: Color)) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(Self.duration(part.seconds))
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
            HStack(spacing: Spacing.xs) {
                Circle()
                    .fill(part.tint)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(part.name)
                    .font(AppFont.scaled(11))
                    .foregroundStyle(AppColor.textSecondary)
                    .lineLimit(1)
            }
        }
        .fixedSize()
    }

    // MARK: - Actions

    private var actions: some View {
        VStack(spacing: Spacing.sm) {
            GlassButton(title: "Start the day", icon: "sun.max.fill", style: .primary, isFullWidth: true) {
                dismiss()
            }
            if offersCheckIn {
                GlassButton(title: "Do today's check-in", style: .ghost, isFullWidth: true, action: onCheckIn)
            }
        }
    }

    // MARK: - Backdrop

    /// Night light washing down from the top edge, fading out before the
    /// card, so the sheet opens on the night it is about.
    private var nightWash: some View {
        LinearGradient(
            colors: [AppColor.ringSleepEnd.opacity(0.24), AppColor.ringSleepEnd.opacity(0)],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 420)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    // MARK: - Formatting

    private static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }
}

#Preview {
    Color.clear.sheet(isPresented: .constant(true)) {
        MorningSleepSheet(summary: MorningSleepEngine.demo(), greeting: "Good morning", offersCheckIn: true) {}
            .liquidGlassPresentation(detents: [.large])
    }
}
