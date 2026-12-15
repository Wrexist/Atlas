import Charts
import SwiftUI

/// The Sleep sheet below its ring: two weeks of nights as a chart with
/// the target across it, last night in detail, the body during sleep, the
/// rhythm of bed and wake times, and how much of this morning's Energy
/// came from sleep. Charts and numbers first; the why stays at the foot of
/// the sheet.
struct SleepDetailSection: View {
    let detail: SleepDetailEngine.Detail
    let targetHours: Double
    var vitals: NightlyVitalsEngine.Summary?
    /// The points of this morning's Energy that came from sleep, and the
    /// Energy the user woke with.
    var energyFromSleep: (points: Int, start: Int)?
    let unit: MeasurementUnit

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let tint = AppColor.ringSleepStart

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            trendCard
            if let night = detail.night {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    sectionHeader("Last night")
                    SleepNightCard(night: night, targetHours: targetHours)
                }
            }
            if let rows = vitalRows, !rows.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    sectionHeader("While you slept")
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { index, vital in
                            if index > 0 { Divider().overlay(AppColor.glassBorder) }
                            vitalRow(vital)
                        }
                    }
                    .padding(.horizontal, Spacing.md)
                    .glassSurface(cornerRadius: Spacing.cardCornerRadius)
                }
            }
            if let insights = detail.insights {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    sectionHeader("Rhythm")
                    rhythmTiles(insights)
                }
            }
            if let energyFromSleep {
                energyRow(points: energyFromSleep.points, start: energyFromSleep.start)
            }
        }
        .accessibilityIdentifier("sleep-detail")
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(AppFont.scaled(11, weight: .semibold))
            .textCase(.uppercase)
            .tracking(1.0)
            .foregroundStyle(AppColor.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Trend

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            figures
            chart
                .frame(height: 150)
                // Axis labels stop growing where 14 days stop fitting; the
                // figures above carry the numbers at larger sizes.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityHidden(true)
            Text("Last \(detail.bars.count) nights from Apple Health")
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textTertiary)
        }
        .padding(Spacing.md)
        .glanceSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var figures: some View {
        let items = figureItems
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                ForEach(items.indices, id: \.self) { figure(items[$0]) }
            }
        } else {
            HStack(alignment: .top, spacing: Spacing.md) {
                ForEach(items.indices, id: \.self) {
                    figure(items[$0]).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var figureItems: [(value: String, label: Text)] {
        var items: [(value: String, label: Text)] = []
        if let score = detail.score {
            items.append((value: "\(score)", label: Text("Sleep score")))
        }
        items.append((value: SleepNightCard.duration(detail.averageHours * 3600), label: Text("Average")))
        if let debt = detail.insights?.sleepDebt {
            items.append((value: debt < 60 ? String(localized: "None") : SleepNightCard.duration(debt), label: Text("Sleep debt")))
        }
        return items
    }

    private func figure(_ item: (value: String, label: Text)) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(item.value)
                .font(AppFont.scaled(20, weight: .medium))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            item.label
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var chart: some View {
        Chart {
            ForEach(detail.bars) { bar in
                BarMark(
                    x: .value("Night", bar.day, unit: .day),
                    y: .value("Hours", bar.hours),
                    width: .ratio(0.6)
                )
                .cornerRadius(3)
                .foregroundStyle(bar.isLatest ? Self.tint : Self.tint.opacity(0.35))
            }
            RuleMark(y: .value("Target", targetHours))
                .foregroundStyle(AppColor.textTertiary)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
        }
        .chartYScale(domain: 0...max(10, (detail.bars.map(\.hours).max() ?? 0) + 1))
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 4, 8]) { value in
                AxisGridLine().foregroundStyle(AppColor.track)
                AxisValueLabel {
                    if let hours = value.as(Int.self) {
                        Text("\(hours) h")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 3)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
                    .foregroundStyle(AppColor.textTertiary)
            }
        }
    }

    // MARK: - Vitals

    /// Heart rate, HRV and breathing during sleep; the rest of the
    /// overnight vitals live on Biology.
    private var vitalRows: [NightlyVitalsEngine.Vital]? {
        let shown: [NightlyVitalsEngine.Metric] = [.restingHeartRate, .hrv, .respiratoryRate]
        return vitals?.vitals.filter { shown.contains($0.metric) }
    }

    /// Name and note beside the value; at accessibility sizes the value
    /// moves under the name so neither is cut off.
    private func vitalRow(_ vital: NightlyVitalsEngine.Vital) -> some View {
        let outlier = vital.status.isOutOfRange
        let icon = Image(systemName: vital.metric.symbol)
            .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
            .foregroundStyle(outlier ? AppColor.warning : AppColor.textSecondary)
            .frame(width: 32)
            .accessibilityHidden(true)
        let name = Text(vital.metric.name)
            .font(AppFont.subheadline)
            .foregroundStyle(AppColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
        let note = Text(vitalNote(vital))
            .font(AppFont.caption2)
            .foregroundStyle(outlier ? AppColor.warning : AppColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        let value = Text(VitalFormat.value(vital, unit: unit))
            .font(AppFont.scaled(16, weight: .semibold))
            .foregroundStyle(AppColor.textPrimary)
            .monospacedDigit()
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    name
                    value.fixedSize(horizontal: false, vertical: true)
                    note
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: Spacing.md) {
                    icon
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        name
                        note
                    }
                    Spacer(minLength: Spacing.sm)
                    value.lineLimit(1)
                }
            }
        }
        .padding(.vertical, Spacing.sm)
        .accessibilityElement(children: .combine)
    }

    private func vitalNote(_ vital: NightlyVitalsEngine.Vital) -> String {
        switch vital.status {
        case .high: return String(localized: "Higher than usual")
        case .low: return String(localized: "Lower than usual")
        case .calibrating: return String(localized: "Learning your normal")
        case .typical:
            guard let range = vital.range else { return String(localized: "Learning your normal") }
            return String(localized: "Usual \(VitalFormat.range(range, of: vital, unit: unit))")
        }
    }

    // MARK: - Rhythm

    private func rhythmTiles(_ insights: SleepInsightsEngine.Insights) -> some View {
        let specs = rhythmSpecs(insights)
        let columns = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        let rows = stride(from: 0, to: specs.count, by: columns).map {
            Array(specs[$0..<min($0 + columns, specs.count)])
        }
        return VStack(spacing: Spacing.sm) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(alignment: .top, spacing: Spacing.sm) {
                    ForEach(rows[row], id: \.icon) { spec in
                        StatTile(
                            label: spec.label,
                            value: spec.value,
                            icon: spec.icon,
                            tint: Self.tint,
                            footnote: spec.footnote,
                            surface: .glass,
                            fillsHeight: true
                        )
                    }
                    if rows[row].count < columns {
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private struct RhythmSpec {
        let label: LocalizedStringKey
        let value: String
        let icon: String
        let footnote: String?
    }

    private func rhythmSpecs(_ insights: SleepInsightsEngine.Insights) -> [RhythmSpec] {
        var specs = [
            RhythmSpec(
                label: "Bedtime",
                value: Self.clock(insights.averageBedtime),
                icon: "moon.fill",
                footnote: String(localized: "Varies by \(Self.minutes(insights.bedtimeSpread))")
            ),
            RhythmSpec(
                label: "Wake time",
                value: Self.clock(insights.averageWake),
                icon: "sunrise.fill",
                footnote: String(localized: "Varies by \(Self.minutes(insights.wakeSpread))")
            ),
        ]
        if let regularity = insights.regularity {
            specs.append(RhythmSpec(
                label: "Regularity",
                value: "\(regularity)/100",
                icon: "repeat",
                footnote: String(localized: "Same state 24 h apart")
            ))
        }
        specs.append(RhythmSpec(
            label: "Efficiency",
            value: insights.efficiency.formatted(.percent.precision(.fractionLength(0))),
            icon: "bed.double.fill",
            footnote: String(localized: "Asleep of the time in bed")
        ))
        return specs
    }

    // MARK: - Energy

    /// What the night put into this morning's Energy: sleep is one of the
    /// three signals the Recovery score it starts from is built on.
    private func energyRow(points: Int, start: Int) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "bolt.fill")
                .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(Self.tint)
                .frame(width: 40, height: 40)
                .background { Circle().fill(Self.tint.opacity(0.18)) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Into this morning's Energy")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                Text("Sleep gave \(points) of the \(start)% you woke with. HRV and resting heart rate gave the rest.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Spacing.sm)
            Text("+\(points)")
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(Self.tint)
                .monospacedDigit()
        }
        .padding(Spacing.md)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Formatting

    private static func minutes(_ value: Double) -> String {
        Duration.seconds((value * 60).rounded()).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    private static func clock(_ minutesAfterMidnight: Double) -> String {
        SleepInsightsEngine.clockTime(minutesAfterMidnight: minutesAfterMidnight, on: .now, calendar: .current)
            .formatted(date: .omitted, time: .shortened)
    }
}
