import SwiftUI

/// One night on a card: time asleep against the target, when sleep began
/// and ended, and the stages. Shared by the morning sleep sheet and the
/// Sleep detail sheet so the night reads the same in both.
struct SleepNightCard: View {
    let night: SleepScoreEngine.Night
    let targetHours: Double
    /// Seconds before the stage bar grows, so it can wait for a ring above.
    var stageDelay: Double = 0

    var body: some View {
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
            if night.hasStages {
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
            Text(Self.duration(night.asleep))
                .font(AppFont.scaled(32, weight: .light, relativeTo: .title1))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
            Text("of \(targetHours.formatted(.number.precision(.fractionLength(0...1)))) h target")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
        }
    }

    private func bedAndWake(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: Spacing.xs) {
            clockRow(icon: "moon.fill", label: "Fell asleep", time: night.start)
            clockRow(icon: "sunrise.fill", label: "Woke up", time: night.end)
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
            ("Deep sleep", night.deep, AppColor.sleepDeep),
            ("Core sleep", night.core, AppColor.sleepCore),
            ("REM sleep", night.rem, AppColor.sleepREM),
            ("Awake", night.awake, AppColor.textTertiary),
        ]
    }

    private var stages: some View {
        let parts = stageParts.filter { $0.seconds > 0 }
        let total = max(1, parts.reduce(0) { $0 + $1.seconds })
        return VStack(alignment: .leading, spacing: Spacing.md) {
            SleepStageBar(shares: parts.map { ($0.seconds / total, $0.tint) }, delay: stageDelay)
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

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }
}
