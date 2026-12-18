import SwiftUI

/// "Sets this week · Under target: 2 of 5" under the muscle map, opening on
/// tap into one band bar per trained muscle. Calm on purpose: under the
/// band is neutral grey, inside it the accent, over it a muted amber. In a
/// steep cut, under the band reads as fine, as today's plan does.
struct WeeklySetTargetsSection: View {
    let rows: [WeeklySetTargetEngine.Row]

    @State private var isExpanded = false

    private var underCount: Int {
        rows.filter { $0.status == .under }.count
    }

    private var heldCount: Int {
        rows.filter { $0.status == .held }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            summaryButton
            if isExpanded {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    ForEach(rows) { row in
                        WeeklySetTargetRow(row: row)
                    }
                    Text("Working sets since Monday. Supporting muscles count half.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    if heldCount > 0 {
                        Text("You're in a cut: strength work protects muscle, so there's no need to chase extra sets.")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: isExpanded)
    }

    private var summaryButton: some View {
        Button {
            Haptics.selection()
            isExpanded.toggle()
        } label: {
            HStack(spacing: Spacing.sm) {
                Text("Sets this week")
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                Spacer(minLength: Spacing.sm)
                summaryText
                    .font(AppFont.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textSecondary)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Spacing.minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("train-weekly-set-targets")
    }

    private var overCount: Int {
        rows.filter { $0.status == .over }.count
    }

    private var summaryText: Text {
        if underCount > 0 {
            return Text("Under target: \(underCount) of \(rows.count)")
        }
        if overCount > 0 {
            return Text("Over target: \(overCount) of \(rows.count)")
        }
        if heldCount > 0 {
            return Text("Below, fine in a cut: \(heldCount) of \(rows.count)")
        }
        return Text("All at target")
    }
}

/// One muscle: its sets against the weekly band, drawn as a bar with the
/// band marked on the track.
private struct WeeklySetTargetRow: View {
    let row: WeeklySetTargetEngine.Row

    private var scale: Double {
        max(Double(row.band.upperBound) * 1.25, Double(row.sets))
    }

    private var fill: Color {
        switch row.status {
        case .under, .held: AppColor.textSecondary
        case .inBand: AppColor.accentPrimary
        case .over: AppColor.warning.opacity(0.7)
        }
    }

    private var statusLabel: String {
        switch row.status {
        case .under: String(localized: "under target")
        case .held: String(localized: "below target, fine in a cut")
        case .inBand: String(localized: "within target")
        case .over: String(localized: "above target")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Text(row.target.displayName)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                Spacer(minLength: Spacing.sm)
                Text("\(row.sets) of \(row.band.lowerBound)–\(row.band.upperBound) sets")
                    .font(AppFont.footnote)
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize()
            }
            bandBar
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(row.target.displayName), \(row.sets) sets, target \(row.band.lowerBound) to \(row.band.upperBound), \(statusLabel)"))
    }

    private var bandBar: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let lower = width * Double(row.band.lowerBound) / scale
            let upper = width * Double(row.band.upperBound) / scale
            ZStack(alignment: .leading) {
                Capsule().fill(AppColor.track)
                Capsule().fill(AppColor.textTertiary.opacity(0.35))
                    .frame(width: upper - lower)
                    .offset(x: lower)
                Capsule().fill(fill)
                    .frame(width: width * min(Double(row.sets) / scale, 1))
            }
        }
        .frame(height: Spacing.sm)
        .accessibilityHidden(true)
    }
}
