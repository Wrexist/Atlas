import SwiftUI

/// One quiet line under the exercise name for a machine setting or a cue
/// ("Seat height 4, backrest 2"); a bodyweight exercise has no setting, so
/// its placeholder asks for a cue. It comes back by itself the next time the exercise
/// is in a workout, so it is written once. Saved a moment after typing
/// stops and when the field goes away, so the finish sheet, an exercise
/// switch or minimizing never drops it.
struct ExerciseNoteField: View {
    let note: String
    let bodyweight: Bool
    let onCommit: (String) -> Void

    @State private var draft: String
    @FocusState private var isFocused: Bool

    init(note: String, bodyweight: Bool = false, onCommit: @escaping (String) -> Void) {
        self.note = note
        self.bodyweight = bodyweight
        self.onCommit = onCommit
        _draft = State(initialValue: note)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: "slider.horizontal.3")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $draft)
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .submitLabel(.done)
                .focused($isFocused)
                .onSubmit { isFocused = false }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .minimumHitArea()
        .onChange(of: draft) { _, new in
            if new.count > WorkoutSessionService.exerciseNoteLimit {
                draft = String(new.prefix(WorkoutSessionService.exerciseNoteLimit))
            }
        }
        .onChange(of: note) { _, new in if !isFocused { draft = new } }
        .task(id: draft) {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            commitIfChanged()
        }
        .onDisappear { commitIfChanged() }
    }

    private var placeholder: LocalizedStringKey {
        bodyweight ? "Cue, e.g. squeeze the glutes" : "Setting, e.g. seat height 4"
    }

    private func commitIfChanged() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != note { onCommit(trimmed) }
    }
}
