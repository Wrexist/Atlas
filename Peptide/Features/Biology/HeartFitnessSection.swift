import SwiftUI

/// "Heart and fitness" on the Biology tab: cardio fitness (VO2 max) with
/// where it places the user in their age group, then heart rate recovery
/// after workouts and walking heart rate. The parent shows it only once
/// `load()` finds at least one of them.
struct HeartFitnessSection: View {
    let summary: HeartFitnessEngine.Summary
    var sex: BiologicalSex = .unspecified

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HomeSectionHeader(
                title: "Heart and fitness",
                subtitle: "Apple Watch, last three months",
                marked: true
            )
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    if let fitness = summary.cardioFitness {
                        cardioFitness(fitness)
                    }
                    tiles
                }
            }
        }
        .biologyCardReveal()
    }

    // MARK: - Cardio fitness

    private func cardioFitness(_ fitness: HeartFitnessEngine.CardioFitness) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Cardio fitness")
                        .font(AppFont.scaled(13))
                        .foregroundStyle(AppColor.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                        Text(fitness.latest.formatted(.number.precision(.fractionLength(1))))
                            .font(AppFont.scaled(24, weight: .light))
                            .foregroundStyle(AppColor.textPrimary)
                            .monospacedDigit()
                        Text("VO2 max")
                            .font(AppFont.scaled(13))
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    // The watch estimates VO2 max only after some outdoor
                    // workouts, so the newest value can be weeks old.
                    if fitness.date < Date().addingTimeInterval(-Self.staleAfter) {
                        Text("Measured \(Self.shortDate(fitness.date))")
                            .font(AppFont.scaled(11))
                            .foregroundStyle(AppColor.textTertiary)
                    }
                }
                Spacer(minLength: Spacing.sm)
                if let change = fitness.change, abs(change) >= 0.1 {
                    VStack(alignment: .trailing, spacing: Spacing.xxs) {
                        Text(Self.signed(change))
                            .font(AppFont.scaled(13, weight: .semibold))
                            .foregroundStyle(change > 0 ? AppColor.positive : AppColor.textSecondary)
                            .monospacedDigit()
                        if let since = fitness.changeSince {
                            Text("since \(Self.shortDate(since))")
                                .font(AppFont.scaled(11))
                                .foregroundStyle(AppColor.textTertiary)
                        }
                    }
                }
            }
            if let share = fitness.betterThan {
                PercentileBar(share: share)
                    .frame(height: 10)
                    .accessibilityHidden(true)
                (sex == .female
                    ? Text("Better than \(share)% of women your age")
                    : Text("Better than \(share)% of men your age"))
                    .font(AppFont.scaled(13))
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Tiles

    @ViewBuilder
    private var tiles: some View {
        let columnCount = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        let columns = Array(repeating: GridItem(.flexible(), spacing: Spacing.sm, alignment: .top), count: columnCount)
        if summary.recovery != nil || summary.walking != nil {
            LazyVGrid(columns: columns, spacing: Spacing.sm) {
                if let recovery = summary.recovery {
                    StatTile(
                        label: "Recovery after workouts",
                        value: Self.bpm(recovery.typicalDrop),
                        icon: "arrow.down.heart.fill",
                        tint: AppColor.accentPrimary,
                        footnote: recovery.typicalDrop >= HeartFitnessEngine.goodRecoveryDrop
                            ? String(localized: "Drop in 1 min. Strong recovery")
                            : String(localized: "Drop in 1 min, last \(recovery.workouts) workouts")
                    )
                }
                if let walking = summary.walking {
                    StatTile(
                        label: "Walking heart rate",
                        value: Self.bpm(walking.recent),
                        icon: "figure.walk",
                        tint: AppColor.accentPrimary,
                        footnote: walking.change.map { change in
                            abs(change) < 1
                                ? String(localized: "7-day avg, steady")
                                : String(localized: "7-day avg, \(Self.signedBpm(change)) vs before")
                        } ?? String(localized: "7-day avg")
                    )
                }
            }
        }
    }

    // MARK: - Loading

    static func load(age: Int?, sex: BiologicalSex) async -> HeartFitnessEngine.Summary? {
        let health = HealthKitService.shared
        let days = HeartFitnessEngine.readDays
        async let vo2 = health.dailyVO2Max(days: days)
        async let recovery = health.heartRateRecoveryDrops(days: days)
        async let walking = health.dailyWalkingHeartRate(days: 35)
        return HeartFitnessEngine.summary(
            vo2Max: await vo2,
            recoveryDrops: await recovery,
            walkingHeartRate: await walking,
            age: age,
            sex: sex
        )
    }

    static let demoSummary = HeartFitnessEngine.Summary(
        cardioFitness: .init(latest: 47.6, date: .now, change: 1.4, changeSince: .now.addingTimeInterval(-90 * 86_400), betterThan: 78),
        recovery: .init(typicalDrop: 24, workouts: 5),
        walking: .init(recent: 96, change: -3)
    )

    // MARK: - Formatting

    /// A VO2 max estimate older than this is dated on the card.
    private static let staleAfter: TimeInterval = 7 * 86_400

    private static func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    private static func bpm(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0))) + " " + String(localized: "bpm")
    }

    private static func signedBpm(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false)))
    }

    private static func signed(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
    }
}

/// A 0–100 track with quartile ticks and a dot at the user's percentile.
private struct PercentileBar: View {
    let share: Int

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppColor.track)
                    .frame(height: height * 0.5)
                Capsule()
                    .fill(AppColor.accentPrimary.opacity(0.35))
                    .frame(width: width * Double(share) / 100, height: height * 0.5)
                ForEach([25, 50, 75], id: \.self) { tick in
                    Rectangle()
                        .fill(AppColor.textTertiary.opacity(0.5))
                        .frame(width: 1, height: height * 0.5)
                        .offset(x: width * Double(tick) / 100)
                }
                Circle()
                    .fill(AppColor.accentPrimary)
                    .frame(width: height, height: height)
                    .offset(x: (width - height) * Double(share) / 100)
            }
            .frame(height: height)
        }
    }
}
