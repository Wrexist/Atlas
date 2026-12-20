import SwiftUI

/// Adds or edits one weekly group class.
struct GroupClassEditorSheet: View {
    let existing: GroupClass?
    let onSave: (GroupClass) -> Void
    let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var kind: GroupClass.Kind
    @State private var weekday: Weekday
    @State private var startMinute: Int
    @State private var duration: Int
    @FocusState private var nameFocused: Bool

    private static let durations = [30, 45, 55, 60, 75, 90]

    init(existing: GroupClass?, onSave: @escaping (GroupClass) -> Void, onDelete: (() -> Void)? = nil) {
        self.existing = existing
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: existing?.name ?? "")
        _kind = State(initialValue: existing?.kind ?? .barbell)
        _weekday = State(initialValue: existing?.weekday ?? Self.today)
        _startMinute = State(initialValue: existing?.startMinute ?? 18 * 60 + 30)
        _duration = State(initialValue: existing?.durationMinutes ?? 60)
    }

    private static var today: Weekday {
        let value = Calendar.current.component(.weekday, from: Date())
        return Weekday.allCases.first { $0.calendarWeekdayValue == value } ?? .monday
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasChanges: Bool {
        guard let existing else { return canSave }
        return name != existing.name || kind != existing.kind || weekday != existing.weekday
            || startMinute != existing.startMinute || duration != existing.durationMinutes
    }

    private var durationOptions: [Int] {
        Self.durations.contains(duration) ? Self.durations : (Self.durations + [duration]).sorted()
    }

    var body: some View {
        NavigationStack {
            EditorPage {
                EditorSection {
                    TextField("Class name, e.g. BodyPump Heavy", text: $name)
                        .font(AppFont.body.weight(.semibold))
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit { nameFocused = false }
                        .onChange(of: name) { _, new in
                            if new.count > 40 { name = String(new.prefix(40)) }
                        }
                }

                EditorSection(footer: Text("Atlas spares the muscles this class tires, plans your sessions around it and reminds you what to eat.")) {
                    EditorLabeledRow("Class type") {
                        Picker("Class type", selection: $kind) {
                            ForEach(GroupClass.Kind.allCases) { kind in
                                Text(kind.displayName).tag(kind)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .editorMenuPicker()
                    }
                    EditorLabeledRow("Class day") {
                        Picker("Class day", selection: $weekday) {
                            ForEach(Weekday.allCases) { day in
                                Text(verbatim: Calendar.current.weekdaySymbols[day.calendarWeekdayValue - 1]).tag(day)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .editorMenuPicker()
                    }
                    EditorLabeledRow("Starts") {
                        DatePicker("Starts", selection: ShiftEditorSheet.time($startMinute), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    EditorLabeledRow("Length") {
                        Picker("Length", selection: $duration) {
                            ForEach(durationOptions, id: \.self) { minutes in
                                Text("\(minutes) min").tag(minutes)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .editorMenuPicker()
                    }
                }

                if let onDelete {
                    EditorDeleteButton("Remove class") {
                        onDelete()
                        dismiss()
                    }
                }
            }
            .navigationTitle(existing == nil ? "New class" : "Edit class")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardChangesCancelButton(hasChanges: hasChanges) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: commit)
                        .disabled(!canSave)
                        .fontWeight(.semibold)
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .onAppear { if existing == nil { nameFocused = true } }
        }
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var result = existing ?? GroupClass(
            name: trimmed, kind: kind, weekday: weekday, startMinute: startMinute,
            durationMinutes: duration, startDay: Calendar.current.startOfDay(for: Date())
        )
        result.name = trimmed
        result.kind = kind
        result.weekday = weekday
        result.startMinute = startMinute
        result.durationMinutes = duration
        onSave(result)
        dismiss()
    }
}
