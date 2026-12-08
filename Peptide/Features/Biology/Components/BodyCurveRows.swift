import SwiftUI

/// One line per body measurement with at least three days of readings,
/// under the Biomarkers tiles: "Waist 84.0 cm, −3.0 cm since day 1".
/// Tapping opens the measurement's curve. Hiding the measurement's tile
/// in Edit hides its line too.
struct BodyCurveRows: View {
    let curves: [BodyCurveEngine.Curve]
    let unit: MeasurementUnit

    @State private var selected: BodyCurveEngine.Curve?

    var body: some View {
        VStack(spacing: Spacing.sm) {
            ForEach(curves) { curve in
                row(curve)
            }
        }
        .sheet(item: $selected) { curve in
            BodyCurveSheet(curve: curve, unit: unit)
        }
    }

    private func row(_ curve: BodyCurveEngine.Curve) -> some View {
        Button {
            Haptics.impact(.light)
            selected = curve
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: curve.biomarker.icon)
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
                    .accessibilityHidden(true)
                Text(Self.summary(curve, unit: unit))
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                    .monospacedDigit()
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget, alignment: .leading)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
            .contentShape(Rectangle())
        }
        .buttonStyle(.cardPress)
        .accessibilityHint(Text("Shows the curve"))
    }

    /// "Waist 84.0 cm, −3.0 cm since day 1", or "since first measurement"
    /// without a day 1 reading.
    static func summary(_ curve: BodyCurveEngine.Curve, unit: MeasurementUnit) -> String {
        let name = curve.biomarker.displayName
        let latest = label(curve.latest.value, for: curve.biomarker, unit: unit)
        let change = signedLabel(curve.change, for: curve.biomarker, unit: unit)
        switch curve.baseline {
        case .dayOne:
            return String(localized: "\(name) \(latest), \(change) since day 1", comment: "Biology line: a body measurement's latest value and its change since the training period's day 1, e.g. Waist 84.0 cm, −3.0 cm since day 1")
        case .firstReading:
            return String(localized: "\(name) \(latest), \(change) since first measurement", comment: "Biology line: a body measurement's latest value and its change since the first reading, e.g. Waist 84.0 cm, −3.0 cm since first measurement")
        }
    }

    /// A display-unit value with its unit, e.g. "84.0 cm".
    static func label(_ value: Double, for biomarker: Biomarker, unit: MeasurementUnit) -> String {
        BiomarkerSeriesService.formatValue(value, for: biomarker)
            + (biomarker.displayUnit(for: unit).map { " \($0)" } ?? "")
    }

    /// Signed after rounding, so a change too small to show reads ±0.
    private static func signedLabel(_ change: Double, for biomarker: Biomarker, unit: MeasurementUnit) -> String {
        let amount = BiomarkerSeriesService.formatValue(abs(change), for: biomarker)
        let sign = amount == BiomarkerSeriesService.formatValue(0, for: biomarker) ? "±" : (change < 0 ? "−" : "+")
        return sign + label(abs(change), for: biomarker, unit: unit)
    }
}
