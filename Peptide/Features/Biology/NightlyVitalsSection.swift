import SwiftUI

/// "Last night" on the Biology tab: Apple Watch's overnight vitals, each
/// on a bar that shows the user's own normal range and where last night
/// landed. One plain sentence on top says whether anything stood out, so
/// a calm morning reads in a glance and a rough one says what moved.
/// The parent shows it only once `load()` finds a night with a reading.
struct NightlyVitalsSection: View {
    let summary: NightlyVitalsEngine.Summary
    var unit: MeasurementUnit = .metric

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HomeSectionHeader(
                title: summary.isLastNight ? "Last night" : "Overnight vitals",
                subtitle: summary.isLastNight
                    ? "Apple Watch vitals against your normal"
                    : "The night before, against your normal",
                marked: true
            )
            GlassCard {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    verdict
                    VStack(spacing: Spacing.lg) {
                        ForEach(Array(summary.vitals.enumerated()), id: \.element.metric) { index, vital in
                            VitalRow(vital: vital, unit: unit, order: index)
                        }
                    }
                    footnote
                        .font(AppFont.scaled(11))
                        .foregroundStyle(AppColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("nightly-vitals")
        }
        .biologyCardReveal()
    }

    /// Says how many nights the normal is built from until there are four
    /// weeks of them: a week of nights is a thin baseline.
    private var footnote: Text {
        let nights = summary.baselineNights
        if nights == 0 {
            return Text("Not a diagnosis: if a value stays outside your normal, talk to a doctor.")
        }
        return nights < NightlyVitalsEngine.baselineWindowNights
            ? Text("Compared with your last \(nights) nights. Not a diagnosis: if a value stays outside your normal, talk to a doctor.")
            : Text("Compared with your last four weeks. Not a diagnosis: if a value stays outside your normal, talk to a doctor.")
    }

    // MARK: - Verdict

    /// The body with its glows beside the one-line verdict; stacked at
    /// accessibility sizes, where the text needs the full width.
    private var verdict: some View {
        let outOfRange = summary.outOfRange
        let text = VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(verdictTitle(outOfRange))
                .font(AppFont.scaled(20, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(verdictDetail(outOfRange))
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    VitalsBodyFigure(summary: summary)
                        .frame(height: 200)
                        .frame(maxWidth: .infinity)
                    text
                }
            } else {
                HStack(alignment: .center, spacing: Spacing.lg) {
                    VitalsBodyFigure(summary: summary)
                        .frame(width: 128)
                    text
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func verdictTitle(_ outOfRange: [NightlyVitalsEngine.Vital]) -> LocalizedStringKey {
        if summary.isCalibrating { return "Learning your normal" }
        switch outOfRange.count {
        case 0 where summary.stillCalibrating > 0: return "None outside your normal"
        case 0: return "All within your normal"
        case 1: return "One vital outside your normal"
        default: return "\(outOfRange.count) vitals outside your normal"
        }
    }

    private func verdictDetail(_ outOfRange: [NightlyVitalsEngine.Vital]) -> LocalizedStringKey {
        if summary.isCalibrating {
            let nights = summary.vitals.map { vital -> Int in
                if case .calibrating(let count) = vital.status { count } else { 0 }
            }.max() ?? 0
            return "Each night is compared with your own. \(nights) of \(NightlyVitalsEngine.minBaselineNights) nights so far."
        }
        guard let first = outOfRange.first else {
            let learning = summary.stillCalibrating
            return learning > 0
                ? "The vitals with enough nights sat inside their usual range. \(learning) still learning your normal."
                : "Every vital Apple Watch measured sat inside its usual range."
        }
        if outOfRange.count == 1 {
            return first.status == .high
                ? "\(first.metric.name) was higher than usual. One on its own is often just noise."
                : "\(first.metric.name) was lower than usual. One on its own is often just noise."
        }
        return "Several at once can mean a cold coming on, alcohol, a hard late session or a short night. Go easier today if you feel off."
    }

    // MARK: - Demo

    /// A calm night with breathing rate a touch high, for the screenshot demo.
    static let demoSummary = NightlyVitalsEngine.Summary(
        night: .now,
        isLastNight: true,
        vitals: [
            .init(metric: .restingHeartRate, value: 52, range: 48...56, median: 52, status: .typical),
            .init(metric: .hrv, value: 61, range: 46...74, median: 60, status: .typical),
            .init(metric: .respiratoryRate, value: 15.9, range: 13.1...15.3, median: 14.2, status: .high),
            .init(metric: .oxygenSaturation, value: 96, range: 94...99, median: 96.5, status: .typical),
            .init(metric: .wristTemperature, value: 35.4, range: 34.7...35.7, median: 35.2, status: .typical),
            .init(metric: .breathingDisturbances, value: 4.2, range: 0...7.6, median: 4.6, status: .typical),
        ]
    )
}

// MARK: - Row

/// One vital: its name and value on top, and under them a bar with the
/// user's normal range as a soft band and last night as a dot.
private struct VitalRow: View {
    let vital: NightlyVitalsEngine.Vital
    let unit: MeasurementUnit
    /// Rows land one beat apart, and each dot settles on its value.
    let order: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false

    private var isOutlier: Bool { vital.status.isOutOfRange }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                // Only the vital outside its normal gets a quiet frame and
                // an outlined dot, so the row that matters is easy to find
                // without a colour grading it.
                Image(systemName: vital.metric.symbol)
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    // Wrap rather than truncate beside the value, which
                    // keeps its width at large text sizes.
                    Text(vital.metric.name)
                        .font(AppFont.scaled(16, weight: .medium))
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(rangeText)
                        .font(AppFont.scaled(13))
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Spacing.sm)
                Text(VitalFormat.value(vital, unit: unit))
                    .font(AppFont.scaled(16, weight: isOutlier ? .bold : .semibold))
                    .foregroundStyle(AppColor.textPrimary)
                    .monospacedDigit()
            }
            VitalRangeBar(vital: vital, settled: settled || reduceMotion)
                .frame(height: 12)
                .accessibilityHidden(true)
        }
        // The outlier's wash reaches past the row's edges, so its text
        // stays on the card's column with the rows around it.
        .background {
            if isOutlier {
                RoundedRectangle(cornerRadius: Spacing.md, style: .continuous)
                    .fill(AppColor.textSecondary.opacity(0.12))
                    .overlay {
                        RoundedRectangle(cornerRadius: Spacing.md, style: .continuous)
                            .strokeBorder(AppColor.textSecondary.opacity(0.45), lineWidth: 1)
                    }
                    .padding(-Spacing.sm)
            }
        }
        .opacity(settled || reduceMotion ? 1 : 0)
        .offset(y: settled || reduceMotion ? 0 : Spacing.sm)
        .animation(
            AppAnimation.motionAware(AppAnimation.staggered(index: order), reduceMotion: reduceMotion),
            value: settled
        )
        .onAppear { settled = true }
        .accessibilityElement(children: .combine)
        .accessibilityValue(outlierDescription)
    }

    private var outlierDescription: Text {
        switch vital.status {
        case .high: Text("Above your normal")
        case .low: Text("Below your normal")
        case .typical, .calibrating: Text("")
        }
    }

    private var rangeText: String {
        switch vital.status {
        case .calibrating:
            String(localized: "Learning your normal")
        case .typical, .high, .low:
            vital.range.map { String(localized: "Your normal \(VitalFormat.range($0, of: vital, unit: unit))") } ?? ""
        }
    }
}

/// The track, the normal band and the dot. The band takes the middle
/// half of the track so a value just outside it still has room to show.
private struct VitalRangeBar: View {
    let vital: NightlyVitalsEngine.Vital
    /// False until the row lands: the dot starts mid-band and slides to
    /// last night's value.
    let settled: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppColor.track)
                    .frame(height: height * 0.5)
                if let band = bandFraction {
                    Capsule()
                        .fill(AppColor.textSecondary.opacity(0.6))
                        .frame(width: width * (band.upperBound - band.lowerBound), height: height * 0.5)
                        .offset(x: width * band.lowerBound)
                }
                dot
                    .frame(width: height, height: height)
                    .offset(x: (width - height) * (settled ? dotFraction : 0.5))
            }
            .frame(height: height)
        }
    }

    /// Filled inside the normal range, outlined outside it: the same
    /// filled-versus-outlined pair as the fat balance, in one grey.
    @ViewBuilder private var dot: some View {
        if vital.status.isOutOfRange {
            Circle()
                .fill(AppColor.surfaceElevated)
                .overlay(Circle().strokeBorder(AppColor.textPrimary, lineWidth: 2))
        } else {
            Circle()
                .fill(dotColor)
                // A ring in the card's colour parts the dot from the band it
                // sits on.
                .overlay(Circle().strokeBorder(AppColor.surfaceElevated, lineWidth: 2))
        }
    }

    private var dotColor: Color {
        switch vital.status {
        case .calibrating: AppColor.textTertiary
        case .typical, .high, .low: AppColor.textPrimary
        }
    }

    /// The range shown is the normal band widened by its own half-width
    /// on each side, so the band always fills the middle half.
    private var domain: ClosedRange<Double>? {
        guard let range = vital.range else { return nil }
        let half = (range.upperBound - range.lowerBound) / 2
        return (range.lowerBound - half)...(range.upperBound + half)
    }

    private var bandFraction: ClosedRange<Double>? {
        guard let range = vital.range, let domain else { return nil }
        return fraction(range.lowerBound, in: domain)...fraction(range.upperBound, in: domain)
    }

    private var dotFraction: Double {
        guard let domain else { return 0.5 }
        return fraction(vital.value, in: domain)
    }

    private func fraction(_ value: Double, in domain: ClosedRange<Double>) -> Double {
        let span = domain.upperBound - domain.lowerBound
        guard span > 0 else { return 0.5 }
        return min(1, max(0, (value - domain.lowerBound) / span))
    }
}

// MARK: - Formatting

enum VitalFormat {
    static func value(_ vital: NightlyVitalsEngine.Vital, unit: MeasurementUnit) -> String {
        switch vital.metric {
        case .wristTemperature:
            // Only the shift means anything; an absolute wrist reading
            // differs from person to person.
            guard let median = vital.median else { return temperature(vital.value, unit: unit) }
            return signedDelta(vital.value - median, unit: unit)
        case .oxygenSaturation:
            return percent(vital.value)
        default:
            return number(vital.value, of: vital.metric) + " " + vital.metric.unitLabel
        }
    }

    static func range(_ range: ClosedRange<Double>, of vital: NightlyVitalsEngine.Vital, unit: MeasurementUnit) -> String {
        if vital.metric == .wristTemperature, let median = vital.median {
            let rounded = NightlyVitalsEngine.roundedTemperatureDelta(range.upperBound - median)
            let half = NightlyVitalsEngine.displayDelta(rounded, unit: unit)
            return "±" + half.formatted(.number.precision(.fractionLength(1))) + (unit == .imperial ? " °F" : " °C")
        }
        let lower = max(0, range.lowerBound)
        if vital.metric == .oxygenSaturation {
            return percent(lower) + "–" + percent(min(100, range.upperBound))
        }
        return number(lower, of: vital.metric) + "–" + number(range.upperBound, of: vital.metric) + " " + vital.metric.unitLabel
    }

    /// The locale places the sign: "96%" in English, "96 %" in Swedish.
    private static func percent(_ value: Double) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    private static func number(_ value: Double, of metric: NightlyVitalsEngine.Metric) -> String {
        value.formatted(.number.precision(.fractionLength(metric.displayDigits)))
    }

    private static func signedDelta(_ celsius: Double, unit: MeasurementUnit) -> String {
        let delta = NightlyVitalsEngine.displayDelta(NightlyVitalsEngine.roundedTemperatureDelta(celsius), unit: unit)
        return delta.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
            + (unit == .imperial ? " °F" : " °C")
    }

    private static func temperature(_ celsius: Double, unit: MeasurementUnit) -> String {
        let value = unit == .imperial ? celsius * 9 / 5 + 32 : celsius
        return value.formatted(.number.precision(.fractionLength(1))) + (unit == .imperial ? " °F" : " °C")
    }
}

extension NightlyVitalsEngine.Metric {
    var name: String {
        switch self {
        case .restingHeartRate: String(localized: "Resting HR")
        case .hrv: String(localized: "HRV")
        case .respiratoryRate: String(localized: "Breathing rate")
        case .oxygenSaturation: String(localized: "Blood oxygen")
        case .wristTemperature: String(localized: "Wrist temp")
        case .breathingDisturbances: String(localized: "Breathing disturbances")
        }
    }

    var symbol: String {
        switch self {
        case .restingHeartRate: "heart.fill"
        case .hrv: "waveform.path.ecg"
        case .respiratoryRate: "lungs.fill"
        case .oxygenSaturation: "drop.fill"
        case .wristTemperature: "thermometer.medium"
        case .breathingDisturbances: "wind"
        }
    }

    var unitLabel: String {
        switch self {
        case .restingHeartRate: String(localized: "bpm")
        case .hrv: String(localized: "ms")
        case .respiratoryRate: String(localized: "br/min")
        case .oxygenSaturation: "%"
        case .wristTemperature: "°C"
        case .breathingDisturbances: String(localized: "per hour")
        }
    }
}
