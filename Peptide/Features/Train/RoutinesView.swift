import SwiftUI

/// The routine library — the Train tab's answer to "what am I doing
/// today?". Cards are a `List` rather than the usual `LazyVStack` so
/// drag-to-reorder, swipe-to-delete and their VoiceOver equivalents come
/// from the system instead of being re-implemented on a stack; the row
/// chrome is still `RoutineCard`, so it reads as the same surface.
struct RoutinesView: View {
    /// The Train tab's navigation path, so creating a routine can push
    /// straight into its builder instead of leaving the user to find the
    /// empty row they just made.
    @Binding var path: [TrainNavigation]

    @State private var store = RoutineStore.shared
    @Environment(DataStore.self) private var dataStore
    @State private var library = ExerciseLibrary.shared
    /// Library lookups resolved off the render path — see `RoutineSummary`.
    @State private var summaries: [RoutineSummary] = []
    @State private var renaming: Routine?
    @State private var renameText: String = ""
    @State private var pendingDeletion: Routine?
    @State private var pendingStart: Routine?
    @State private var buildingProgram = false

    /// The rest the timer runs for a slot and routine that set none.
    private var defaultRestSeconds: Int {
        dataStore.profile.trainingPreferences?.restTimerDefault ?? RoutineSeedEngine.fallbackRestSeconds
    }

    var body: some View {
        Group {
            if store.routines.isEmpty {
                emptyState
                    .transition(.opacity)
            } else {
                routineList
                    .transition(.opacity)
            }
        }
        .appAnimation(AppAnimation.springSmooth, value: store.routines.isEmpty)
        .pageBackground()
        .toolbar {
            if !store.routines.isEmpty {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
            }
        }
        .task {
            await library.load()
            store.load()
            // Explicit rebuild as well as the .task(id:) below: if the
            // library finishes loading after an unchanged routine list,
            // nothing else would resolve the exercise names.
            rebuildSummaries()
        }
        .task(id: store.routines) { rebuildSummaries() }
        // The estimates lean on the default rest, so a change in Settings
        // re-times every card, as the builder's header does.
        .onChange(of: defaultRestSeconds) { rebuildSummaries() }
        .onAppear { store.discardAbandonedDrafts() }
        .alert("Rename routine", isPresented: renameBinding) {
            TextField("Routine name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                if let routine = renaming {
                    store.rename(id: routine.id, to: renameText)
                }
                renaming = nil
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert(
            "Delete routine?",
            isPresented: deleteBinding,
            presenting: pendingDeletion
        ) { routine in
            Button("Cancel", role: .cancel) { pendingDeletion = nil }
            Button("Delete", role: .destructive) {
                AppAnimation.with(AppAnimation.springSnappy) { store.delete(id: routine.id) }
                pendingDeletion = nil
            }
        } message: { routine in
            Text("\"\(routine.name)\" will be removed. Workouts you already logged from it are kept.")
        }
        .confirmingRoutineStart(pending: $pendingStart) { store.startWorkout(from: $0) }
        .sheet(isPresented: $buildingProgram) {
            ProgramBuilderSheet { routines in
                AppAnimation.with(AppAnimation.springSnappy) { store.add(routines) }
            }
        }
    }

    // MARK: - List

    private var routineList: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.sm) {
                    newRoutineButton
                    buildProgramButton
                }
                VStack(spacing: Spacing.sm) {
                    newRoutineButton
                    buildProgramButton
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.bottom, Spacing.sm)

            List {
                ForEach(Array(summaries.enumerated()), id: \.element.id) { index, summary in
                    RoutineCard(
                        summary: summary,
                        onOpen: { open(summary.routine.id) },
                        onStart: { start(summary.routine) }
                    )
                    .staggeredAppear(index: index)
                    .listRowInsets(EdgeInsets(
                        top: Spacing.xs,
                        leading: Spacing.screenPadding,
                        bottom: Spacing.xs,
                        trailing: Spacing.screenPadding
                    ))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .contextMenu { menu(for: summary.routine) }
                    // No destructive role: the alert confirms first, and the
                    // role would start List's row-removal animation early.
                    .swipeActions(edge: .trailing) {
                        Button {
                            pendingDeletion = summary.routine
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .tint(AppColor.destructive)
                    }
                }
                .onMove { source, destination in
                    store.move(fromOffsets: source, toOffset: destination)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            .collapsesTrainTitle()
        }
        .padding(.top, Spacing.xs)
    }

    private var newRoutineButton: some View {
        GlassButton(title: "New routine", icon: "plus", style: .secondary, isFullWidth: true) {
            open(store.createDraft().id)
        }
    }

    private var buildProgramButton: some View {
        GlassButton(title: "Create a program", icon: "calendar", style: .secondary, isFullWidth: true) {
            buildingProgram = true
        }
    }

    @ViewBuilder
    private func menu(for routine: Routine) -> some View {
        Button {
            open(routine.id)
        } label: {
            Label("Edit", systemImage: "square.and.pencil")
        }
        Button {
            renameText = routine.name
            renaming = routine
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        Button {
            if let copy = store.duplicate(id: routine.id) {
                Haptics.success()
                open(copy.id)
            }
        } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }
        Button(role: .destructive) {
            pendingDeletion = routine
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: Spacing.lg) {
                EmptyStateView(
                    icon: "list.bullet.rectangle.portrait.fill",
                    title: "No routines yet",
                    message: "Save your lifts once — start every session in one tap.",
                    action: .init(title: "New routine", icon: "plus") {
                        open(store.createDraft().id)
                    }
                )

                // Secondary: the empty state's "New routine" is the one
                // painted action here.
                GlassButton(title: "Create a program", icon: "calendar", style: .secondary, isFullWidth: true) {
                    buildingProgram = true
                }

                StarterRoutineSuggestions { create(from: $0) }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.lg)
            .padding(.bottom, Spacing.xxxl)
        }
        .collapsesTrainTitle()
    }

    // MARK: - Actions

    private func create(from template: RoutineTemplate) {
        open(store.create(name: template.name, exercises: template.makeExercises()).id)
    }

    /// "New routine" saves an empty routine before pushing its builder.
    /// Coming back here without adding an exercise or renaming it
    /// shouldn't leave that empty card behind.
    private func open(_ id: UUID) {
        path.append(.routineBuilder(id))
    }

    private func start(_ routine: Routine) {
        if WorkoutSessionService.shared.activeSession != nil {
            pendingStart = routine
        } else {
            store.startWorkout(from: routine)
        }
    }

    private func rebuildSummaries() {
        summaries = store.routines.map { routine in
            RoutineSummary.make(routine: routine, defaultRestSeconds: defaultRestSeconds) { library.lookup(id: $0) }
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })
    }
}

// MARK: - Start guard

/// Asks before a routine replaces a workout that's still in progress.
/// Starting one silently deleted the running session — invisible while
/// the workout covered the screen, reachable once it could be minimized.
struct RoutineStartConfirmation: ViewModifier {
    @Binding var pending: Routine?
    let start: (Routine) -> Void

    @Environment(\.resumeActiveWorkout) private var resumeActiveWorkout

    func body(content: Content) -> some View {
        content.alert(
            "You have a workout in progress",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { routine in
            Button("Resume") {
                pending = nil
                resumeActiveWorkout()
            }
            Button("Discard and start new", role: .destructive) {
                pending = nil
                WorkoutSessionService.shared.discardWorkout()
                start(routine)
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: { routine in
            Text("Starting \"\(routine.name)\" discards the current workout and everything logged in it.")
        }
    }
}

extension View {
    /// Pair with a start action that sets `pending` instead of starting
    /// when `WorkoutSessionService.shared.activeSession` is non-nil.
    func confirmingRoutineStart(
        pending: Binding<Routine?>,
        start: @escaping (Routine) -> Void
    ) -> some View {
        modifier(RoutineStartConfirmation(pending: pending, start: start))
    }
}

#Preview("Routines") {
    @Previewable @State var path: [TrainNavigation] = []
    NavigationStack(path: $path) {
        RoutinesView(path: $path)
            .navigationTitle("Train")
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
