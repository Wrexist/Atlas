import Charts
import SwiftUI

/// A goal ladder's best working set per session over the last weeks:
/// seconds on a hold, reps on a rep step. A dashed line marks each session
/// that moved to a new step, where the values start again lower.
struct SkillCurveChart: View {
    let ladder: CalisthenicsLadder
    let points: [SkillLadderEngine.Point]

    private static let height: CGFloat = 120

    var body: some View {
        if let first = points.first, let latest = points.last, points.count >= 2 {
            chart
                .frame(height: Self.height)
                .accessibilityLabel(Text(summary(first: first, latest: latest)))
        } else {
            Text("Your curve starts after two sessions.")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var chart: some View {
        Chart {
            ForEach(Array(points.enumerated()), id: \.offset) { offset, point in
                if offset > 0, point.stepIndex != points[offset - 1].stepIndex {
                    RuleMark(x: .value("Date", point.date))
                        .foregroundStyle(AppColor.textTertiary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .annotation(position: .top, alignment: .leading) {
                            Text("Step \(point.stepIndex + 1)")
                                .font(AppFont.caption2)
                                .foregroundStyle(AppColor.textSecondary)
                        }
                        .accessibilityHidden(true)
                }
                // The points carry the values; the line repeats them.
                LineMark(x: .value("Date", point.date), y: .value("Best", point.best))
                    .foregroundStyle(AppColor.accentPrimary)
                    .accessibilityHidden(true)
                PointMark(x: .value("Date", point.date), y: .value("Best", point.best))
                    .foregroundStyle(AppColor.accentPrimary)
                    .symbolSize(24)
                    .accessibilityLabel(Text(point.date, format: .dateTime.day().month()))
                    .accessibilityValue(Text(value(point)))
            }
        }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
    }

    private func value(_ point: SkillLadderEngine.Point) -> String {
        let step = ladder.steps[min(max(point.stepIndex, 0), ladder.steps.count - 1)]
        return CalisthenicsCopy.value(point.best, metric: step.metric)
    }

    private func summary(first: SkillLadderEngine.Point, latest: SkillLadderEngine.Point) -> String {
        String(localized: "Best set: first \(value(first)), latest \(value(latest)), over \(points.count) sessions.")
    }
}
