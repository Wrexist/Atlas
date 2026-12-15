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
                VStack(alignment: .leading, spacing: Spacing.md) {
                    headline
                    StressDayBars(days: summary.days, average: summary.average)
                        .frame(height: 72)
                    if !summary.comparisons.isEmpty {
                        comparisons
                    }
                    if let calibration = summary.calibration {
                        Label {
                            Self.calibrationText(calibration)
                                .font(AppFont.scaled(13))
                                .foregroundStyle(AppColor.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "person.fill.checkmark")
                                .font(AppFont.scaled(13))
                                .foregroundStyle(AppColor.textSecondary)
                                .accessibilityHidden(true)
                        }
                        .accessibilityElement(children: .combine)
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
            Self.mostly(StressEngine.Zone.of(level: summary.average))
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

    /// "Mostly calm": the zone in sentence case, not as a title.
    static func mostly(_ zone: StressEngine.Zone) -> Text {
        switch zone {
        case .rest: Text("Mostly at rest")
        case .calm: Text("Mostly calm")
        case .raised: Text("Mostly raised")
        case .high: Text("Mostly high")
        }
    }

    /// One sentence per comparison: how far apart, which way.
    static func line(_ comparison: StressTrendEngine.Comparison) -> LocalizedStringKey {
        let gap = abs(comparison.with - comparison.without)
        let higher = comparison.with > comparison.without
        switch comparison.factor {
        case .work:
            return higher ? "Workdays run about \(gap) higher than days off" : "Workdays run about \(gap) lower than days off"
        case .sleep:
            return higher ? "After 7 h sleep or more, stress runs about \(gap) higher than after shorter nights" : "After 7 h sleep or more, stress runs about \(gap) lower than after shorter nights"
        case .training:
            return higher ? "Training days run about \(gap) higher than rest days" : "Training days run about \(gap) lower than rest days"
        }
    }

    /// How far the estimate follows the moods you log.
    static func calibrationText(_ result: StressCalibrationEngine.Result) -> Text {
        switch result {
        case .learning(let pairs):
            Text("Checking it against your moods: \(pairs) of \(StressCalibrationEngine.minPairs) days with both so far")
        case .agrees(let pairs):
            Text("Follows how you feel: over \(pairs) days, stress ran higher on the days you logged a lower mood")
        case .unclear(let pairs):
            Text("Over \(pairs) days it doesn't clearly follow the moods you log. Read it as one signal among others.")
        }
    }

    private var footnote: some View {
        Text("Average stress from 0 to 100 against your own normal. Patterns in your data, not causes.")
            .font(AppFont.scaled(11))
            .foregroundStyle(AppColor.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Loading

    static func load(
        workSchedule: WorkSchedule?,
        checkIns: [OutcomeEntry],
        moods: [HealthMood],
        now: Date = .now
    ) async -> StressTrendEngine.Summary? {
        var (days, marks) = await StressService.shared.history(now: now)
        let calendar = Calendar.current
        if let workSchedule {
            marks.workdays = Set(days.map(\.date).filter {
                WorkLearningEngine.isWorkday($0, schedule: workSchedule, calendar: calendar)
            })
        }
        var summary = StressTrendEngine.summary(days, marks: marks)
        summary?.calibration = StressCalibrationEngine.check(
            days: days,
            felt: StressCalibrationEngine.feltByDay(checkIns: checkIns, moods: moods, calendar: calendar),
            calendar: calendar
        )
        return summary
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
        var summary = StressTrendEngine.summary(days, marks: marks)
        summary?.calibration = .agrees(pairs: 18)
        return summary
    }
}

/// One slim bar per day with the period's average as a dashed line,
/// scaled to the data so the bars fill the card. Accent only for a day
/// with a real stretch of High; every other day is a quiet ink.
private struct StressDayBars: View {
    let days: [StressTrendEngine.DaySummary]
    let average: Int

    private static let barWidth: CGFloat = 8
    /// High minutes that earn a day the accent.
    private static let highMinutesForAccent = 30

    /// The top of the scale: just above the tallest day, never past 100.
    private var top: Double {
        Double(min(100, (days.map(\.average).max() ?? average) + 10))
    }

    var body: some View {
        VStack(spacing: Spacing.xs) {
            GeometryReader { proxy in
                let height = proxy.size.height
                ZStack(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: Spacing.xs) {
                        ForEach(days, id: \.date) { day in
                            Capsule()
                                .fill(day.highMinutes >= Self.highMinutesForAccent ? AppColor.accentPrimary : AppColor.chartHistory)
                                .frame(width: Self.barWidth, height: max(Self.barWidth, height * Double(day.average) / top))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    Path { path in
                        path.move(to: .zero)
                        path.addLine(to: CGPoint(x: proxy.size.width, y: 0))
                    }
                    .stroke(AppColor.textSecondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(height: 1)
                    .overlay(alignment: .bottomTrailing) {
                        Text("Avg \(average)")
                            .font(AppFont.scaled(11))
                            .foregroundStyle(AppColor.textTertiary)
                            .monospacedDigit()
                            .fixedSize()
                            .padding(.bottom, Spacing.xxs)
                    }
                    .offset(y: -height * Double(average) / top)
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
