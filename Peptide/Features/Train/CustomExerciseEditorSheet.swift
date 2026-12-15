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
            EditorPage {
                EditorSection {
                    TextField("Exercise name", text: $name)
                        .font(AppFont.body.weight(.semibold))
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit { if canSave { commit() } }
                        .onChange(of: name) { _, new in
                            // 64-char cap at the input boundary so a
                            // paste flood can't balloon the field.
                            if new.count > 64 { name = String(new.prefix(64)) }
                        }
                }

                EditorSection {
                    EditorLabeledRow("Primary muscle") {
                        Picker("Primary muscle", selection: $primaryMuscle) {
                            ForEach(MuscleGroup.customExerciseMuscles, id: \.self) { muscle in
                                Text(MuscleGroup.displayName(forRawMuscle: muscle)).tag(muscle)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .editorMenuPicker()
                    }
                    EditorLabeledRow("Equipment") {
                        Picker("Equipment", selection: $equipment) {
                            ForEach(EquipmentKind.allCases.filter { $0 != .other }) { kind in
                                Label { Text(kind.displayName) } icon: { kind.glyph.image }
                                    .tag(kind)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .editorMenuPicker()
                    }
                }

                EditorSection("Supporting muscles (optional)") {
                    // The primary muscle isn't offered: commit drops it, so
                    // its chip would show selected and do nothing.
                    FlowLayout(spacing: Spacing.chipSpacing) {
                        ForEach(MuscleGroup.customExerciseMuscles.filter { $0 != primaryMuscle }, id: \.self) { muscle in
                            GlassChip(verbatim: MuscleGroup.displayName(forRawMuscle: muscle),
                                      isSelected: secondaryMuscles.contains(muscle)) {
                                toggleSecondary(muscle)
                            }
                        }
                    }
                    .appAnimation(AppAnimation.quick, value: primaryMuscle)
                }
            }
            .navigationTitle("New exercise")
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
            .onAppear { nameFocused = true }
        }
    }

    private func toggleSecondary(_ muscle: String) {
        if secondaryMuscles.contains(muscle) { secondaryMuscles.remove(muscle) }
        else { secondaryMuscles.insert(muscle) }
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
