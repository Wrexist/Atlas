import SwiftUI

/// The routine editor: name it, stack exercises into it, set what you're
/// aiming for on each, and start it.
///
/// State lives in `RoutineStore` rather than a local copy — the list
/// behind this screen renders the same routine, and two copies of a
/// mutable draft is how a rename ends up showing on one screen and not
/// the other. Every edit is a `RoutineEditEngine` transform written
/// straight back through the store.
struct RoutineBuilderView: View {
    let routineID: UUID

    @State private var store = RoutineStore.shared
    @State private var library = ExerciseLibrary.shared
    /// The last saved note on each exercise: a seat height or grip.
    @State private var machineNotes: [String: String] = [:]
    @Environment(DataStore.self) private var dataStore
    @State private var addingExercise = false
    @State private var editingTargets: RoutineExercise?
    /// The slot whose swap list is open.
    @State private var swappingSlot: RoutineExercise?
    @AppStorage("experienceLevel") private var storedExperience = "beginner"
    @State private var renaming = false
    @State private var nameDraft = ""
    /// The first-open naming prompt runs once per push, not on every appear.
    @State private var promptedForName = false
    @State private var pendingStart: Routine?
    @State private var confirmingDelete = false
    /// The last swipe-removal or swap, so its toast can put the exercises
    /// back with their sets, reps and rest.
    @State private var lastEdit: UndoableEdit?
    @State private var isUndoShowing = false
    @State private var undoToastID = 0
    @Environment(\.dismiss) private var dismiss

    private struct UndoableEdit {
        let before: [RoutineExercise]
        let after: [RoutineExercise]
        let message: LocalizedStringResource
    }

    /// The rest the timer runs for a slot and routine that set none.
    private var defaultRestSeconds: Int {
        dataStore.profile.trainingPreferences?.restTimerDefault ?? RoutineSeedEngine.fallbackRestSeconds
    }

    private var routine: Routine? { store.routines.first { $0.id == routineID } }
    /// Set by Delete, so the pop animation shows nothing rather than the
    /// "Routine not found" state for a routine the user just removed.
    @State private var deleting = false

    var body: some View {
        Group {
            if let routine {
                editor(routine)
            } else if deleting {
                Color.clear
            } else {
                // Deleted from the list behind us, or opened from a stale
                // deep link. An empty state beats a blank editor bound to
                // nothing.
                EmptyStateView(
                    icon: "questionmark.circle",
                    title: "Routine not found",
                    message: "This routine may have been deleted.",
                    action: .init(title: "Back to routines") { dismiss() }
                )
                .padding(Spacing.screenPadding)
            }
        }
        .background(AppColor.background.ignoresSafeArea())
        .overlay(alignment: .top) {
            SyncToast(
                isShowing: $isUndoShowing,
                message: lastEdit?.message ?? "",
                autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                action: .init(label: "Undo", perform: undoRemove),
                presentationID: undoToastID
            )
            .padding(.top, Spacing.sm)
        }
        // A later edit makes the Undo stale, so the toast goes with it
        // rather than offering a button that does nothing.
        .onChange(of: routine?.exercises) { _, exercises in
            guard let lastEdit, isUndoShowing, Set(exercises ?? []) != Set(lastEdit.after) else { return }
            isUndoShowing = false
        }
        // An editable title: the editor role puts Rename in the title's own
        // menu, so naming a new routine doesn't hide behind the overflow.
        .navigationTitle(nameBinding)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarRole(.editor)
        .toolbar {
            if let routine, !routine.exercises.isEmpty {
                // Reorder and delete come from the system's edit mode
                // rather than always-on drag handles, which would sit
                // under the target pill on every row.
                ToolbarItem(placement: .topBarLeading) { EditButton() }
            }
            if routine != nil {
                ToolbarItem(placement: .topBarTrailing) { overflowMenu }
            }
        }
        .task { await library.load() }
        .task(id: routine?.exercises.map(\.exerciseID)) {
            machineNotes = WorkoutSessionService.shared.previousNotes(forExerciseIDs: routine?.exercises.map(\.exerciseID) ?? [])
        }
        .onAppear(perform: promptForNameIfUntitled)
        .sheet(isPresented: $addingExercise) {
            ExercisePickerSheet(existingIDs: Set(routine?.exercises.map(\.exerciseID) ?? [])) { exercise in
                add(exercise)
            }
        }
        .sheet(item: $swappingSlot) { slot in
            ExerciseSwapSheet(
                currentName: name(of: slot.exerciseID),
                alternatives: alternatives(for: slot),
                kitSwitch: ExerciseKitVariantEngine.kitSwitch(
                    for: slot.exerciseID,
                    taken: Set(routine?.exercises.map(\.exerciseID) ?? []),
                    lookup: library.lookup(id:),
                    allows: EquipmentProfileStore.shared.current.allows
                )
            ) { exercise in swap(slot, to: exercise) }
        }
        .sheet(item: $editingTargets) { slot in
            RoutineTargetSheet(
                exerciseName: name(of: slot.exerciseID),
                sets: slot.targetSets,
                reps: slot.targetReps,
                restSeconds: slot.restSeconds,
                // What "Default" resolves to when the routine starts:
                // the routine's own rest, then the profile's.
                defaultRestSeconds: routine?.defaultRestSeconds ?? defaultRestSeconds
            ) { sets, reps, restSeconds in
                updateTargets(slotID: slot.id, sets: sets, reps: reps, restSeconds: restSeconds)
            }
        }
        .alert("Rename routine", isPresented: $renaming) {
            TextField("Routine name", text: $nameDraft)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.rename(id: routineID, to: nameDraft) }
                .disabled(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .confirmingRoutineStart(pending: $pendingStart) { store.startWorkout(from: $0) }
        .alert("Delete routine?", isPresented: $confirmingDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                deleting = true
                store.delete(id: routineID)
                dismiss()
            }
        } message: {
            Text("\"\(routine?.name ?? "")\" will be removed. Workouts you already logged from it are kept.")
        }
    }

    /// Writes go through the store, whose rename ignores a blank name.
    private var nameBinding: Binding<String> {
        Binding(
            get: { routine?.name ?? String(localized: "Routine") },
            set: { store.rename(id: routineID, to: $0) }
        )
    }

    /// A routine fresh from "New routine" is asked for a name straight
    /// away; otherwise every new one stays "New routine" and the list fills
    /// with cards that can't be told apart.
    private func promptForNameIfUntitled() {
        guard !promptedForName, let routine,
              routine.name == RoutineStore.untitledName, routine.exercises.isEmpty else { return }
        promptedForName = true
        nameDraft = ""
        renaming = true
    }

    // MARK: - Editor

    private func editor(_ routine: Routine) -> some View {
        VStack(spacing: 0) {
            // Zero-exercise stats and a dead Start button would compete
            // with the empty state's own "Add exercise".
            if routine.exercises.isEmpty {
                emptyState
            } else {
                header(routine)
                    .padding(.horizontal, Spacing.screenPadding)
                    .padding(.bottom, Spacing.md)
                slotList(routine)
            }
        }
        .padding(.top, Spacing.md)
    }

    private func header(_ routine: Routine) -> some View {
        VStack(spacing: Spacing.md) {
            HStack(spacing: Spacing.lg) {
                stat("\(routine.exercises.count)", label: "Exercises")
                stat("\(RoutineSeedEngine.totalSets(in: routine))", label: "Sets")
                stat("~\(RoutineSeedEngine.estimatedMinutes(for: routine, defaultRestSeconds: defaultRestSeconds))", label: "Minutes")
            }
            .frame(maxWidth: .infinity)

            PrimaryCTAButton(title: "Start workout", icon: "play.fill", shape: .rounded) {
                Haptics.impact(.medium)
                if WorkoutSessionService.shared.activeSession != nil {
                    pendingStart = routine
                } else {
                    store.startWorkout(from: routine)
                }
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: routine.exercises.count)
    }

    private func stat(_ value: String, label: LocalizedStringKey) -> some View {
        VStack(spacing: Spacing.xxs) {
            Text(value)
                .font(AppFont.scaled(24, weight: .medium))
                .foregroundStyle(AppColor.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            Text(label)
                .font(AppFont.scaled(11, weight: .semibold))
                .tracking(0.6)
                .textCase(.uppercase)
                .foregroundStyle(AppColor.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func slotList(_ routine: Routine) -> some View {
        List {
            ForEach(routine.exercises.sorted { $0.index < $1.index }) { slot in
                RoutineSlotRow(
                    exercise: library.lookup(id: slot.exerciseID),
                    name: name(of: slot.exerciseID),
                    detail: detail(of: slot.exerciseID),
                    note: machineNotes[slot.exerciseID],
                    sets: slot.targetSets,
                    reps: slot.targetReps,
                    onEditTargets: { editingTargets = slot }
                )
                .listRowInsets(EdgeInsets(
                    top: Spacing.xxs,
                    leading: Spacing.screenPadding,
                    bottom: Spacing.xxs,
                    trailing: Spacing.screenPadding
                ))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                // Swipe left for Swap beside Delete, as the session builder
                // swipes to swap; long-press and VoiceOver get the same.
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        remove(slotID: slot.id, in: routine)
                    }
                    Button("Swap", systemImage: "arrow.triangle.2.circlepath") {
                        swappingSlot = slot
                    }
                    .tint(AppColor.accentPrimary)
                }
                .contextMenu {
                    Button { swappingSlot = slot } label: {
                        Label("Swap exercise", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .accessibilityAction(named: Text("Swap exercise")) { swappingSlot = slot }
            }
            .onMove { source, destination in
                store.save(RoutineEditEngine.movingSlots(
                    in: routine, fromOffsets: source, toOffset: destination
                ))
            }
            .onDelete { offsets in
                remove(at: offsets, in: routine)
            }

            addExerciseButton
                .listRowInsets(EdgeInsets(
                    top: Spacing.sm,
                    leading: Spacing.screenPadding,
                    bottom: Spacing.xxxl,
                    trailing: Spacing.screenPadding
                ))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
    }

    private var addExerciseButton: some View {
        GlassButton(title: "Add exercise", icon: "plus", style: .secondary, isFullWidth: true) {
            addingExercise = true
        }
    }

    private var emptyState: some View {
        VStack(spacing: Spacing.lg) {
            EmptyStateView(
                icon: "figure.strengthtraining.traditional",
                title: "Add your first exercise",
                message: "Pick the lifts you want in this session and set what you're aiming for. You can reorder them any time.",
                action: .init(title: "Add exercise", icon: "plus") { addingExercise = true }
            )
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.screenPadding)
    }

    private var overflowMenu: some View {
        Menu {
            Button {
                nameDraft = routine?.name ?? ""
                renaming = true
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            // "Add exercise" already sits under the list; delete lives
            // here too so the editor isn't a dead end for it.
            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                Label("Delete routine", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(AppFont.scaled(16, weight: .semibold))
        }
        .accessibilityLabel("Routine options")
    }

    // MARK: - Edits

    private func add(_ exercise: Exercise) {
        guard let routine else { return }
        Haptics.selection()
        store.save(RoutineEditEngine.appending(exerciseID: exercise.id, to: routine))
    }

    private func remove(slotID: UUID, in routine: Routine) {
        let ordered = routine.exercises.sorted { $0.index < $1.index }
        guard let index = ordered.firstIndex(where: { $0.id == slotID }) else { return }
        remove(at: IndexSet(integer: index), in: routine)
    }

    private func remove(at offsets: IndexSet, in routine: Routine) {
        let ordered = routine.exercises.sorted { $0.index < $1.index }
        var updated = routine
        for index in offsets {
            guard ordered.indices.contains(index) else { continue }
            updated = RoutineEditEngine.removingSlot(id: ordered[index].id, from: updated)
        }
        store.save(updated)
        let removed = offsets.filter { ordered.indices.contains($0) }.map { ordered[$0] }
        guard !removed.isEmpty else { return }
        lastEdit = UndoableEdit(
            before: routine.exercises,
            after: updated.exercises,
            message: removed.count == 1
                ? LocalizedStringResource(
                    "Removed from routine: \(name(of: removed[0].exerciseID))",
                    comment: "Undo toast after swiping an exercise out of a routine. The value is the exercise name."
                )
                : LocalizedStringResource(
                    "\(removed.count) exercises removed",
                    comment: "Undo toast after removing several exercises from a routine at once."
                )
        )
        undoToastID += 1
        isUndoShowing = true
    }

    /// The next-best lifts for a slot, ranked as in the session builder and
    /// the workout: the user's kit and level, never one already planned.
    private func alternatives(for slot: RoutineExercise) -> [SessionBuilderEngine.Alternative] {
        SessionBuilderEngine.alternatives(
            for: slot.exerciseID,
            taken: Set(routine?.exercises.map(\.exerciseID) ?? []),
            equipment: EquipmentProfileStore.shared.current,
            experience: ProgramRequest(profile: dataStore.profile, experienceRaw: storedExperience).experience,
            familiar: Set(dataStore.finishedWorkoutHistory().flatMap { $0.exercises.map(\.exerciseID) }),
            catalog: library.bundled
        )
    }

    /// Puts the pick in the slot with its sets, rest and superset kept,
    /// and offers the same Undo toast as a removal.
    private func swap(_ slot: RoutineExercise, to exercise: Exercise) {
        guard let routine else { return }
        let updated = SessionBuilderEngine.swapping(
            slotID: slot.id, to: exercise.id, in: routine, catalog: library.bundled
        )
        Haptics.impact(.light)
        AppAnimation.with(AppAnimation.springSnappy) { store.save(updated) }
        lastEdit = UndoableEdit(
            before: routine.exercises,
            after: updated.exercises,
            message: LocalizedStringResource(
                "Swapped to \(name(of: exercise.id))",
                comment: "Undo toast after swapping an exercise in a routine. The value is the new exercise name."
            )
        )
        undoToastID += 1
        isUndoShowing = true
    }

    /// Puts the removed or swapped exercises back, unless the list has changed since,
    /// so an Undo never writes over a later edit.
    private func undoRemove() {
        // `lastEdit` stays set so the toast keeps its text while it leaves;
        // the Set check stops a second Undo.
        guard let lastEdit, var current = routine else { return }
        guard Set(current.exercises) == Set(lastEdit.after) else { return }
        current.exercises = lastEdit.before
        store.save(current)
        Haptics.impact(.light)
    }

    private func updateTargets(slotID: UUID, sets: Int, reps: Int, restSeconds: Int?) {
        guard let routine else { return }
        var updated = RoutineEditEngine.updatingTargets(
            slotID: slotID, sets: sets, reps: reps, in: routine
        )
        if let index = updated.exercises.firstIndex(where: { $0.id == slotID }) {
            updated.exercises[index].restSeconds = restSeconds
        }
        store.save(updated)
    }

    // MARK: - Library lookups

    private func name(of exerciseID: String) -> String {
        library.displayName(for: exerciseID)
    }

    private func detail(of exerciseID: String) -> String {
        guard let exercise = library.lookup(id: exerciseID) else { return String(localized: "Not in your library") }
        return [exercise.muscleGroup.displayName, exercise.equipmentKind.displayName]
            .joined(separator: " · ")
    }
}

// MARK: - Slot row

/// One exercise slot. The trailing "5 × 5" pill is the target editor's
/// entry point — a full-width tap target for the row itself would fight
/// the drag handle that edit mode puts on every row here.
private struct RoutineSlotRow: View {
    let exercise: Exercise?
    let name: String
    let detail: String
    /// The last saved machine setting; nil hides the line.
    let note: String?
    let sets: Int
    let reps: Int
    let onEditTargets: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// At accessibility sizes the picture goes and the target pill drops
    /// under the name, so the name gets the full width instead of
    /// breaking mid-word in a narrow column.
    private var isStacked: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.md))
        layout {
            if !isStacked {
                ExerciseImageView(exercise: exercise)
                    .frame(width: 44, height: 44)
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(name)
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(AppFont.scaled(11))
                    .foregroundStyle(AppColor.textSecondary)
                    .lineLimit(2)
                if let note {
                    Label(note, systemImage: "slider.horizontal.3")
                        .font(AppFont.scaled(11))
                        .foregroundStyle(AppColor.textSecondary)
                        .lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)

            if !isStacked { Spacer(minLength: 0) }

            Button(action: onEditTargets) {
                Text("\(sets) × \(reps)")
                    .font(AppFont.scaled(13, weight: .bold))
                    .foregroundStyle(AppColor.accentInkOnWash)
                    .fixedSize()
                    .padding(.horizontal, Spacing.md)
                    .frame(minHeight: Spacing.minimumHitTarget)
                    .background(Capsule().fill(AppColor.accentPrimary.opacity(0.15)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(name) target: ^[\(sets) set](inflect: true) of ^[\(reps) rep](inflect: true)"))
            .accessibilityHint("Opens the set and rep picker")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .insetRowBackground()
    }
}

// MARK: - Target sheet

/// Sets × reps and rest for one slot. A sheet rather than inline
/// steppers: steppers on every row turn a six-exercise routine into twelve
/// tiny targets stacked beside a drag handle.
private struct RoutineTargetSheet: View {
    let exerciseName: String
    @State private var sets: Int
    @State private var reps: Int
    /// Nil keeps the routine / training-preferences default.
    @State private var restSeconds: Int?
    /// What "Default" resolves to, shown so the choice isn't blind.
    let defaultRestSeconds: Int
    let onSave: (_ sets: Int, _ reps: Int, _ restSeconds: Int?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The common set × rep schemes, one tap each instead of two steppers.
    private static let schemes: [(sets: Int, reps: Int)] = [(3, 8), (3, 10), (3, 12), (4, 6), (5, 5)]

    init(
        exerciseName: String,
        sets: Int,
        reps: Int,
        restSeconds: Int?,
        defaultRestSeconds: Int,
        onSave: @escaping (_ sets: Int, _ reps: Int, _ restSeconds: Int?) -> Void
    ) {
        self.exerciseName = exerciseName
        self._sets = State(initialValue: sets)
        self._reps = State(initialValue: reps)
        self._restSeconds = State(initialValue: restSeconds)
        self.defaultRestSeconds = defaultRestSeconds
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    schemePresets
                    GlassCard {
                        VStack(spacing: Spacing.lg) {
                            Stepper(value: $sets, in: RoutineEditEngine.targetSets) {
                                field("Sets", value: "\(sets)")
                                    .appAnimation(AppAnimation.springSnappy, value: sets)
                            }
                            .appSensoryFeedback(.selection, trigger: sets)
                            Divider().background(AppColor.glassBorder)
                            Stepper(value: $reps, in: RoutineEditEngine.targetReps) {
                                field("Reps", value: "\(reps)")
                                    .appAnimation(AppAnimation.springSnappy, value: reps)
                            }
                            .appSensoryFeedback(.selection, trigger: reps)
                            Divider().background(AppColor.glassBorder)
                            restPicker
                        }
                    }

                    Text("Starting this routine seeds ^[\(sets) empty set](inflect: true), each aiming for ^[\(reps) rep](inflect: true) at the weight you last lifted.")
                        .font(AppFont.scaled(13))
                        .foregroundStyle(AppColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Spacing.screenPadding)
            }
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle(exerciseName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        onSave(sets, reps, restSeconds)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .liquidGlassPresentation(detents: detents)
    }

    /// At accessibility text sizes the steppers, rest picker and note
    /// don't fit in half a screen, so the sheet opens full height.
    private var detents: Set<PresentationDetent> {
        dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large]
    }

    private var restPicker: some View {
        HStack {
            Text("Rest")
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
            Spacer(minLength: 0)
            Picker("Rest", selection: $restSeconds) {
                Text("Default (\(RestTimeOptions.label(for: defaultRestSeconds)))").tag(Int?.none)
                ForEach(RestTimeOptions.choices(including: restSeconds), id: \.self) { seconds in
                    Text(RestTimeOptions.label(for: seconds)).tag(Int?.some(seconds))
                }
            }
            .pickerStyle(.menu)
            .tint(AppColor.accentLight)
            .labelsHidden()
        }
        .frame(minHeight: Spacing.minimumHitTarget)
    }

    private var schemePresets: some View {
        FlowLayout(spacing: Spacing.sm) {
            ForEach(Self.schemes.indices, id: \.self) { index in
                let scheme = Self.schemes[index]
                GlassChip(
                    "\(scheme.sets) × \(scheme.reps)",
                    isSelected: sets == scheme.sets && reps == scheme.reps
                ) {
                    AppAnimation.with(AppAnimation.springSnappy) {
                        sets = scheme.sets
                        reps = scheme.reps
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func field(_ label: LocalizedStringKey, value: String) -> some View {
        HStack {
            Text(label)
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
            Spacer(minLength: 0)
            Text(value)
                .font(AppFont.scaled(24, weight: .medium))
                .foregroundStyle(AppColor.accentLight)
                .contentTransition(.numericText())
        }
    }
}

#Preview("Routine builder") {
    NavigationStack {
        RoutineBuilderView(routineID: UUID())
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
