import SwiftUI

/// Review step of a lab-report scan. Every transcribed row is shown with
/// what the report printed, the catalog marker it matched, and the value
/// in that marker's unit. Nothing is saved until the user taps Save, and
/// only the rows they leave ticked.
///
/// A row whose name didn't match starts skipped; the user can match it by
/// hand from the marker picker. A row whose unit Atlas can't convert keeps
/// an empty value field rather than guessing — the user types the number
/// in the catalog unit.
struct LabScanReviewView: View {
    let sex: BiologicalSex
    /// Saved results; a row already among them starts skipped.
    let history: [LabValue]
    let onSave: ([LabValue]) -> Void

    @State private var rows: [LabReportEngine.Row]
    /// Typed text per row, kept apart from `rows` so "5." isn't reformatted
    /// to "5" mid-edit.
    @State private var valueTexts: [UUID: String]
    @State private var reportDate: Date
    /// Once the user sets "Drawn on", it applies to every row, as the
    /// footer says, over any per-row date the report printed.
    @State private var reportDateEdited = false
    @State private var source: String
    /// Rows unticked because they matched a saved result, not by the
    /// user, so a date change that clears the match ticks them again.
    @State private var autoSkippedIDs: Set<UUID>
    /// False when the report printed no readable draw date, so the
    /// date shown is only a placeholder the user must set.
    private let dateWasRead: Bool

    init(scan: LabReportEngine.Scan, sex: BiologicalSex, history: [LabValue], onSave: @escaping ([LabValue]) -> Void) {
        self.sex = sex
        self.history = history
        self.onSave = onSave
        let readDate = LabReportEngine.date(from: scan.collectedOn, notAfter: Date())
        let reportDate = readDate ?? Date()
        let read = LabReportEngine.rows(from: scan)
        let rows = read.map { row in
            Self.skippingSaved(row, reportDate: reportDate, history: history)
        }
        _rows = State(initialValue: rows)
        let skippedIDs = zip(read, rows).compactMap { pair in
            pair.0.isIncluded && !pair.1.isIncluded ? pair.1.id : nil
        }
        _autoSkippedIDs = State(initialValue: Set(skippedIDs))
        _valueTexts = State(initialValue: Dictionary(
            uniqueKeysWithValues: rows.map { ($0.id, $0.value.map(LabValueFormat.string) ?? "") }
        ))
        _reportDate = State(initialValue: reportDate)
        dateWasRead = readDate != nil
        _source = State(initialValue: scan.labName ?? "")
    }

    /// Unticks a row whose result is already saved for its draw day.
    private static func skippingSaved(
        _ row: LabReportEngine.Row, reportDate: Date, history: [LabValue]
    ) -> LabReportEngine.Row {
        guard let panel = row.panel, let value = row.value,
              LabReportEngine.isAlreadySaved(panel: panel, value: value, on: row.date ?? reportDate, in: history)
        else { return row }
        var skipped = row
        skipped.isIncluded = false
        return skipped
    }

    /// The day a row is saved under.
    private func drawDate(for row: LabReportEngine.Row) -> Date {
        reportDateEdited ? reportDate : (row.date ?? reportDate)
    }

    private func isAlreadySaved(_ row: LabReportEngine.Row, value: Double?) -> Bool {
        guard let panel = row.panel, let value else { return false }
        return LabReportEngine.isAlreadySaved(panel: panel, value: value, on: drawDate(for: row), in: history)
    }

    private static let decimalParser: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = .current
        return f
    }()

    private func parsedValue(for row: LabReportEngine.Row) -> Double? {
        Self.parse(valueTexts[row.id] ?? "")
    }

    private static func parse(_ input: String) -> Double? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let value = decimalParser.number(from: text)?.doubleValue ?? Double(text)
        return value.flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
    }

    /// The entries Save would write, in report order.
    private var confirmedValues: [LabValue] {
        let trimmedSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.compactMap { row in
            guard row.isIncluded, let panel = row.panel, let value = parsedValue(for: row) else { return nil }
            return LabValue(
                date: drawDate(for: row),
                panel: panel,
                value: value,
                source: trimmedSource.isEmpty ? nil : trimmedSource
            )
        }
    }

    var body: some View {
        EditorPage {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                EditorSection("Report") {
                    EditorLabeledRow("Drawn on") {
                        DatePicker("Drawn on", selection: $reportDate, in: ...Date(), displayedComponents: .date)
                            .labelsHidden()
                    }
                    TextField("Lab / source (optional)", text: $source)
                        .textInputAutocapitalization(.words)
                }
                if dateWasRead {
                    EditorFootnote(text: Text("Check the date — it's read from the report and applies to every result below."))
                } else if !reportDateEdited {
                    EditorFootnote(text: Text("No draw date found on the report. Set the date the blood was taken."),
                                   tint: AppColor.warning)
                }
            }

            EditorSection(
                verbatimTitle: Text("^[\(rows.count) result](inflect: true) found"),
                footer: Text("Values are converted to the unit Winday charts. Compare each one with your report before saving.")
            ) {
                ForEach($rows) { $row in
                    rowView($row)
                }
            }
        }
        .onChange(of: reportDate) {
            reportDateEdited = true
            rows = rows.map { row in
                var updated = row
                if isAlreadySaved(row, value: parsedValue(for: row)) {
                    if row.isIncluded { autoSkippedIDs.insert(row.id) }
                    updated.isIncluded = false
                } else if autoSkippedIDs.remove(row.id) != nil {
                    // Skipped only as a duplicate of the old date; a row
                    // the user unticked by hand stays unticked.
                    updated.isIncluded = true
                }
                return updated
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save \(confirmedValues.count)") {
                    Haptics.success()
                    onSave(confirmedValues)
                }
                .disabled(confirmedValues.isEmpty)
            }
        }
    }

    private func rowView(_ row: Binding<LabReportEngine.Row>) -> some View {
        let current = row.wrappedValue
        let value = parsedValue(for: current)
        let canInclude = current.panel != nil && value != nil
        let included = current.isIncluded && canInclude
        return VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Button {
                    Haptics.selection()
                    row.wrappedValue.isIncluded.toggle()
                } label: {
                    Image(systemName: included ? "checkmark.circle.fill" : "circle")
                        .font(AppFont.scaled(20))
                        .foregroundStyle(included ? AppColor.accentPrimary : AppColor.textTertiary)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .minimumHitArea()
                .disabled(!canInclude)
                .accessibilityLabel(included ? "Included" : "Skipped")
                .accessibilityHint("Toggles whether this result is saved.")

                printed(current.marker)
            }

            EditorLabeledRow("Marker") {
                Picker("Marker", selection: panelBinding(row)) {
                    Text("Not matched — skip").tag(LabPanel?.none)
                    // Grouped like the manual editor's picker, so a long
                    // catalog reads as a few short lists.
                    ForEach(LabPanel.Category.allCases) { category in
                        Section(category.displayName) {
                            ForEach(LabPanel.allCases.filter { $0.category == category && $0 != .other }) { panel in
                                Text(panel.displayName).tag(Optional(panel))
                            }
                        }
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .editorMenuPicker()
            }

            if let panel = current.panel {
                EditorLabeledRow("Value") {
                    EditorStepperField(
                        text: valueTextBinding(row),
                        unit: panel.canonicalUnit,
                        step: LabEntryEditor.valueStep(for: value),
                        range: 0...1_000_000,
                        fractionDigits: 2,
                        label: Text("Value")
                    ) {
                        TextField("0", text: valueTextBinding(row))
                            .keyboardType(.decimalPad)
                            .accessibilityLabel(Text("Value"))
                    }
                }
                if let note = warning(for: current, panel: panel, value: value) {
                    Label(note, systemImage: "exclamationmark.triangle.fill")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.warning)
                }
                if isAlreadySaved(current, value: value) {
                    Label("Already saved", systemImage: "checkmark.circle")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                }
            }

            if !reportDateEdited, let date = current.date {
                Text("Drawn \(date.formatted(date: .abbreviated, time: .omitted))")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
        .appAnimation(AppAnimation.quick, value: current.panel)
    }

    /// What the report printed: name, value and unit, and its range.
    private func printed(_ marker: LabReportEngine.Marker) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(marker.name)
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
            Text(printedValue(marker))
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func printedValue(_ marker: LabReportEngine.Marker) -> String {
        let value = marker.value.map { "\(marker.valueQualifier ?? "")\(LabValueFormat.string($0)) \(marker.unit)" }
            ?? String(localized: "No numeric value")
        guard let range = marker.referenceText?.nilIfEmpty else {
            return String(localized: "Report: \(value)")
        }
        return String(localized: "Report: \(value) · ref. \(range)")
    }

    private func warning(for row: LabReportEngine.Row, panel: LabPanel, value: Double?) -> String? {
        if row.value == nil, (valueTexts[row.id] ?? "").isEmpty {
            let unit = row.marker.unit.nilIfEmpty ?? String(localized: "no unit")
            return String(localized: "Winday can't convert \(unit). Enter the value in \(panel.canonicalUnit).")
        }
        if let value, LabReportEngine.looksLikeUnitSlip(value, panel: panel, sex: sex) {
            return String(localized: "Far outside the usual range for \(panel.canonicalUnit). Check the unit.")
        }
        return nil
    }

    /// Re-matching a row re-converts its printed value into the new
    /// marker's unit, and ticks it when that worked.
    private func panelBinding(_ row: Binding<LabReportEngine.Row>) -> Binding<LabPanel?> {
        Binding(
            get: { row.wrappedValue.panel },
            set: { panel in
                let converted = panel.flatMap { LabReportEngine.convertedValue(row.wrappedValue.marker, to: $0) }
                row.wrappedValue.panel = panel
                row.wrappedValue.value = converted
                row.wrappedValue.isIncluded = LabReportEngine.startsIncluded(row.wrappedValue.marker, convertedValue: converted)
                valueTexts[row.wrappedValue.id] = converted.map(LabValueFormat.string) ?? ""
            }
        )
    }

    /// Typing the value an unconvertible row asked for ticks it, so
    /// following the warning doesn't leave the result out of Save.
    private func valueTextBinding(_ row: Binding<LabReportEngine.Row>) -> Binding<String> {
        let id = row.wrappedValue.id
        return Binding(
            get: { valueTexts[id] ?? "" },
            set: { text in
                let current = row.wrappedValue
                let wasEmpty = (valueTexts[id] ?? "").isEmpty
                valueTexts[id] = text
                if current.value == nil, wasEmpty, current.marker.valueQualifier == nil, Self.parse(text) != nil {
                    row.wrappedValue.isIncluded = true
                }
            }
        )
    }
}
