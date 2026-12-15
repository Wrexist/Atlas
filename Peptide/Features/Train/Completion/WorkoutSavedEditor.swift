import SwiftUI

/// Value-type draft: dismissing never mutates a saved session.
struct WorkoutSavedEditor: View {
    let unit: MeasurementUnit
    let onSave: (WorkoutSession) throws -> Void
    private let original: WorkoutSession
    /// A new workout being logged needs a set before Save means anything.
    private let requiresSets: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkoutSession
    @State private var error: String?
    @State private var saving = false
    @State private var invalidFields: Set<String> = []
    @State private var pickingExercise = false
    @State private var confirmingDiscard = false
    /// Sets shown open. An added exercise's first set opens so its
    /// guessed load and reps are checked before they count.
    @State private var expandedSets: Set<UUID> = []
    @FocusState private var focusedField: String?

    init(
        session: WorkoutSession,
        unit: MeasurementUnit,
        requiresSets: Bool = false,
        onSave: @escaping (WorkoutSession) throws -> Void
    ) {
        self.unit = unit
        self.onSave = onSave
        self.original = session
        self.requiresSets = requiresSets
        _draft = State(initialValue: session)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Workout name", text: Binding(get: { draft.name ?? "" }, set: { draft.name = $0 }))
                        .font(AppFont.body.weight(.semibold))
                        .focused($focusedField, equals: "name")
                    TextField("Private notes", text: Binding(get: { draft.note ?? "" }, set: { draft.note = $0 }), axis: .vertical)
                        .font(AppFont.body)
                        .lineLimit(1...6)
                        .focused($focusedField, equals: "notes")
                } header: {
                    EditorSectionHeader(title: Text("Workout")).textCase(nil)
                }
                .editorListRow()
                ForEach($draft.exercises) { $entry in
                    Section {
                        ForEach($entry.sets) { $set in
                            DisclosureGroup(isExpanded: expansion(of: set.id)) {
                                RecapSetEditor(set: $set, unit: unit, finishedAt: draft.finishedAt, invalidFields: $invalidFields, focusedField: $focusedField)
                            } label: {
                                setLabel(set, in: entry)
                            }
                            .accessibilityIdentifier("recap-edit-set-\(set.id.uuidString)")
                        }
                        .onDelete { offsets in
                            forgetFields(of: offsets.map { entry.sets[$0] })
                            draft.removeLoggedSets(atOffsets: offsets, fromEntry: entry.id)
                        }
                        Button("Add set", systemImage: "plus") {
                            Haptics.selection()
                            draft.appendLoggedSet(toEntry: entry.id)
                        }
                        .font(AppFont.body.weight(.semibold))
                        .accessibilityIdentifier("recap-add-set-\(entry.id.uuidString)")
                    } header: {
                        exerciseHeader(entry)
                    }
                    .editorListRow()
                }
                Section {
                    Button("Add exercise", systemImage: "plus.circle.fill") { pickingExercise = true }
                        .font(AppFont.body.weight(.semibold))
                        .accessibilityIdentifier("recap-add-exercise")
                } footer: {
                    if draft.exercises.isEmpty {
                        EditorFootnote(text: Text("Add what you lifted. It counts toward records and weekly volume."))
                    } else {
                        EditorFootnote(text: Text("Swipe a set to delete it. Added sets count as done when the workout finished."))
                    }
                }
                .editorListRow()
                if !draft.exercises.isEmpty {
                    Section {
                        Text("Only completed working sets contribute to recap totals. Changing a load convention changes recorded volume; existing records keep their original meaning until you explicitly change it.")
                            .font(AppFont.footnote)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    .editorListRow()
                }
                if let error {
                    Section {
                        Text(error)
                            .font(AppFont.subheadline)
                            .foregroundStyle(AppColor.destructive)
                            .accessibilityIdentifier("workout-edit-error")
                    }
                    .editorListRow()
                }
                if let validationIssue {
                    Section {
                        Text(validationIssue)
                            .font(AppFont.subheadline)
                            .foregroundStyle(AppColor.destructive)
                            .accessibilityIdentifier("workout-edit-validation")
                    }
                    .editorListRow()
                }
            }
            .editorListStyle()
            .appAnimation(AppAnimation.quick, value: validationIssue)
            .disabled(saving)
            .navigationTitle(requiresSets ? "Log exercises" : "Edit workout").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if draft == original { dismiss() } else { confirmingDiscard = true }
                    }
                    .disabled(saving)
                    .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                        Button("Discard changes", role: .destructive) { dismiss() }
                        Button("Keep editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(saving || validationIssue != nil || missingSets)
                        .accessibilityIdentifier("save-workout-edits")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                }
            }
            .interactiveDismissDisabled(saving || draft != original)
            .sheet(isPresented: $pickingExercise) {
                ExercisePickerSheet(existingIDs: Set(draft.exercises.map(\.exerciseID))) { exercise in
                    draft.appendLoggedExercise(
                        exercise.id,
                        seed: WorkoutSessionService.shared.lastCompletedSet(forExerciseID: exercise.id)
                    )
                    if let added = draft.exercises.last?.sets.first { expandedSets.insert(added.id) }
                }
            }
        }.tint(AppColor.accentPrimary)
    }

    private func expansion(of setID: UUID) -> Binding<Bool> {
        Binding(
            get: { expandedSets.contains(setID) },
            set: { open in
                if open { expandedSets.insert(setID) } else { expandedSets.remove(setID) }
            }
        )
    }

    private func setLabel(_ set: SetEntry, in entry: WorkoutExerciseEntry) -> some View {
        Group {
            if let number = entry.workingNumber(of: set) {
                Text("Set \(number) · \(RecapFormat.set(set, unit: unit))")
                    .foregroundStyle(AppColor.textPrimary)
            } else {
                Text("Warm-up · \(RecapFormat.set(set, unit: unit))")
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
        .font(AppFont.body)
        .monospacedDigit()
    }

    private func exerciseHeader(_ entry: WorkoutExerciseEntry) -> some View {
        let name = ExerciseLibrary.shared.displayName(for: entry.exerciseID)
        return HStack {
            EditorSectionHeader(title: Text(name))
                .textCase(nil)
            Spacer(minLength: Spacing.sm)
            Button("Remove \(name)", systemImage: "minus.circle", role: .destructive) {
                forgetFields(of: entry.sets)
                draft.removeLoggedExercise(entryID: entry.id)
            }
            .labelStyle(.iconOnly)
            .foregroundStyle(AppColor.destructive)
            .minimumHitArea()
            .accessibilityIdentifier("recap-remove-exercise-\(entry.id.uuidString)")
        }
    }

    /// A removed set's fields can't be corrected any more, so they must
    /// not keep Save blocked.
    private func forgetFields(of sets: [SetEntry]) {
        let ids = sets.map(\.id.uuidString)
        invalidFields = invalidFields.filter { field in !ids.contains { field.hasPrefix($0) } }
    }

    private var validationIssue: String? {
        if !invalidFields.isEmpty { return String(localized: "Correct the highlighted number fields before saving.") }
        return WorkoutEditValidation.issue(in: draft, original: original)
    }

    /// Only holds Save back: an empty log is the starting point, not a mistake.
    private var missingSets: Bool { requiresSets && draft.completedSetCount == 0 }

    private func save() {
        guard !saving, validationIssue == nil, !missingSets else { return }
        focusedField = nil
        saving = true
        Task { @MainActor in
            await Task.yield()
            guard validationIssue == nil else { saving = false; return }
            do {
                try onSave(draft)
                dismiss()
            } catch {
                self.error = error.localizedDescription
                AccessibilityNotification.Announcement(String(localized: "Could not save changes")).post()
            }
            saving = false
        }
    }
}

private struct RecapSetEditor: View {
    @Binding var set: SetEntry
    let unit: MeasurementUnit
    let finishedAt: Date?
    @Binding var invalidFields: Set<String>
    let focusedField: FocusState<String?>.Binding
    private var measurement: Binding<SetEntry.Measurement> {
        Binding(get: { set.measurement ?? .init() }, set: { set.measurement = $0 })
    }
    /// A plate step in the unit the sheet shows: 2.5 kg or 5 lb.
    private var loadStep: Double { unit == .metric ? 2.5 : 5 }

    var body: some View {
        Toggle(isOn: $set.completed) { Text("Completed").font(AppFont.body) }
            .onChange(of: set.completed) { set.restampCompletion(finishedAt: finishedAt) }
        Toggle(isOn: $set.isWarmup) { Text("Warm-up").font(AppFont.body) }
        EditorLabeledRow("Measurement") {
            Picker("Measurement", selection: measurement.kind) {
                Text("Repetitions").tag(SetEntry.Measurement.Kind.repetitions)
                Text("Bodyweight / added load").tag(SetEntry.Measurement.Kind.bodyweight)
                Text("Timed").tag(SetEntry.Measurement.Kind.timed)
                Text("Distance").tag(SetEntry.Measurement.Kind.distance)
                Text("Assisted").tag(SetEntry.Measurement.Kind.assisted)
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
        .onChange(of: set.measurement?.kind) { _, _ in
            invalidFields = invalidFields.filter { !$0.hasPrefix(set.id.uuidString) }
        }
        if set.measurement?.kind == .timed {
            numberField(String(localized: "Seconds"), value: Binding(get: { set.measurement?.seconds ?? 0 }, set: {
                var m = set.measurement ?? .init(); m.seconds = $0; set.measurement = m
            }), step: 5)
        } else if set.measurement?.kind == .distance {
            numberField(String(localized: "Meters"), value: Binding(get: { set.measurement?.meters ?? 0 }, set: {
                var m = set.measurement ?? .init(); m.meters = $0; set.measurement = m
            }), step: 10)
        } else {
            numberField(String(localized: "Load (\(unit.weightSuffix))"), value: Binding(
                get: { unit.weightForDisplay(set.weightKg) },
                set: { set.weightKg = unit.kilograms(fromDisplayed: $0) }),
                step: loadStep,
                range: 0...unit.weightForDisplay(SetEntryLimits.weightKg.upperBound))
            numberField(String(localized: "Reps"), value: Binding(get: { Double(set.reps) }, set: { set.reps = Int($0) }),
                        step: 1, range: 0...Double(SetEntryLimits.reps.upperBound), wholeNumber: true)
            EditorLabeledRow("Load convention") {
                Picker("Load convention", selection: measurement.load) {
                    Text("As entered").tag(SetEntry.Measurement.Load.recorded)
                    Text("Combined total").tag(SetEntry.Measurement.Load.total)
                    Text("Each, both counted").tag(SetEntry.Measurement.Load.eachPair)
                    Text("Per side, recorded reps only").tag(SetEntry.Measurement.Load.perSide)
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            Text("Per-side records count the entered reps once. Log the other side separately when needed. Assistance is not subtracted from an assumed body weight.")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
        }
    }
    private func numberField(_ title: String, value: Binding<Double>, step: Double,
                             range: ClosedRange<Double> = 0...Double.greatestFiniteMagnitude,
                             wholeNumber: Bool = false) -> some View {
        RecapNumberField(title: title, fieldID: set.id.uuidString + title, value: value,
                         invalidFields: $invalidFields, focusedField: focusedField,
                         step: step, range: range, wholeNumber: wholeNumber)
    }
}

/// Keep invalid text visible, rather than silently saving the last parsed value.
private struct RecapNumberField: View {
    let title: String
    let fieldID: String
    @Binding var value: Double
    @Binding var invalidFields: Set<String>
    let focusedField: FocusState<String?>.Binding
    let step: Double
    let range: ClosedRange<Double>
    let wholeNumber: Bool
    @State private var text: String

    init(title: String, fieldID: String, value: Binding<Double>, invalidFields: Binding<Set<String>>,
         focusedField: FocusState<String?>.Binding, step: Double, range: ClosedRange<Double>, wholeNumber: Bool) {
        self.title = title
        self.fieldID = fieldID
        self._value = value
        self._invalidFields = invalidFields
        self.focusedField = focusedField
        self.step = step
        self.range = range
        self.wholeNumber = wholeNumber
        _text = State(initialValue: value.wrappedValue.formatted(.number.grouping(.never).precision(.fractionLength(0...2))))
    }

    private var isInvalid: Bool { invalidFields.contains(fieldID) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            EditorLabeledRow(verbatimTitle: Text(title)) {
                EditorStepperField(text: $text, step: step, range: range,
                                   fractionDigits: wholeNumber ? 0 : 2, label: Text(title)) {
                    TextField("0", text: $text)
                        .keyboardType(wholeNumber ? .numberPad : .decimalPad)
                        .accessibilityLabel(title)
                        .focused(focusedField, equals: fieldID)
                }
                .overlay {
                    if isInvalid {
                        Capsule().strokeBorder(AppColor.destructive, lineWidth: 1)
                    }
                }
            }
            if isInvalid {
                Text(wholeNumber ? "Enter a whole number within the allowed range." : "Enter a valid number within the allowed range.")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.destructive)
                    .transition(.opacity)
            }
        }
        .appAnimation(AppAnimation.quick, value: isInvalid)
        .onAppear {
            if parsed(text) == nil { invalidFields.insert(fieldID) }
            else { invalidFields.remove(fieldID) }
        }
        .onChange(of: text) { _, newText in
            guard let parsed = parsed(newText) else {
                invalidFields.insert(fieldID)
                return
            }
            invalidFields.remove(fieldID)
            value = parsed
        }
    }

    private func parsed(_ input: String) -> Double? {
        guard let number = WorkoutEditValidation.number(input), range.contains(number),
              !wholeNumber || number.rounded() == number else { return nil }
        return number
    }
}
