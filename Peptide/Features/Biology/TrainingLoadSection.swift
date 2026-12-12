import SwiftUI

/// "Training load" on the Biology tab: each week's minutes × effort from
/// the workouts in Apple Health, as bars against the user's usual week.
/// Information, not a prescription. The parent shows it only once
/// `load()` finds a workout in the window.
struct TrainingLoadSection: View {
    let summary: TrainingLoadEngine.Summary

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HomeSectionHeader(title: "Training load", subtitle: "Apple Health workouts, by week", marked: true)
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    headline
                    LoadBars(weeks: summary.weeks, usual: summary.usual)
                        .frame(height: 96)
                    footnote
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("training-load")
        .biologyCardReveal()
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("This week so far")
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
            Text(verbatim: Self.loadText(summary.thisWeek?.load ?? 0))
                .font(AppFont.scaled(24, weight: .light))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
            Text(verdict)
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var verdict: LocalizedStringKey {
        switch summary.trend {
        case .higher: return "Higher than your usual week"
        case .lower: return "Last week was lighter than usual"
        case .steady: return "In line with your usual week"
        case .learning: return "Learning your usual week"
        }
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("Minutes × effort (1–10) from your workouts")
            if summary.noRatedEfforts {
                Text("No effort ratings yet, so each workout counts as a moderate 5")
            } else if summary.estimatedEfforts > 0 {
                Text("\(summary.estimatedEfforts) without an effort rating used your average")
            }
        }
        .font(AppFont.scaled(11))
        .foregroundStyle(AppColor.textTertiary)
    }

    // MARK: - Loading

    static func load(now: Date = .now) async -> TrainingLoadEngine.Summary? {
        let calendar = Calendar.current
        guard let start = TrainingLoadEngine.windowStart(now: now, calendar: calendar) else { return nil }
        let workouts = await HealthKitService.shared.trainingLoadWorkouts(since: start)
        return TrainingLoadEngine.summary(workouts: workouts, now: now, calendar: calendar)
    }

    /// Nine weeks of a few sessions each, one without an effort rating,
    /// and this week's first two sessions already in.
    static var demoSummary: TrainingLoadEngine.Summary? {
        let calendar = Calendar.current
        let now = Date.now
        guard let start = TrainingLoadEngine.windowStart(now: now, calendar: calendar) else { return nil }
        // (week, day in week, minutes, effort); this week's sessions fall on its first day.
        let sessions: [(Int, Int, Double, Double?)] = [
            (0, 0, 45, 6), (0, 2, 60, 5), (0, 4, 35, 7),
            (1, 1, 50, 6), (1, 3, 40, 4),
            (2, 0, 55, 7), (2, 2, 45, 6), (2, 5, 90, 5),
            (3, 1, 30, 5), (3, 4, 60, 7),
            (4, 0, 50, 6), (4, 2, 45, nil), (4, 4, 70, 5),
            (5, 1, 40, 6), (5, 3, 55, 7),
            (6, 0, 60, 6), (6, 2, 45, 5), (6, 5, 80, 6),
            (7, 1, 50, 7), (7, 3, 40, 5), (7, 5, 60, 6),
            (8, 0, 75, 8), (8, 0, 45, 7),
        ]
        let workouts = sessions.compactMap { week, day, minutes, effort -> TrainingLoadEngine.Workout? in
            guard let weekStart = calendar.date(byAdding: .weekOfYear, value: week, to: start),
                  let date = calendar.date(byAdding: DateComponents(day: day, hour: 7), to: weekStart) else { return nil }
            // Early on this week's first day, its sessions land at "now".
            return TrainingLoadEngine.Workout(start: min(date, now), minutes: minutes, effort: effort)
        }
        return TrainingLoadEngine.summary(workouts: workouts, now: now, calendar: calendar)
    }

    fileprivate static func loadText(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }
}

/// One slim bar per week with the usual week as a dashed line. The
/// current week is the accent, history a quiet ink.
private struct LoadBars: View {
    let weeks: [TrainingLoadEngine.Week]
    let usual: Double?

    /// Slim bars, like Movement's: wide capsules read as blobs.
    private static let barWidth: CGFloat = 12

    var body: some View {
        let ceiling = max(1, (usual ?? 0) * 1.25, weeks.map(\.load).max() ?? 0)
        VStack(spacing: Spacing.xs) {
            GeometryReader { proxy in
                let height = proxy.size.height
                ZStack(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: Spacing.sm) {
                        ForEach(weeks, id: \.start) { week in
                            Capsule()
                                .fill(isCurrent(week) ? AppColor.accentPrimary : AppColor.chartHistory)
                                .frame(width: Self.barWidth, height: max(Self.barWidth, height * week.load / ceiling))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    if let usual {
                        Path { path in
                            path.move(to: .zero)
                            path.addLine(to: CGPoint(x: proxy.size.width, y: 0))
                        }
                        .stroke(AppColor.textSecondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(height: 1)
                        .offset(y: -height * usual / ceiling)
                    }
                }
            }
            HStack(spacing: Spacing.sm) {
                ForEach(Array(weeks.enumerated()), id: \.element.start) { index, week in
                    let current = isCurrent(week)
                    // Every other week, counted back from this one, so the labels never touch.
                    // The label hangs in an overlay: a label is wider than its bar's
                    // column, and as content it would push the whole page past the
                    // screen edges.
                    Text(verbatim: "0")
                        .font(AppFont.scaled(11))
                        .hidden()
                        .frame(maxWidth: .infinity)
                        .overlay {
                            if (weeks.count - 1 - index).isMultiple(of: 2) {
                                Text(week.start.formatted(.dateTime.day().month(.abbreviated)))
                                    .font(AppFont.scaled(11, weight: current ? .semibold : .regular))
                                    .foregroundStyle(current ? AppColor.textPrimary : AppColor.textSecondary)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                        }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Training load by week"))
        .accessibilityValue(Text(weeks.map {
            "\($0.start.formatted(.dateTime.day().month(.wide))) \(TrainingLoadSection.loadText($0.load))"
        }.joined(separator: ", ")))
    }

    private func isCurrent(_ week: TrainingLoadEngine.Week) -> Bool {
        week.start == weeks.last?.start
    }
}
