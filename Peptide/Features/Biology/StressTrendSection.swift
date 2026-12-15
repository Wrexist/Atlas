import SwiftUI

/// "Stress" on the Biology tab: the average stress of each of the last
/// two weeks of days, and what lines up with calmer or more stressed days
/// for this user. Information, not a diagnosis. The parent shows it only
/// once `load(workSchedule:)` finds enough days.
struct StressTrendSection: View {
    let summary: StressTrendEngine.Summary

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HomeSectionHeader(title: "Stress", subtitle: "While you sit still, by day", marked: true)
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    headline
                    StressDayBars(days: summary.days, average: summary.average)
                        .frame(height: 96)
                    if !summary.comparisons.isEmpty {
                        comparisons
                    }
                    footnote
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stress-trend")
        .biologyCardReveal()
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("Last \(summary.days.count) days")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
            Text(verbatim: "\(summary.average)")
                .font(AppFont.scaled(24, weight: .light))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
            Text("Mostly \(StressDaySection.name(StressEngine.Zone.of(level: summary.average)))")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var comparisons: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("What lines up with your stress")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
            ForEach(summary.comparisons, id: \.factor) { comparison in
                Text(Self.line(comparison))
                    .font(AppFont.scaled(13))
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func line(_ comparison: StressTrendEngine.Comparison) -> LocalizedStringKey {
        switch comparison.factor {
        case .work: "Workdays \(comparison.with), days off \(comparison.without)"
        case .sleep: "After 7 h sleep or more \(comparison.with), after shorter nights \(comparison.without)"
        case .training: "Training days \(comparison.with), rest days \(comparison.without)"
        }
    }

    private var footnote: some View {
        Text("Average stress from 0 to 100 against your own normal. Patterns in your data, not causes.")
            .font(AppFont.scaled(11))
            .foregroundStyle(AppColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Loading

    static func load(workSchedule: WorkSchedule?, now: Date = .now) async -> StressTrendEngine.Summary? {
        var (days, marks) = await StressService.shared.history(now: now)
        if let workSchedule {
            let calendar = Calendar.current
            marks.workdays = Set(days.map(\.date).filter {
                WorkLearningEngine.isWorkday($0, schedule: workSchedule, calendar: calendar)
            })
        }
        return StressTrendEngine.summary(days, marks: marks)
    }

    /// A fortnight that runs higher on workdays, so the screenshot shows a
    /// comparison line.
    static var demoSummary: StressTrendEngine.Summary? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let levels = [38, 52, 47, 31, 29, 55, 49, 44, 58, 33, 28, 50, 46, 41,
                      36, 54, 48, 30, 27, 57, 45, 43, 51, 34, 30, 49, 53, 39]
        var marks = StressTrendEngine.Marks()
        let days = levels.enumerated().compactMap { index, level -> StressTrendEngine.DaySummary? in
            guard let date = calendar.date(byAdding: .day, value: index - levels.count, to: today) else { return nil }
            if level >= 44 { marks.workdays.insert(date) }
            return StressTrendEngine.DaySummary(date: date, average: level, highMinutes: level >= 55 ? 40 : 0)
        }
        return StressTrendEngine.summary(days, marks: marks)
    }
}

/// One slim bar per day with the period's average as a dashed line.
/// Yesterday is the accent, earlier days a quiet ink.
private struct StressDayBars: View {
    let days: [StressTrendEngine.DaySummary]
    let average: Int

    private static let barWidth: CGFloat = 8

    var body: some View {
        VStack(spacing: Spacing.xs) {
            GeometryReader { proxy in
                let height = proxy.size.height
                ZStack(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: Spacing.xs) {
                        ForEach(days, id: \.date) { day in
                            Capsule()
                                .fill(day.date == days.last?.date ? AppColor.accentPrimary : AppColor.chartHistory)
                                .frame(width: Self.barWidth, height: max(Self.barWidth, height * Double(day.average) / 100))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    Path { path in
                        path.move(to: .zero)
                        path.addLine(to: CGPoint(x: proxy.size.width, y: 0))
                    }
                    .stroke(AppColor.textSecondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(height: 1)
                    .offset(y: -height * Double(average) / 100)
                }
                // Fill the reader so bars stand on its bottom edge.
                .frame(width: proxy.size.width, height: height, alignment: .bottom)
            }
            HStack {
                if let first = days.first {
                    Text(first.date.formatted(.dateTime.day().month(.abbreviated)))
                }
                Spacer()
                if let last = days.last {
                    Text(last.date.formatted(.dateTime.day().month(.abbreviated)))
                }
            }
            .font(AppFont.scaled(11))
            .foregroundStyle(AppColor.textSecondary)
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Stress by day"))
        .accessibilityValue(Text(days.map {
            "\($0.date.formatted(.dateTime.day().month(.wide))) \($0.average)"
        }.joined(separator: ", ")))
    }
}
