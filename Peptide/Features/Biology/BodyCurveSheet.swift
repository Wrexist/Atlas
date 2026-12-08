import SwiftUI
import Charts

/// A body measurement over time: one dot per day with a reading, and a
/// straight trend line that stops at the last one. Day 1 is marked when
/// the readings reach it.
struct BodyCurveSheet: View {
    let curve: BodyCurveEngine.Curve
    let unit: MeasurementUnit

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text(BodyCurveRows.summary(curve, unit: unit))
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    chart
                    caption
                }
                .padding(Spacing.screenPadding)
            }
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle(curve.biomarker.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .liquidGlassPresentation(detents: [.medium, .large])
    }

    private var yDomain: ClosedRange<Double> {
        let values = (curve.points + curve.trend).map(\.value)
        return ChartYDomain.padded(values, minimumPadding: curve.biomarker.chartMinimumPadding) ?? 0...1
    }

    private var chart: some View {
        Chart {
            ForEach(curve.points, id: \.date) { point in
                readingMark(point)
            }
            ForEach(curve.trend, id: \.date) { point in
                trendMark(point)
            }
            if let dayOne = curve.dayOne {
                dayOneMark(dayOne)
            }
        }
        .chartYScale(domain: yDomain)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    .foregroundStyle(AppColor.textTertiary)
                AxisGridLine().foregroundStyle(AppColor.glassBorder)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisValueLabel()
                    .foregroundStyle(AppColor.textTertiary)
                AxisGridLine().foregroundStyle(AppColor.glassBorder)
            }
        }
        .frame(height: 200)
        .padding(Spacing.md)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    private func readingMark(_ point: BodyCurveEngine.Point) -> some ChartContent {
        PointMark(
            x: .value("Date", point.date),
            y: .value(curve.biomarker.displayName, point.value)
        )
        .symbolSize(40)
        .foregroundStyle(AppColor.accentPrimary)
        .accessibilityLabel(point.date.formatted(date: .abbreviated, time: .omitted))
        .accessibilityValue(BodyCurveRows.label(point.value, for: curve.biomarker, unit: unit))
    }

    private func trendMark(_ point: BodyCurveEngine.Point) -> some ChartContent {
        LineMark(
            x: .value("Date", point.date),
            y: .value(curve.biomarker.displayName, point.value),
            series: .value("Trend", "trend")
        )
        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
        .foregroundStyle(AppColor.accentPrimary.opacity(0.45))
        .accessibilityHidden(true)
    }

    private func dayOneMark(_ dayOne: Date) -> some ChartContent {
        RuleMark(x: .value("Day 1", dayOne, unit: .day))
            .foregroundStyle(AppColor.textSecondary)
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .annotation(position: .top, alignment: .leading, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                Text("Day 1")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
            }
            .accessibilityLabel(Text("Day 1"))
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("^[\(curve.points.count) day](inflect: true) with a reading")
                .monospacedDigit()
            Text("Dots are your readings, the last one each day. The line is a straight fit through them and stops at the last reading.")
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(AppFont.caption2)
        .foregroundStyle(AppColor.textSecondary)
    }
}
