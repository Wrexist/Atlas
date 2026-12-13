import SwiftUI

/// "Sleep and rhythm" on the Biology tab: the last two weeks of nights
/// from Apple Health, reduced by `SleepInsightsEngine` to the newest
/// night's score, duration, stages, bed and wake times, the Sleep
/// Regularity Index and sleep debt, plus today's daylight and, for users
/// who log meals, how nights after a late meal compare.
/// The parent shows it only once `load()` finds at least
/// `SleepInsightsEngine.minNights` nights, so a new user never sees a
/// card of dashes. Wrist temperature lives with the other overnight
/// vitals in `NightlyVitalsSection`.
struct SleepInsightsSection: View {
    let insights: SleepInsightsEngine.Insights
    var daylight: DaylightEngine.Summary?
    var lateMeal: LateMealSleepEngine.Result?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HomeSectionHeader(
                title: "Sleep and rhythm",
                subtitle: "Last \(insights.nightCount) nights from Apple Health",
                marked: true
            )
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    summary(insights)
                    if let shares = insights.stageShares {
                        stages(shares)
                    }
                    tiles(insights)
                    consistencyNote(insights.consistency)
                    if let lateMeal {
                        LateMealSleepRow(result: lateMeal)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("sleep-rhythm")
        }
        .biologyCardReveal()
    }

    /// The last two weeks of nights from Apple Health, or nil while there
    /// are too few to say anything.
    static func load(targetHours: Double = RecoveryScoreEngine.defaultSleepTargetHours) async -> SleepInsightsEngine.Insights? {
        let segments = await HealthKitService.shared.sleepSegments(nights: SleepInsightsEngine.windowNights)
        let nights = SleepScoreEngine.nights(from: segments, calendar: .current)
        return SleepInsightsEngine.insights(nights: nights, targetHours: targetHours, now: .now, calendar: .current)
    }

    /// Today's daylight against the past week, or nil without readings.
    static func loadDaylight() async -> DaylightEngine.Summary? {
        let daily = await HealthKitService.shared.dailyDaylightMinutes(days: DaylightEngine.readDays)
        return DaylightEngine.summary(daily: daily, now: .now, calendar: .current)
    }

    static let demoDaylight = DaylightEngine.Summary(today: 38, weekAverage: 52)

    /// Two weeks of short, uneven nights for the screenshot demo.
    static let demoInsights = SleepInsightsEngine.Insights(
        nightCount: 14,
        averageAsleep: 5 * 3600 + 56 * 60,
        efficiency: 0.98,
        stageShares: .init(deep: 0.17, core: 0.58, rem: 0.25),
        averageBedtime: 52,
        averageWake: 6 * 60 + 57,
        bedtimeSpread: 70,
        wakeSpread: 104,
        sleepDebt: 17 * 3600 + 21 * 60,
        latestScore: 74,
        latestNightEnd: .now,
        regularity: 71
    )

    // MARK: - Rows

    /// The newest night's score on a raised ring, beside the fortnight's
    /// average asleep and efficiency.
    private func summary(_ insights: SleepInsightsEngine.Insights) -> some View {
        // The glance ring: lavender glow, the moon over the score, and
        // the score counting up as the arc fills.
        let ring = MetricRing(
            progress: Double(insights.latestScore) / 100,
            diameter: 92,
            strokeWidth: 9,
            gradient: [AppColor.ringSleepStart, AppColor.ringSleepEnd],
            appearAnimated: true,
            raised: true,
            glows: true
        ) {
            VStack(spacing: Spacing.xxs) {
                Image(systemName: "moon.fill")
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.ringSleepStart)
                    .accessibilityHidden(true)
                CountUpNumber(value: insights.latestScore) { Text("\($0)") }
                    .font(AppFont.scaled(20, weight: .semibold))
                    .foregroundStyle(AppColor.textPrimary)
                    .monospacedDigit()
                Text(latestNightLabel(insights))
                    .font(AppFont.scaled(11))
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
        .tiltParallax(depth: 3)
        let text = VStack(alignment: .leading, spacing: Spacing.xxs) {
            // The ring is hidden at accessibility sizes, so the score moves here.
            if dynamicTypeSize.isAccessibilitySize {
                Text(latestNightIsLastNight(insights)
                     ? String(localized: "Sleep score \(insights.latestScore), latest night")
                     : String(localized: "Sleep score \(insights.latestScore), \(latestNightLabel(insights))"))
                    .font(AppFont.scaled(13))
                    .foregroundStyle(AppColor.textSecondary)
            }
            Text("Average asleep")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
            Text(Self.duration(insights.averageAsleep))
                .font(AppFont.scaled(24, weight: .light))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
            Text("\(insights.efficiency.formatted(.percent.precision(.fractionLength(0)))) efficiency")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        return HStack(alignment: .center, spacing: Spacing.lg) {
            if !dynamicTypeSize.isAccessibilitySize { ring }
            text
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func stages(_ shares: SleepInsightsEngine.StageShares) -> some View {
        let parts: [(LocalizedStringKey, Double, Color)] = [
            ("Deep sleep", shares.deep, AppColor.sleepDeep),
            ("Core sleep", shares.core, AppColor.sleepCore),
            ("REM sleep", shares.rem, AppColor.sleepREM),
        ]
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            StageBar(shares: parts.map { ($0.1, $0.2) })
                .frame(height: 10)
                .accessibilityHidden(true)

            // Three columns while the names fit; stacked rows otherwise,
            // so "Kärnsömn" never breaks mid-word.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Spacing.md) {
                    ForEach(parts.indices, id: \.self) { index in
                        stageLegend(name: parts[index].0, share: parts[index].1, tint: parts[index].2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    ForEach(parts.indices, id: \.self) { index in
                        stageLegend(name: parts[index].0, share: parts[index].1, tint: parts[index].2)
                    }
                }
            }
        }
    }

    private func stageLegend(name: LocalizedStringKey, share: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(share.formatted(.percent.precision(.fractionLength(0))))
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
            HStack(spacing: Spacing.xs) {
                Circle()
                    .fill(tint)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(name)
                    .font(AppFont.scaled(13))
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The schedule as a pair of the app's stat tiles and the debt
    /// under them: each number leads, its name sits under it, and
    /// the qualifier ("varies 1 h 10 min") gets its own line instead of
    /// a "±" squeezed beside the time.
    private func tiles(_ insights: SleepInsightsEngine.Insights) -> some View {
        let columnCount = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        let specs = tileSpecs(insights)
        let rows = stride(from: 0, to: specs.count, by: columnCount).map {
            Array(specs[$0..<min($0 + columnCount, specs.count)])
        }
        return VStack(spacing: Spacing.sm) {
            // Each row is a fixed-height HStack, so both tiles on it
            // stretch to the taller one and the pair never ends on a
            // ragged edge (a LazyVGrid sizes every cell alone).
            ForEach(rows.indices, id: \.self) { row in
                HStack(alignment: .top, spacing: Spacing.sm) {
                    ForEach(rows[row]) { spec in
                        StatTile(
                            label: spec.label,
                            value: spec.value,
                            icon: spec.icon,
                            tint: AppColor.accentPrimary,
                            footnote: spec.footnote,
                            fillsHeight: true
                        )
                    }
                    if rows[row].count < columnCount {
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            // Full width under the pair, so two columns never leave one
            // tile hanging alone on its row. Left out when the past week
            // has too few nights to add up.
            if let debt = insights.sleepDebt {
                StatTile(
                    label: "Sleep debt",
                    value: debt < 60
                        ? String(localized: "None")
                        : Self.duration(debt),
                    icon: "hourglass",
                    tint: AppColor.accentPrimary,
                    footnote: String(localized: "vs \(insights.targetHours.formatted(.number.precision(.fractionLength(0...1)))) h, last 7 nights"),
                    layout: dynamicTypeSize.isAccessibilitySize ? .stacked : .wide
                )
            }
        }
    }

    /// A night that ended today is last night; an older one is named by
    /// the day it ended so a stale score can't pass for last night's.
    private func latestNightIsLastNight(_ insights: SleepInsightsEngine.Insights) -> Bool {
        Calendar.current.isDateInToday(insights.latestNightEnd)
    }

    private func latestNightLabel(_ insights: SleepInsightsEngine.Insights) -> String {
        latestNightIsLastNight(insights)
            ? String(localized: "Score")
            : insights.latestNightEnd.formatted(.dateTime.weekday(.abbreviated))
    }

    private func tileSpecs(_ insights: SleepInsightsEngine.Insights) -> [SleepTileSpec] {
        var specs = [
            SleepTileSpec(
                label: "Bedtime",
                value: Self.time(insights.averageBedtime),
                icon: "moon.fill",
                footnote: String(localized: "Varies by \(Self.minutes(insights.bedtimeSpread))")
            ),
            SleepTileSpec(
                label: "Wake time",
                value: Self.time(insights.averageWake),
                icon: "sunrise.fill",
                footnote: String(localized: "Varies by \(Self.minutes(insights.wakeSpread))")
            )
        ]
        if let regularity = insights.regularity {
            specs.append(SleepTileSpec(
                label: "Regularity",
                value: "\(regularity)",
                icon: "repeat",
                footnote: String(localized: "Same state 24 h apart, of 100")
            ))
        }
        if let daylight {
            specs.append(SleepTileSpec(
                label: "Daylight today",
                value: Self.minutes(daylight.today),
                icon: "sun.max.fill",
                footnote: daylight.weekAverage.map { String(localized: "Week avg \(Self.minutes($0))") }
            ))
        }
        return specs
    }

    /// One plain-language line on how regular the schedule is, with a
    /// mark that says at a glance whether it is good news.
    private func consistencyNote(_ consistency: SleepInsightsEngine.Consistency) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Image(systemName: consistency == .steady ? "checkmark.circle.fill" : "info.circle.fill")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(consistency == .steady ? AppColor.success : AppColor.textSecondary)
                .accessibilityHidden(true)
            Text(Self.consistencyText(consistency))
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Formatting

    // Narrow ("7h 12m") so durations share the "h" the footnotes and the
    // Biomarkers tiles use, rather than putting "hr" beside "h".
    private static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    private static func minutes(_ value: Double) -> String {
        Duration.seconds((value * 60).rounded()).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    private static func time(_ minutesAfterMidnight: Double) -> String {
        SleepInsightsEngine.clockTime(minutesAfterMidnight: minutesAfterMidnight, on: .now, calendar: .current)
            .formatted(date: .omitted, time: .shortened)
    }

    private static func consistencyText(_ consistency: SleepInsightsEngine.Consistency) -> LocalizedStringKey {
        switch consistency {
        case .steady: "Steady times like these help recovery."
        case .variable: "Steadier bed and wake times would help recovery."
        case .irregular: "Aim for the same bed and wake times every day."
        }
    }
}

/// The night's stages as rounded segments with clear gaps between them,
/// growing in from the leading edge one after another on appear.
private struct StageBar: View {
    let shares: [(Double, Color)]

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
                            AppAnimation.motionAware(AppAnimation.staggered(index: index), reduceMotion: reduceMotion),
                            value: grown
                        )
                }
            }
        }
        .onAppear { grown = true }
    }
}

private struct SleepTileSpec: Identifiable {
    let label: LocalizedStringKey
    let value: String
    let icon: String
    let footnote: String?

    var id: String { icon }
}
