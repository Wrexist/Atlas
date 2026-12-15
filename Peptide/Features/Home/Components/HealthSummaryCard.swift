import SwiftUI

struct HealthSummaryCard: View {
    @State private var restingHR: Double?
    @State private var hrv: Double?
    @State private var sleepHours: Double?
    @State private var steps: Double?
    @State private var isLoading = true
    @State private var isAvailable = true
    @State private var hasAnyData = false

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack {
                    Label("Health metrics", systemImage: "heart.fill")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Spacer()
                    Text("7-day avg")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                }

                if isLoading {
                    HStack(spacing: Spacing.sm) {
                        ProgressView()
                            .tint(AppColor.accentPrimary)
                        Text("Loading your health metrics…")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, Spacing.md)
                    .accessibilityElement(children: .combine)
                } else if !isAvailable {
                    unavailableState
                } else if !hasAnyData {
                    noDataState
                } else {
                    HStack(spacing: Spacing.md) {
                        metricView(icon: "heart.fill", value: restingHR.map(Self.wholeNumber), unit: String(localized: "bpm"),
                                   spokenUnit: String(localized: "beats per minute"), label: "Resting HR")
                        metricView(icon: "waveform.path.ecg", value: hrv.map(Self.wholeNumber), unit: "ms",
                                   spokenUnit: String(localized: "milliseconds"), label: "HRV")
                        metricView(icon: "moon.fill", value: sleepHours.map { $0.formatted(.number.precision(.fractionLength(1))) }, unit: "h",
                                   spokenUnit: String(localized: "hours"), label: "Sleep")
                        metricView(icon: "figure.walk", value: steps.map { Int($0).formatted(.number.notation(.compactName)) }, unit: "",
                                   spokenUnit: String(localized: "steps"), label: "Steps")
                    }
                }
            }
        }
        .task { await loadHealthData() }
    }

    private var unavailableState: some View {
        VStack(spacing: Spacing.xs) {
            Image(systemName: "heart.slash")
                .font(AppFont.scaled(20))
                .foregroundStyle(AppColor.textTertiary)
            Text("Apple Health isn't available on this device")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.md)
    }

    private var noDataState: some View {
        VStack(spacing: Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(AppFont.scaled(16))
                .foregroundStyle(AppColor.accentPrimary.opacity(0.7))
            Text("No recent Health data")
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textPrimary)
            Text("Make sure Winday has access in Settings → Privacy & Security → Health → Winday.")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.sm)
    }

    /// Rounded, not truncated: a 57.9 bpm average reads 58, as on Today.
    private static func wholeNumber(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }

    private func metricView(
        icon: String,
        value: String?,
        unit: String,
        spokenUnit: String,
        label: LocalizedStringKey
    ) -> some View {
        let reading = value.map { unit.isEmpty ? $0 : "\($0) \(unit)" }
        return VStack(spacing: Spacing.xs) {
            Image(systemName: icon)
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.accentPrimary)
                .accessibilityHidden(true)              // label below conveys the metric name
            Text(reading ?? "—")
                .font(AppFont.caption2)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(AppFont.scaled(11, relativeTo: .caption1))
                .foregroundStyle(AppColor.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(Text(label)): \(value.map { "\($0) \(spokenUnit)" } ?? String(localized: "no data"))"))
    }

    private func loadHealthData() async {
        let service = HealthKitService.shared
        guard service.isAvailable else {
            isAvailable = false
            isLoading = false
            return
        }
        async let hr = service.averageRestingHeartRate(days: 7)
        async let h = service.averageHRV(days: 7)
        async let s = service.averageSleepHours(days: 7)
        async let st = service.averageSteps(days: 7)
        restingHR = await hr
        hrv = await h
        sleepHours = await s
        steps = await st
        hasAnyData = restingHR != nil || hrv != nil || sleepHours != nil || steps != nil
        isLoading = false
    }
}
