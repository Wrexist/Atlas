import Charts
import SwiftUI

/// One row on the exercise page, "142 kg e1RM · +6 kg since day 1",
/// that opens the lift's curve. Shown from the third workout.
struct StrengthCurveCard: View {
    let curve: StrengthCurveEngine.Curve
    let unit: MeasurementUnit
    @State private var showCurve = false

    var body: some View {
        Button {
            Haptics.selection()
            showCurve = true
        } label: {
            GlassCard {
                HStack(spacing: Spacing.md) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(AppFont.scaled(16, weight: .semibold))
                        .foregroundStyle(AppColor.accentPrimary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(StrengthCurveText.value(curve.latest.value, metric: curve.metric, unit: unit))
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        Text(StrengthCurveText.change(curve, unit: unit))
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    Spacer(minLength: Spacing.xs)
                    Image(systemName: "chevron.right")
                        .font(AppFont.scaled(13, weight: .semibold))
                        .foregroundStyle(AppColor.textTertiary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.cardPress)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the curve")
        .accessibilityIdentifier("strength-curve-row")
        .sheet(isPresented: $showCurve) {
            StrengthCurveSheet(curve: curve, unit: unit)
        }
    }
}

/// The lift's best per workout, with day 1's line to measure against.
struct StrengthCurveSheet: View {
    let curve: StrengthCurveEngine.Curve
    let unit: MeasurementUnit

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(StrengthCurveText.value(curve.latest.value, metric: curve.metric, unit: unit))
                    .font(AppFont.title3)
                    .foregroundStyle(AppColor.textPrimary)
                Text(StrengthCurveText.change(curve, unit: unit))
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
            }
            Chart {
                RuleMark(y: .value(baselineLabel, display(curve.baseline.value)))
                    .foregroundStyle(AppColor.textTertiary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .accessibilityLabel(Text(baselineLabel))
                    .accessibilityValue(Text(valueText(curve.baseline.value)))
                ForEach(curve.points) { point in
                    // The points carry the values; the line repeats them.
                    LineMark(x: .value("Date", point.date), y: .value("Best", display(point.value)))
                        .foregroundStyle(AppColor.accentPrimary)
                        .interpolationMethod(.monotone)
                        .accessibilityHidden(true)
                    PointMark(x: .value("Date", point.date), y: .value("Best", display(point.value)))
                        .foregroundStyle(AppColor.accentPrimary)
                        .symbolSize(24)
                        .accessibilityLabel(Text(point.date, format: .dateTime.day().month().year()))
                        .accessibilityValue(Text(valueText(point.value)))
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .frame(height: 220)
            .accessibilityLabel(Text(StrengthCurveText.change(curve, unit: unit)))
            Text(footnote)
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Spacing.screenPadding)
        .padding(.top, Spacing.xxl)
        .padding(.bottom, Spacing.lg)
        .liquidGlassPresentation(detents: [.medium, .large])
    }

    private var footnote: LocalizedStringKey {
        switch curve.metric {
        case .oneRepMax: "Best estimated one-rep max per workout, from sets of up to 12 reps. The dashed line is where you started."
        case .reps: "Most reps in one set per workout. The dashed line is where you started."
        }
    }

    private var baselineLabel: LocalizedStringKey {
        curve.fromDayOne ? "Day 1" : "First workout"
    }

    /// The best as VoiceOver reads it, with its unit: "142 kg e1RM".
    private func valueText(_ value: Double) -> String {
        StrengthCurveText.value(value, metric: curve.metric, unit: unit)
    }

    /// Kilograms in the lifter's unit; reps as they are.
    private func display(_ value: Double) -> Double {
        curve.metric == .oneRepMax ? unit.weightForDisplay(value) : value
    }
}

enum StrengthCurveText {
    static func value(_ value: Double, metric: StrengthCurveEngine.Metric, unit: MeasurementUnit) -> String {
        switch metric {
        case .oneRepMax:
            let weight = unit.weightLabel(value)
            return String(localized: "\(weight) e1RM", comment: "Exercise page: estimated one-rep max, e.g. 142 kg e1RM")
        case .reps:
            return String(localized: "\(Int(value)) reps", comment: "Exercise page: most reps in one set")
        }
    }

    static func change(_ curve: StrengthCurveEngine.Curve, unit: MeasurementUnit) -> String {
        guard let change = curve.change else {
            return curve.fromDayOne
                ? String(localized: "Day 1's best. The next workout shows the change.", comment: "Exercise page when only day 1's workout counts")
                : String(localized: "Your first workout's best.", comment: "Exercise page when the latest workout is the first one")
        }
        let amount = curve.metric == .oneRepMax ? unit.weightLabel(abs(change)) : "\(Int(abs(change)))"
        let sign = amount == (curve.metric == .oneRepMax ? unit.weightLabel(0) : "0") ? "±" : (change < 0 ? "−" : "+")
        return curve.fromDayOne
            ? String(localized: "\(sign)\(amount) since day 1", comment: "Strength change since the training period's first day, e.g. +6 kg since day 1")
            : String(localized: "\(sign)\(amount) since your first workout", comment: "Strength change since the first logged workout of this lift")
    }
}
