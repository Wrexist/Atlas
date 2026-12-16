import SwiftUI

/// 2-column grid of BiometricCards under the Today scroll. Pulls
/// HRV / RHR / Sleep snapshots from HealthRangeService — each cell
/// shows latest value + personal-range indicator. Cards hide
/// individually when they don't have at least 7 days of data, so a
/// new user with one day of HealthKit sees an empty grid (or
/// nothing) rather than three misleading "at the midpoint" tiles.
/// Breathing rate, blood oxygen, wrist temperature and breathing
/// disturbances join only on a morning they sit outside the user's range.
struct HealthMonitorGrid: View {
    let snapshot: HealthRangeService.Snapshot
    var unit: MeasurementUnit = .metric

    private struct Cell: Identifiable {
        let id: String
        let icon: String
        let label: Text
        let value: String
        let unit: String
        let spokenUnit: Text
        let sample: HealthRangeService.Sample
    }

    private var cells: [Cell] {
        var cells: [Cell] = []
        if let hrv = snapshot.hrv {
            cells.append(Cell(id: "hrv", icon: "waveform.path.ecg", label: Text("HRV"),
                              value: hrv.latest.formatted(.number.precision(.fractionLength(0))),
                              unit: "ms", spokenUnit: Text("milliseconds"), sample: hrv))
        }
        if let rhr = snapshot.rhr {
            cells.append(Cell(id: "rhr", icon: "heart.fill", label: Text("RHR"),
                              value: rhr.latest.formatted(.number.precision(.fractionLength(0))),
                              unit: String(localized: "bpm"), spokenUnit: Text("beats per minute"), sample: rhr))
        }
        if let sleep = snapshot.sleep {
            cells.append(Cell(id: "sleep", icon: "bed.double.fill", label: Text("Sleep"),
                              value: sleep.latest.formatted(.number.precision(.fractionLength(1))),
                              unit: "h", spokenUnit: Text("hours"), sample: sleep))
        }
        cells += snapshot.offBaseline.compactMap(vitalCell)
        return cells
    }

    private func vitalCell(_ vital: NightlyVitalsEngine.Vital) -> Cell? {
        guard let sample = OffBaselineVitalsEngine.sample(vital) else { return nil }
        let metric = vital.metric
        let isShift = metric == .wristTemperature
        let shown = isShift ? NightlyVitalsEngine.displayDelta(sample.latest, unit: unit) : sample.latest
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(metric.displayDigits))
        let value = isShift ? shown.formatted(style.sign(strategy: .always(includingZero: false))) : shown.formatted(style)
        let unitLabel = isShift ? (unit == .imperial ? "°F" : "°C") : metric.unitLabel
        return Cell(id: metric.rawValue, icon: metric.symbol, label: Text(metric.name),
                    value: value, unit: unitLabel, spokenUnit: Text(spoken(metric)), sample: sample)
    }

    private func spoken(_ metric: NightlyVitalsEngine.Metric) -> String {
        switch metric {
        case .respiratoryRate: String(localized: "breaths per minute")
        case .oxygenSaturation: String(localized: "percent")
        case .wristTemperature: unit == .imperial ? String(localized: "degrees Fahrenheit") : String(localized: "degrees Celsius")
        case .breathingDisturbances: String(localized: "per hour")
        case .restingHeartRate: String(localized: "beats per minute")
        case .hrv: String(localized: "milliseconds")
        }
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Cells in rows of two, one per row at accessibility sizes where a
    /// half-width tile breaks its label mid-word. An odd last cell gets a
    /// row to itself and spans the full width instead of leaving a
    /// half-width orphan.
    private var rows: [[Cell]] {
        let perRow = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return stride(from: 0, to: cells.count, by: perRow).map { Array(cells[$0..<min($0 + perRow, cells.count)]) }
    }

    var body: some View {
        if !snapshot.isEmpty {
            VStack(spacing: Spacing.sm) {
                HomeSectionHeader(title: "Health monitor", marked: true)

                ForEach(rows, id: \.first?.id) { row in
                    HStack(spacing: Spacing.sm) {
                        ForEach(row) { cell in
                            BiometricCard(
                                icon: cell.icon,
                                label: cell.label,
                                value: cell.value,
                                unit: cell.unit,
                                spokenUnit: cell.spokenUnit,
                                sample: cell.sample
                            )
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("health-monitor")
        } else {
            EmptyView()
        }
    }
}
