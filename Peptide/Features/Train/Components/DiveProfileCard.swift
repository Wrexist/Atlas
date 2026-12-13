import Charts
import SwiftUI

/// A dive drawn the way a dive computer shows it: time across, depth
/// downward from the surface, with the deepest point, time underwater
/// and the coldest water as numbers above.
struct DiveProfileCard: View {
    let profile: DiveEngine.Profile
    let unit: MeasurementUnit

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            // Four across leaves no room at accessibility sizes, so the
            // numbers fall into two columns, like the sheet's own stats.
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: Spacing.md, alignment: .leading),
                              GridItem(.flexible(), alignment: .leading)],
                    alignment: .leading,
                    spacing: Spacing.md
                ) {
                    figures
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                    figures
                    Spacer(minLength: 0)
                }
            }
            chart
                .frame(height: 140)
                .accessibilityHidden(true)
        }
        .padding(Spacing.md)
        .glassSurface(cornerRadius: Spacing.smallCornerRadius)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var figures: some View {
        figure(DiveEngine.depthLabel(profile.maxDepth, unit: unit), label: "Max depth")
        figure(DiveEngine.depthLabel(profile.averageDepth, unit: unit), label: "Avg depth")
        figure(DiveEngine.durationLabel(profile.timeUnderwater), label: "Underwater")
        if let water = profile.coldestWater {
            figure(DiveEngine.temperatureLabel(water, unit: unit), label: "Water")
        }
    }

    private func figure(_ value: String, label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(value)
                .font(AppFont.scaled(20, weight: .medium))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
        }
    }

    /// Depth is plotted below zero so the surface sits on top.
    private var chart: some View {
        // Index as id: overlapping series samples can repeat a timestamp.
        Chart(Array(profile.points.enumerated()), id: \.offset) { entry in
            AreaMark(x: .value("Time", entry.element.date), yStart: .value("Surface", 0), yEnd: .value("Depth", -entry.element.meters))
                .interpolationMethod(.monotone)
                .foregroundStyle(
                    LinearGradient(
                        colors: [AppColor.accentPrimary.opacity(0.08), AppColor.accentPrimary.opacity(0.4)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            LineMark(x: .value("Time", entry.element.date), y: .value("Depth", -entry.element.meters))
                .interpolationMethod(.monotone)
                .foregroundStyle(AppColor.accentPrimary)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .chartYScale(domain: (-profile.maxDepth * 1.1)...0)
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(AppColor.textTertiary.opacity(0.3))
                AxisValueLabel {
                    if let depth = value.as(Double.self) {
                        Text(DiveEngine.depthLabel(abs(depth), unit: unit))
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
    }
}
