import SwiftUI

/// The reference's logging and rest screens are two states of this one view.
/// All mutations go through the existing session service.
struct WorkoutFocusView: View {
    let session: WorkoutSession
    let unit: MeasurementUnit
    let onAddExercise: () -> Void
    let onFinish: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(DataStore.self) private var dataStore
    @State private var service = WorkoutSessionService.shared
    @State private var library = ExerciseLibrary.shared
    @State private var detailExercise: Exercise?
    @AppStorage("experienceLevel") private var storedExperience = "beginner"
    /// Next-best lifts for the current exercise, best first; worked out
    /// when the exercise changes, not on every render.
    @State private var swaps: [SessionBuilderEngine.Alternative] = []
    /// Set by a swap: until the new lift's first set is logged (or the user
    /// moves on), the swap pill offers to take it back.
    @State private var undoOffer: UndoOffer?
    /// The screen's height without the keyboard, so raising the decimal
    /// pad never resizes the artwork under the user's finger.
    @State private var availableHeight: CGFloat = 0

    private var entry: WorkoutExerciseEntry? { session.selectedExercise }
    private var defaultRestSeconds: Int { dataStore.profile.trainingPreferences?.restTimerDefault ?? RoutineSeedEngine.fallbackRestSeconds }
    private var exercise: Exercise? { entry.flatMap { library.lookup(id: $0.exerciseID) } }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.md) {
                adjustmentBanner
                if let entry {
                    WorkoutProgressHeader(session: session, unit: unit) { exerciseID in
                        service.previousSessionSets(forExerciseID: exerciseID)
                    }
                    .padding(.top, Spacing.sm)
                    WorkoutExerciseHero(exercise: exercise)
                        .id(exercise?.id)
                        .transition(.opacity)
                        .frame(height: heroHeight(available: availableHeight))
                        .appAnimation(AppAnimation.quick, value: exercise?.id)
                        .padding(.top, Spacing.sm)
                    exerciseStrip
                    setPanel(entry)
                    WorkoutMuscleProgressCard(session: session)
                } else {
                    EmptyStateView(
                        icon: "dumbbell", title: "Your workout starts here",
                        message: "Choose your first exercise to start logging sets.",
                        action: .init(title: "Add exercise", icon: "plus", perform: onAddExercise)
                    )
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.bottom, Spacing.xxl)
        }
        // Measured outside the keyboard's safe area; the scroll view itself
        // still avoids the keyboard, so a focused field scrolls into view.
        .background {
            Color.clear
                .ignoresSafeArea(.keyboard)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { availableHeight = $0 }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppColor.background.ignoresSafeArea())
        .task { await library.load() }
        .task(id: SwapKey(exerciseID: entry?.exerciseID, isLoaded: !library.bundled.isEmpty)) { refreshSwaps() }
        .sheet(item: $detailExercise) { exercise in
                NavigationStack {
                    ExerciseDetailView(exerciseID: exercise.id)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { detailExercise = nil }
                            }
                        }
                }
        }
    }

    @ViewBuilder
    private var adjustmentBanner: some View {
        if let proposed = service.proposedAdjustment {
            let applied = service.activeAdjustment != nil
            TrainingAdjustmentBanner(
                adjustment: proposed, readiness: service.readiness.reason, deload: service.deload,
                isApplied: applied
            ) {
                service.useNormalSuggestions(applied)
            }
            .padding(.top, Spacing.sm)
        }
    }

    /// A typical phone's height without the keyboard, standing in until
    /// the first measurement lands so the artwork doesn't open at its floor
    /// and jump.
    private static let unmeasuredHeight: CGFloat = 760

    private func heroHeight(available: CGFloat) -> CGFloat {
        if dynamicTypeSize.isAccessibilitySize { return 120 }
        let height = available > 0 ? available : Self.unmeasuredHeight
        // Completing a set must not resize the artwork and move the next tap.
        return max(120, min(210, height * 0.26))
    }

    private var exerciseStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.md) {
                    ForEach(session.exercises) { item in
                        exerciseButton(item)
                            .id(item.id)
                    }
                    GlassIconButton(icon: "plus", accessibilityLabel: "Add exercise", action: onAddExercise)
                }
                // Scrolls edge to edge, but rests with the first lift on
                // the screen gutter, in line with the artwork and the panel.
                .padding(.vertical, Spacing.xs)
                .padding(.horizontal, Spacing.screenPadding)
            }
            .padding(.horizontal, -Spacing.screenPadding)
            .onChange(of: entry?.id, initial: true) { _, id in
                guard let id else { return }
                AppAnimation.with(AppAnimation.springSnappy) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func exerciseButton(_ item: WorkoutExerciseEntry) -> some View {
        let exercise = library.lookup(id: item.exerciseID)
        let selected = entry?.id == item.id
        let complete = item.workingSetsDone
        let working = item.sets.filter { !$0.isWarmup }
        let workingDone = working.filter(\.completed).count
        // The ring fills set by set, so a half-done lift reads as half done.
        let progress = working.isEmpty ? 0 : Double(workingDone) / Double(working.count)
        return Button {
            service.selectExercise(item.id)
            Haptics.selection()
        } label: {
            ExerciseImageView(
                exercise: exercise
            )
            .frame(width: 56, height: 56)
            .clipShape(Circle())
            .padding(Spacing.xs)
            .background(Circle().fill(AppColor.surfaceElevated))
            .overlay(Circle().stroke(selected ? AppColor.accentPrimary : AppColor.glassBorder, lineWidth: selected ? 3 : 1))
            .overlay(
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(AppColor.success, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            )
            .overlay(alignment: .bottomTrailing) {
                if complete {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(AppColor.onAccent, AppColor.accentFill)
                        .background(Circle().fill(AppColor.surfaceElevated))
                        .symbolEffect(.bounce, value: complete)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .appAnimation(AppAnimation.springBouncy, value: complete)
            .appAnimation(AppAnimation.springSnappy, value: selected)
            .appAnimation(AppAnimation.springSnappy, value: progress)
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityLabel(Text(library.displayName(for: item.exerciseID)))
        .accessibilityValue(complete ? Text("status.complete") : Text("Sets done: \(workingDone) of \(working.count)"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        // Any lift in the session, not just the current one, is a long
        // press away from its animation and steps.
        .contextMenu {
            if let exercise {
                Button("How to do it", systemImage: "info.circle") { detailExercise = exercise }
            }
        }
    }

    private var exerciseTitle: some View {
        Text(exercise?.name ?? String(localized: "Unknown exercise"))
            .font(AppFont.title3)
            .foregroundStyle(AppColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var howToButton: some View {
        Button { detailExercise = exercise } label: {
            pill("How to do it", systemImage: "info.circle")
        }
        .buttonStyle(ScalePressStyle())
        .disabled(exercise == nil)
    }

    // MARK: - Swapping

    private struct SwapKey: Equatable {
        let exerciseID: String?
        let isLoaded: Bool
    }

    private struct UndoOffer {
        let entryID: UUID
        let replacedID: String
        let replacedName: String
        let at = Date()
    }

    private func exerciseActions(_ entry: WorkoutExerciseEntry) -> some View {
        HStack(spacing: Spacing.sm) {
            swapControl(entry)
            howToButton
        }
    }

    /// Tap swaps to the next-best lift for the same muscle; touch and hold
    /// lists the others. Right after a swap, tap takes it back instead,
    /// until a set of the new lift is logged. Hidden once every working
    /// set is done: nothing is left to move. It stays in its slot either
    /// way, so nothing below it moves.
    @ViewBuilder
    private func swapControl(_ entry: WorkoutExerciseEntry) -> some View {
        let undo = undoOffer.flatMap { $0.entryID == entry.id && service.canUndoSwap ? $0 : nil }
        if undo != nil || (!swaps.isEmpty && entry.sets.contains(where: { !$0.completed && !$0.isWarmup })) {
            Menu {
                if let undo {
                    Section("Swapped from \(undo.replacedName)") {
                        Button("Undo swap", systemImage: "arrow.uturn.backward") { takeBack(undo) }
                    }
                }
                // Undo is the one way back, so the replaced lift isn't listed twice.
                let others = swaps.filter { $0.id != undo?.replacedID }
                if let best = others.first {
                    Section("Best match") {
                        Button(library.displayName(for: best.id)) { swap(entry, to: best.id) }
                    }
                }
                ForEach(SessionBuilderEngine.Alternative.Match.allCases.reversed(), id: \.self) { match in
                    let group = others.dropFirst().filter { $0.match == match }
                    if !group.isEmpty {
                        Section(match.title) {
                            ForEach(group, id: \.id) { alternative in
                                Button(library.displayName(for: alternative.id)) { swap(entry, to: alternative.id) }
                            }
                        }
                    }
                }
            } label: {
                if undo != nil {
                    // Accent while the swap can still be taken back.
                    pill("Undo swap", systemImage: "arrow.uturn.backward", tint: AppColor.accentPrimary)
                } else {
                    pill("Swap", systemImage: "arrow.triangle.2.circlepath")
                }
            } primaryAction: {
                if let undo { takeBack(undo) } else if let best = swaps.first { swap(entry, to: best.id) }
            }
            .menuStyle(.button)
            .buttonStyle(ScalePressStyle())
            .accessibilityHint(hint(undo: undo))
            .contentTransition(.opacity)
        }
    }

    private func hint(undo: UndoOffer?) -> Text {
        if let undo { return Text("Swaps back to \(undo.replacedName). Touch and hold for other exercises.") }
        let best = swaps.first.map { library.displayName(for: $0.id) } ?? ""
        return Text("Swaps to \(best). Touch and hold for other exercises.")
    }

    private func takeBack(_ undo: UndoOffer) {
        // Absorbs the second tap of a quick double tap on Swap.
        guard Date().timeIntervalSince(undo.at) > 0.5 else { return }
        Haptics.impact(.light)
        AppAnimation.with(AppAnimation.springSnappy) {
            service.undoSwap()
            undoOffer = nil
        }
    }

    private func pill(_ title: LocalizedStringKey, systemImage: String, tint: Color = AppColor.textPrimary) -> some View {
        Label(title, systemImage: systemImage)
            .font(AppFont.chipText)
            .foregroundStyle(tint)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .glassControl(.capsule, interactive: false)
            .fixedSize()
            .minimumHitArea()
    }

    private func swap(_ entry: WorkoutExerciseEntry, to exerciseID: String) {
        guard let exercise = library.lookup(id: exerciseID) else { return }
        Haptics.impact(.medium)
        let replacedName = library.displayName(for: entry.exerciseID)
        AppAnimation.with(AppAnimation.springSnappy) {
            service.swapExercise(entryID: entry.id, to: exercise)
            undoOffer = service.activeSession?.selectedExercise.map {
                UndoOffer(entryID: $0.id, replacedID: entry.exerciseID, replacedName: replacedName)
            }
        }
    }

    private func refreshSwaps() {
        guard let entry else { swaps = []; return }
        swaps = SessionBuilderEngine.alternatives(
            for: entry.exerciseID,
            taken: Set(session.exercises.map(\.exerciseID)),
            equipment: EquipmentProfileStore.shared.current,
            experience: ProgramRequest(profile: dataStore.profile, experienceRaw: storedExperience).experience,
            familiar: Set(dataStore.finishedWorkoutHistory().flatMap { $0.exercises.map(\.exerciseID) }),
            catalog: library.bundled
        )
    }

    private func setPanel(_ entry: WorkoutExerciseEntry) -> some View {
        let hints = PreviousSetEngine.hints(
            for: entry.sets, previous: service.previousSessionSets(forExerciseID: entry.exerciseID)
        )
        return VStack(alignment: .leading, spacing: Spacing.sm) {
            // Name and pill share a row while both fit whole; a long name or
            // a large text size puts the pill on its own line under it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    exerciseTitle
                    Spacer(minLength: Spacing.xs)
                    exerciseActions(entry)
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    exerciseTitle
                    exerciseActions(entry)
                }
            }
            if let letter = session.supersetLetter(for: entry.id) {
                Label(supersetCaption(letter: letter, entryID: entry.id), systemImage: "link")
                    .font(AppFont.caption2.weight(.semibold))
                    .foregroundStyle(AppColor.accentPrimary)
            }
            statusHeader(entry)
            Divider()
            if let progression = service.progression(for: entry) {
                ProgressionHint(
                    suggestion: progression, unit: unit,
                    canApply: ProgressionEngine.isPending(progression, in: entry.sets)
                ) {
                    service.applyProgression(toExerciseEntryID: entry.id)
                }
            }
            if exercise?.equipmentKind == .dumbbell {
                Text("Weight per dumbbell · Reps")
                    .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
            } else {
                Text("Weight · Reps").font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
            }
            if let bar = exercise?.equipmentKind.bar, let set = entry.setToLoad, set.isWholeBarLoad {
                PlateLoadStrip(weightKg: set.weightKg, unit: unit, bar: bar)
            }
            VStack(spacing: 0) {
                ForEach(entry.sets) { set in
                    SetEditorRow(
                        set: Binding(
                            get: { service.currentSet(id: set.id, inExerciseEntryID: entry.id) ?? set },
                            set: { service.updateSet($0, inExerciseEntryID: entry.id) }
                        ),
                        previousSet: hints[set.id], displayNumber: entry.workingNumber(of: set), unit: unit,
                        onDelete: { service.removeSet(setID: set.id, fromExerciseEntryID: entry.id) },
                        focusStyle: true, isCurrent: entry.nextSetToDo?.id == set.id,
                        isPaused: session.isPaused,
                        stepKg: service.incrementKg(forExerciseID: entry.exerciseID),
                        bar: exercise?.equipmentKind.bar
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .appAnimation(AppAnimation.springSnappy, value: entry.sets.count)
            ViewThatFits(in: .horizontal) {
                HStack {
                    addSetButton(entry).fixedSize()
                    Spacer()
                    restMenu(entry).fixedSize()
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    addSetButton(entry)
                    restMenu(entry)
                }
            }
            .font(AppFont.callout)
            Group {
                if exerciseDone(entry) && session.focus?.rest == nil {
                    if let next = session.nextPendingSet(after: entry.id) {
                        GlassButton(title: "Next exercise", icon: "arrow.right", isFullWidth: true) {
                            Haptics.selection()
                            service.selectExercise(next.entry)
                        }
                    } else if session.completedSetCount > 0 {
                        // The last set is in: finishing is the one thing
                        // left, so it gets the painted CTA.
                        PrimaryCTAButton(title: "Finish workout", icon: "checkmark", action: onFinish)
                    } else {
                        Text("Log a working set to finish")
                            .font(AppFont.callout).foregroundStyle(AppColor.textSecondary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .appAnimation(AppAnimation.springSnappy, value: exerciseDone(entry))
            .onChange(of: DoneState(entryID: entry.id, done: exerciseDone(entry))) { old, new in
                // Selecting an already-finished exercise isn't a completion.
                if old.entryID == new.entryID, !old.done, new.done { Haptics.success() }
            }
            Divider()
            WorkoutFocusMetrics(session: session, unit: unit)
            // Skipping the last planned sets is common; finishing then
            // shouldn't hide two taps deep in the toolbar menu.
            if session.completedSetCount > 0 && !showsFinishCTA(entry) {
                GlassButton(
                    title: session.nextPendingSet(after: entry.id) == nil ? "Finish workout" : "Finish early",
                    icon: "flag.checkered", style: .ghost, isFullWidth: true, action: onFinish
                )
                .accessibilityIdentifier("focus-finish-workout")
            }
        }
        .padding(Spacing.xl)
        .foregroundStyle(AppColor.textPrimary)
        .background(AppColor.surfaceElevated, in: RoundedRectangle(cornerRadius: Spacing.sheetCornerRadius, style: .continuous))
    }

    private func addSetButton(_ entry: WorkoutExerciseEntry) -> some View {
        Button {
            Haptics.impact(.light)
            service.addSet(toExerciseID: entry.id)
        } label: {
            Label("Add set", systemImage: "plus").minimumHitArea()
        }
    }

    private func restMenu(_ entry: WorkoutExerciseEntry) -> some View {
        RestTimeMenu(overrideSeconds: entry.restSeconds, defaultSeconds: defaultRestSeconds) { seconds in
            service.setRestSeconds(seconds, forExerciseEntryID: entry.id)
        }
        .minimumHitArea()
    }

    /// The painted "Finish workout" above, shown once every set is logged.
    private func showsFinishCTA(_ entry: WorkoutExerciseEntry) -> Bool {
        exerciseDone(entry) && session.focus?.rest == nil
            && session.nextPendingSet(after: entry.id) == nil && session.completedSetCount > 0
    }

    /// "Superset A · with Incline Dumbbell Press".
    private func supersetCaption(letter: String, entryID: UUID) -> String {
        let partners = session.supersetPartners(of: entryID)
            .map { library.displayName(for: $0.exerciseID) }
            .formatted(.list(type: .and))
        return String(localized: "Superset \(letter) · with \(partners)")
    }

    private func statusHeader(_ entry: WorkoutExerciseEntry) -> some View {
        // Reserve the same height at ordinary sizes; allow natural reflow at
        // accessibility sizes. Only status content transitions, never the rows.
        ZStack(alignment: .topLeading) {
          Group {
            if session.isPaused {
              VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Workout paused").font(AppFont.title2)
                Text("Resume when you are ready. Your sets are saved.")
                    .font(AppFont.callout).foregroundStyle(AppColor.textSecondary)
                GlassButton(title: "Resume workout", icon: "play.fill", isFullWidth: true) {
                    service.togglePause()
                }
              }
            } else if let rest = session.focus?.rest {
                WorkoutFocusRestHeader(
                    rest: rest, target: restTitle(rest),
                    onSkip: { Haptics.selection(); service.skipRest() },
                    onAdjust: { Haptics.selection(); service.adjustRest(by: $0) },
                    onUndo: { Haptics.selection(); service.undoRestSourceSet() }
                )
            } else {
              VStack(alignment: .leading, spacing: Spacing.sm) {
                Text(Self.progressTitle(entry)).font(AppFont.statValueSmall)
                    .foregroundStyle(AppColor.textPrimary)
                    // "Set 2 of 4" rolls to "Set 3 of 4" instead of snapping.
                    .contentTransition(.numericText())
                    .appAnimation(AppAnimation.quick, value: Self.progressTitle(entry))
                // Taught once: after the first logged set it's known.
                if session.completedSetCount == 0 {
                    Text("Check a set when you finish. Tap its check again to undo.")
                        .font(AppFont.subheadline).foregroundStyle(AppColor.textSecondary)
                }
              }
            }
          }
          .transition(.opacity)
        }
        .frame(maxWidth: .infinity, minHeight: dynamicTypeSize.isAccessibilitySize ? nil : 148, alignment: .topLeading)
        .appAnimation(AppAnimation.quick, value: session.focus?.rest == nil)
        .appAnimation(AppAnimation.quick, value: session.isPaused)
    }

    private func exerciseDone(_ entry: WorkoutExerciseEntry) -> Bool {
        entry.workingSetsDone
    }

    /// Numbers working sets only, matching the Live Activity's totals.
    /// The set panel's heading. An entry holding only warm-ups isn't done:
    /// the strip and the finish actions wait for a working set, so the
    /// heading asks for one too.
    static func progressTitle(_ entry: WorkoutExerciseEntry) -> String {
        guard let next = entry.nextSetToDo else {
            if entry.sets.isEmpty { return String(localized: "Add your first set") }
            guard entry.sets.contains(where: { !$0.isWarmup }) else { return String(localized: "Add a working set") }
            return String(localized: "Exercise complete")
        }
        guard let position = entry.workingNumber(of: next) else { return String(localized: "Warm-up") }
        let workingCount = entry.sets.filter { !$0.isWarmup }.count
        return String(localized: "Set \(position) of \(workingCount)")
    }

    private func restTitle(_ rest: WorkoutRestContext) -> String {
        guard let target = session.exercises.first(where: { $0.id == rest.targetEntryID }),
              let set = target.sets.first(where: { $0.id == rest.targetSetID }) else { return String(localized: "Rest") }
        let name = library.displayName(for: target.exerciseID)
        if set.isWarmup {
            if target.id == entry?.id { return String(localized: "Rest before warm-up") }
            return String(localized: "Up next: \(name) · Warm-up")
        }
        let position = target.workingNumber(of: set) ?? 1
        if target.id == entry?.id { return String(localized: "Rest before set \(position)") }
        return String(localized: "Up next: \(name) · Set \(position)")
    }
}

private struct DoneState: Equatable {
    let entryID: UUID
    let done: Bool
}

private struct WorkoutFocusRestHeader: View {
    let rest: WorkoutRestContext
    let target: String
    let onSkip: () -> Void
    let onAdjust: (TimeInterval) -> Void
    let onUndo: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: rest.frozenSeconds != nil)) { context in
            let seconds = Int(ceil(rest.remaining(at: context.date)))
            let remaining = WorkoutClock.label(seconds)
            VStack(alignment: .leading, spacing: Spacing.sm) {
                // The title gets the full width so a long "Up next" line
                // never squeezes the countdown into one digit per line.
                Text(target)
                    .font(AppFont.callout).foregroundStyle(AppColor.textSecondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.lg) {
                        countdown(remaining, seconds: seconds)
                        Spacer(minLength: Spacing.xs)
                        skipButton
                    }
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        countdown(remaining, seconds: seconds)
                        skipButton
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.sm) {
                        undoButton
                        Spacer()
                        adjustButtons
                    }
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        undoButton
                        HStack(spacing: Spacing.sm) { adjustButtons }
                    }
                }
                .font(AppFont.subheadline)
            }
        }
    }

    private func countdown(_ remaining: String, seconds: Int) -> some View {
        HStack(spacing: Spacing.lg) {
            RestCountdownRing(rest: rest)
                .frame(width: 64, height: 64)
            Text(remaining)
                .font(AppFont.statValueSmall).monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.numericText(countsDown: true))
                .appAnimation(AppAnimation.quick, value: remaining)
                .accessibilityLabel("Rest remaining")
                .accessibilityValue(WorkoutClock.spoken(seconds))
        }
    }

    private var skipButton: some View {
        GlassButton(title: "Skip", icon: "forward.end.fill", style: .secondary, action: onSkip)
            .fixedSize()
    }

    private var undoButton: some View {
        Button(action: onUndo) {
            Label("Undo set", systemImage: "arrow.uturn.backward")
                .lineLimit(1)
                .fixedSize()
                .minimumHitArea()
        }
        .accessibilityLabel("Undo last completed set")
        .accessibilityIdentifier("workout-undo-rest-set")
    }

    @ViewBuilder private var adjustButtons: some View {
        adjustButton("−15s", seconds: -15, label: "Remove 15 seconds")
        adjustButton("+15s", seconds: 15, label: "Add 15 seconds")
    }

    private func adjustButton(_ title: LocalizedStringKey, seconds: TimeInterval, label: LocalizedStringKey) -> some View {
        Button { onAdjust(seconds) } label: {
            Text(title)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Spacing.md)
                .minimumHitArea()
                .background(AppColor.surfaceSecondary, in: Capsule())
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityLabel(label)
    }
}

/// Drains continuously rather than stepping once a second, so the rest
/// reads as time running out instead of a number changing.
private struct RestCountdownRing: View {
    let rest: WorkoutRestContext

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: rest.frozenSeconds != nil)) { context in
            ZStack {
                Circle()
                    .stroke(AppColor.track, lineWidth: 6)
                Circle()
                    .trim(from: 0, to: rest.remainingFraction(at: context.date))
                    .stroke(AppColor.accentPrimary, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct WorkoutFocusMetrics: View {
    let session: WorkoutSession
    let unit: MeasurementUnit

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.lg) { metrics }
            VStack(alignment: .leading, spacing: Spacing.sm) { metrics }
        }
        .font(AppFont.callout.weight(.semibold))
        .frame(maxWidth: .infinity)
        // Sets and volume roll as each set is checked; the clock ticks
        // outside any transaction, so it never animates.
        .contentTransition(.numericText())
        .appAnimation(AppAnimation.quick, value: session.completedSetCount)
        .appAnimation(AppAnimation.quick, value: volume)
    }

    private var volume: String { Int(unit.weightForDisplay(session.totalVolumeKg).rounded()).formatted() }

    @ViewBuilder private var metrics: some View {
        Label(session.completedSetCount == 1 ? "1 set" : "\(session.completedSetCount) sets", systemImage: "checkmark.circle")
        Label("\(volume) \(unit.weightSuffix)", systemImage: "scalemass")
            .accessibilityLabel(Text("Volume: \(volume) \(unit.weightSuffix)"))
        TimelineView(.animation(minimumInterval: 1, paused: session.isPaused)) { context in
            Label(WorkoutClock.label(session.elapsedSeconds(now: context.date)), systemImage: "clock")
                .monospacedDigit()
                .accessibilityLabel("Active duration")
                .accessibilityValue(WorkoutClock.spoken(session.elapsedSeconds(now: context.date)))
        }
    }
}

enum WorkoutClock {
    static func label(_ seconds: Int) -> String {
        let value = max(0, seconds)
        if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) }
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    /// "12 minutes, 34 seconds" — VoiceOver reads the `label` form as a
    /// time of day.
    static func spoken(_ seconds: Int) -> String {
        Duration.seconds(max(0, seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}
