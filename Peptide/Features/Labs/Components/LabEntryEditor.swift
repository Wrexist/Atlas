import SwiftUI

/// Log-or-edit sheet for a single `LabValue`. Three inputs (panel,
/// value, date) plus two optional fields (source, note). The
/// panel picker is the most consequential interaction — users
/// don't always know "is total or free testosterone the one I
/// want?" — so the picker exposes each panel's canonical unit and
/// category as supporting context.
struct LabEntryEditor: View {
    let initial: LabValue?
    /// User's sex so the reference-range footer and sanity bounds use
    /// the correct interval for sex-specific panels.
    let sex: BiologicalSex
    let onSave: (LabValue) -> Void
    let onDelete: ((UUID) -> Void)?
    let onCancel: () -> Void

    @State private var panel: LabPanel
    @State private var valueText: String
    @State private var drawDate: Date
    @State private var source: String
    @State private var note: String
    /// The user typed the value in the panel's SI unit; `commit()`
    /// converts it to the canonical unit.
    @State private var reportedInSI = false
    @State private var showDeleteConfirm: Bool = false
    /// Out-of-range warning, shown only once typing pauses so "1" on the
    /// way to "1000" doesn't flash an error.
    @State private var showRangeWarning = false
    @State private var showSaveAnywayConfirm = false
    @State private var showReport = false
    @FocusState private var valueFocused: Bool

    private var isEditing: Bool { initial != nil }

    /// `.other` is reserved for the custom-panel editor and has no name or
    /// unit, so it's offered only to an entry that already is one.
    private func pickablePanels(in category: LabPanel.Category) -> [LabPanel] {
        LabPanel.allCases.filter { $0.category == category && ($0 != .other || initial?.panel == .other) }
    }

    /// `defaultPanel` pre-selects the panel for a new entry — the panel
    /// being viewed, or the one the user logged most recently.
    /// `carryOver` pre-fills a new entry's draw date and lab from the
    /// entry just created (see `carryOverEntry(lastCreated:now:)`).
    init(
        initial: LabValue?,
        defaultPanel: LabPanel? = nil,
        carryOver: LabValue? = nil,
        sex: BiologicalSex,
        onSave: @escaping (LabValue) -> Void,
        onDelete: ((UUID) -> Void)?,
        onCancel: @escaping () -> Void
    ) {
        self.initial = initial
        self.sex = sex
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
        _panel = State(initialValue: initial?.panel ?? defaultPanel.flatMap { $0 == .other ? nil : $0 } ?? .vitaminD)
        _valueText = State(initialValue: initial.map { LabValueFormat.string($0.value) } ?? "")
        let prefill = initial ?? carryOver
        _drawDate = State(initialValue: prefill?.date ?? Date())
        _source = State(initialValue: prefill?.source ?? "")
        _note = State(initialValue: initial?.note ?? "")
    }

    /// How recently an entry must have been saved for the next new one to
    /// be treated as part of the same report.
    static let carryOverWindow: TimeInterval = 60 * 60

    /// The entry created last, when it was saved within `carryOverWindow`
    /// of `now`. One report carries many markers with one draw date and
    /// one lab, so the next entry starts from those instead of today and
    /// blank. Only a created entry qualifies: an edited old result would
    /// carry its old draw date into today's value.
    static func carryOverEntry(lastCreated: LabValue?, now: Date) -> LabValue? {
        guard let last = lastCreated else { return nil }
        let elapsed = now.timeIntervalSince(last.updatedAt)
        return elapsed >= 0 && elapsed <= carryOverWindow ? last : nil
    }

    private var usesSI: Bool { reportedInSI && panel.siUnit != nil }

    private var parsedValue: Double? { Self.parseDecimal(valueText) }

    /// The typed value converted to `panel.canonicalUnit`.
    private var canonicalValue: Double? {
        guard let value = parsedValue else { return nil }
        return usesSI ? panel.canonicalValue(fromSI: value) : value
    }

    private static let decimalParser: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = .current
        return f
    }()

    /// The typed number, or nil when it isn't one. `Double(_:)` also
    /// accepts "inf" and "1e999", which would break the chart's axis and
    /// the change percentage, so non-finite results are rejected.
    static func parseDecimal(_ s: String) -> Double? {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parsed = decimalParser.number(from: trimmed)?.doubleValue ?? Double(trimmed)
        return parsed.flatMap { $0.isFinite ? $0 : nil }
    }

    /// One nudge of the value field: a tenth of the value's own order of
    /// magnitude, so 650 moves by 10 and 5.4 by 0.1 whatever the unit.
    static func valueStep(for value: Double?) -> Double {
        guard let value, value > 0 else { return 1 }
        return max(pow(10, (log10(value)).rounded(.down) - 1), 0.01)
    }

    private var canSave: Bool {
        guard let value = parsedValue, let canonical = canonicalValue else { return false }
        return value >= 0 && canonical.isFinite
    }

    /// Sanity bound — a value 10× beyond the typical-range floor /
    /// ceiling is almost certainly a unit confusion or typo. It warns
    /// and asks before saving rather than blocking: the
    /// 0-ferritin / 999-cholesterol outliers are exactly what
    /// motivates users to track in the first place (audit Biology
    /// MED 12).
    private var rangeWarning: String? {
        guard let value = canonicalValue, let range = panel.typicalRange(for: sex) else { return nil }
        let low = LabValueFormat.string(range.lowerBound)
        let high = LabValueFormat.string(range.upperBound)
        let unit = panel.canonicalUnit
        if value < range.lowerBound * 0.1 {
            return String(localized: "Below the usual \(low)–\(high) \(unit). Check the unit your lab used.")
        }
        if value > range.upperBound * 10 {
            return String(localized: "Above the usual \(low)–\(high) \(unit). Check the unit your lab used.")
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            EditorPage {
                EditorSection {
                    EditorLabeledRow("Panel") {
                        Picker("Panel", selection: $panel) {
                            ForEach(LabPanel.Category.allCases) { category in
                                Section(category.displayName) {
                                    ForEach(pickablePanels(in: category)) { p in
                                        Text(p.displayName).tag(p)
                                    }
                                }
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .editorMenuPicker()
                    }
                }

                VStack(alignment: .leading, spacing: Spacing.sm) {
                    EditorSection("Result") {
                        EditorLabeledRow("Value") {
                            EditorStepperField(
                                text: $valueText,
                                unit: panel.siUnit == nil ? panel.canonicalUnit : nil,
                                step: Self.valueStep(for: parsedValue),
                                range: 0...1_000_000,
                                fractionDigits: 2,
                                label: Text("Value")
                            ) {
                                TextField("0", text: $valueText)
                                    .keyboardType(.decimalPad)
                                    .focused($valueFocused)
                                    .accessibilityLabel(Text("Value"))
                            }
                        }
                        if let siUnit = panel.siUnit {
                            EditorLabeledRow("Unit") {
                                Picker("Unit", selection: $reportedInSI) {
                                    Text(verbatim: panel.canonicalUnit).tag(false)
                                    Text(verbatim: siUnit).tag(true)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .fixedSize()
                            }
                        }
                        if showRangeWarning, let rangeWarning {
                            HStack(spacing: Spacing.xs) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(AppFont.scaled(11))
                                    .accessibilityHidden(true)
                                Text(rangeWarning)
                                    .font(AppFont.caption2)
                            }
                            .foregroundStyle(AppColor.warning)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                        // Future draw-dates would break the chart's
                        // time-based axis (audit Biology MED 12). The
                        // `in: ...Date()` bound caps the picker at
                        // today.
                        EditorLabeledRow("Drawn on") {
                            DatePicker("Drawn on", selection: $drawDate, in: ...Date(), displayedComponents: .date)
                                .labelsHidden()
                        }
                    }
                    if let range = panel.typicalRange(for: sex) {
                        EditorFootnote(text: Text(rangeFooter(range: range)))
                    }
                    if panel.siUnit == nil {
                        EditorFootnote(text: Text("Reported in \(panel.canonicalUnit). Convert from your lab's unit before entering."))
                    }
                }

                EditorSection("Context", footer: Text("Add the lab name (e.g. Quest, Labcorp, your clinic) so multiple draws stay sortable.")) {
                    TextField("Lab / source (optional)", text: $source)
                        .textInputAutocapitalization(.words)
                    TextField("Notes (optional)", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                }

                if initial?.reportID != nil {
                    EditorSection(footer: Text("The scanned pages this value was read from.")) {
                        Button { showReport = true } label: {
                            Label("View original report", systemImage: "doc.text.magnifyingglass")
                                .font(AppFont.body.weight(.semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(ScalePressStyle())
                    }
                }

                if isEditing {
                    EditorDeleteButton("Delete entry") {
                        showDeleteConfirm = true
                    }
                }
            }
            .appAnimation(AppAnimation.springSnappy, value: showRangeWarning)
            .task(id: valueText) {
                // Debounce: judge the value once typing pauses.
                showRangeWarning = false
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                showRangeWarning = rangeWarning != nil
            }
            .onChange(of: reportedInSI) { _, _ in
                showRangeWarning = rangeWarning != nil && !valueText.isEmpty
            }
            .onChange(of: panel) { _, _ in
                showRangeWarning = rangeWarning != nil && !valueText.isEmpty
            }
            .onAppear {
                if !isEditing { valueFocused = true }
            }
            .sheet(isPresented: $showReport) {
                if let reportID = initial?.reportID {
                    LabReportViewer(reportID: reportID)
                        .liquidGlassPresentation()
                }
            }
            .navigationTitle(isEditing ? "Edit lab" : "New lab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: attemptSave)
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { valueFocused = false }
                }
            }
            .confirmationDialog(
                "Save this value?",
                isPresented: $showSaveAnywayConfirm,
                titleVisibility: .visible
            ) {
                Button("Save anyway", action: commit)
                Button("Edit value", role: .cancel) { valueFocused = true }
            } message: {
                Text(rangeWarning ?? "")
            }
            .confirmationDialog(
                "Delete this entry?",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    Haptics.warning()
                    if let initial { onDelete?(initial.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This can't be undone. The trend chart will skip the deleted point.")
            }
        }
    }

    private func rangeFooter(range: ClosedRange<Double>) -> String {
        let low = LabValueFormat.string(range.lowerBound)
        let high = LabValueFormat.string(range.upperBound)
        return String(
            localized: "Typical adult range: \(low)–\(high) \(panel.canonicalUnit). Your lab may use different reference values.",
            comment: "Lab editor footer — informational reference range."
        )
    }

    /// Saves straight through unless the value looks like a unit slip,
    /// in which case it asks first.
    private func attemptSave() {
        if rangeWarning != nil {
            showRangeWarning = true
            Haptics.warning()
            showSaveAnywayConfirm = true
        } else {
            commit()
        }
    }

    private func commit() {
        guard let value = canonicalValue, value.isFinite else { return }
        Haptics.success()
        let trimmedSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = LabValue(
            id: initial?.id ?? UUID(),
            date: drawDate,
            panel: panel,
            value: value,
            source: trimmedSource.isEmpty ? nil : trimmedSource,
            note: trimmedNote.isEmpty ? nil : trimmedNote,
            updatedAt: Date(),
            reportID: initial?.reportID
        )
        onSave(entry)
    }
}
