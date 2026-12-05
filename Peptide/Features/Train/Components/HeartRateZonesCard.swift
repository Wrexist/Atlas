import SwiftUI

/// Time in each heart-rate zone during one workout: five rows from easy
/// to all-out, each with a bar for its share of the counted time. One
/// accent, deepening with the zone, so the hard end reads as the heavy end.
struct HeartRateZonesCard: View {
    let summary: HeartRateZoneEngine.Summary
    let maxHeartRate: Int
    /// False when the max is the fallback, not the user's age.
    let isMaxFromAge: Bool
    @ScaledMetric(relativeTo: .footnote) private var labelWidth: CGFloat = 96
    @ScaledMetric(relativeTo: .footnote) private var durationWidth: CGFloat = 56

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Heart rate zones")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                Text("Avg \(summary.averageBPM) bpm · max \(summary.maxBPM) bpm")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            VStack(spacing: Spacing.sm) {
                ForEach(summary.zones) { zoneRow($0) }
            }
            footnote
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.smallCornerRadius)
    }

    private var footnote: Text {
        isMaxFromAge
            ? Text("Zones from an estimated max of \(maxHeartRate) bpm (208 − 0.7 × age)")
            : Text("Zones from a standard max of \(maxHeartRate) bpm. Add your age in Profile for a personal estimate.")
    }

    private func zoneRow(_ zone: HeartRateZoneEngine.Zone) -> some View {
        HStack(spacing: Spacing.sm) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Z\(zone.index)")
                    .font(AppFont.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textPrimary)
                rangeLabel(zone)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: labelWidth, alignment: .leading)
            bar(share: summary.share(of: zone), zone: zone.index)
            Text(HeartRateZoneEngine.durationLabel(zone.seconds))
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: durationWidth, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Zone \(zone.index), \(HeartRateZoneEngine.spokenDuration(zone.seconds))"))
    }

    private func rangeLabel(_ zone: HeartRateZoneEngine.Zone) -> Text {
        guard let upper = zone.upperBPM else { return Text("\(zone.lowerBPM)+ bpm") }
        return Text("\(zone.lowerBPM)–\(upper) bpm")
    }

    /// Deeper accent for a harder zone: 0.35 for zone 1 up to 0.95 for zone 5.
    private func bar(share: Double, zone: Int) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(AppColor.track)
                Capsule()
                    .fill(AppColor.accentPrimary.opacity(0.2 + 0.15 * Double(zone)))
                    .frame(width: proxy.size.width * CGFloat(share))
            }
        }
        .frame(height: 6)
    }
}
