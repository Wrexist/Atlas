import SwiftUI

/// Lightweight create form for a `CustomExercise`. Surfaces
/// the niche-lift path (landmine row, kettlebell halo, anything not
/// in the bundled 800+ catalog) without dragging the user through a
/// full SwiftData routine builder. Submits via
/// `SwiftDataRepository.upsertCustomExercise` and reloads
/// `ExerciseLibrary.shared` so the new entry appears in the picker
/// on dismiss (audit Train H1).
struct CustomExerciseEditorSheet: View {
    let onSave: (CustomExercise) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var primaryMuscle = Self.defaultMuscle
    @State private var secondaryMuscles: Set<String> = []
    @State private var equipment = Self.defaultEquipment
    @FocusState private var nameFocused: Bool

    private static let defaultMuscle = "chest"
    private static let defaultEquipment = EquipmentKind.bodyweight

    init(onSave: @escaping (CustomExercise) -> Void) {
        self.onSave = onSave
    }

    /// Cancel and swipe-down ask before throwing away a half-built
    /// exercise; the defaults alone aren't worth a question.
    private var hasChanges: Bool {
        !name.isEmpty || primaryMuscle != Self.defaultMuscle || !secondaryMuscles.isEmpty
            || equipment != Self.defaultEquipment
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Exercise name", text: $name)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit { if canSave { commit() } }
                        .onChange(of: name) { _, new in
                            // 64-char cap at the input boundary so a
                            // paste flood can't balloon the field.
                            if new.count > 64 { name = String(new.prefix(64)) }
                        }
                }

                Section("Primary muscle") {
                    Picker("Primary muscle", selection: $primaryMuscle) {
                        ForEach(MuscleGroup.customExerciseMuscles, id: \.self) { muscle in
                            Text(MuscleGroup.displayName(forRawMuscle: muscle)).tag(muscle)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section("Equipment") {
                    Picker("Equipment", selection: $equipment) {
                        ForEach(EquipmentKind.allCases.filter { $0 != .other }) { kind in
                            Label { Text(kind.displayName) } icon: { kind.glyph.image }
                                .tag(kind)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section("Supporting muscles (optional)") {
                    // The primary muscle isn't offered: commit drops it, so
                    // its switch would show on and do nothing.
                    ForEach(MuscleGroup.customExerciseMuscles.filter { $0 != primaryMuscle }, id: \.self) { muscle in
                        Toggle(MuscleGroup.displayName(forRawMuscle: muscle),
                               isOn: Binding(
                                get: { secondaryMuscles.contains(muscle) },
                                set: { isOn in
                                    if isOn { secondaryMuscles.insert(muscle) }
                                    else { secondaryMuscles.remove(muscle) }
                                }
                               ))
                    }
                }
            }
            .navigationTitle("New exercise")
            .navigationBarTitleDisplayMode(.inline)
            .glassFormStyle()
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
            .onAppear { nameFocused = true }
        }
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let custom = CustomExercise(
            id: "\(CustomExercise.idPrefix)\(UUID().uuidString)",
            name: trimmed,
            primaryMuscles: [primaryMuscle],
            // In list order, so the stored order doesn't depend on a Set's.
            secondaryMuscles: MuscleGroup.customExerciseMuscles
                .filter { $0 != primaryMuscle && secondaryMuscles.contains($0) },
            equipment: equipment.rawValue,
            instructions: [],
            createdAt: Date()
        )
        onSave(custom)
        dismiss()
    }
}
