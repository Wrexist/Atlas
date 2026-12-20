import SwiftUI
import UIKit

/// "Plan a workout": say where you train, tap a muscle on the body, keep
/// the companions the engine suggests, and get a hypertrophy session sized
/// to your time and built only from the kit you have. The built workout
/// shows how each exercise is done before you start.
struct SessionBuilderSheet: View {
    /// The muscle Today's plan picked, selected once the states load
    /// unless it should rest after all.
    var initialFocus: SessionBuilderEngine.Target? = nil
    /// The length Today's "Short version" asked for, held for this session
    /// only: the saved length stays as it was.
    var initialMinutes: Int? = nil
    /// Called with the built routine and whether the session should count
    /// toward it (the user saved it as a routine). The presenter starts the
    /// workout once this sheet is gone: starting it here would present the
    /// workout cover while the sheet is still dismissing, which UIKit drops.
    let onStart: (Routine, _ linksRoutine: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(DataStore.self) private var dataStore
    @AppStorage("experienceLevel") private var storedExperience = "beginner"
    @AppStorage("sessionBuilder.minutes") private var minutes = 60
    /// Today's work shortening the session, worked out in `load()`. A tap
    /// on a length clears it.
    @State private var workFit: WorkFit?
    @State private var library = ExerciseLibrary.shared
    @State private var sessionService = WorkoutSessionService.shared
    @State private var equipmentStore = EquipmentProfileStore.shared
    @State private var history: [WorkoutSession] = []
    /// Worked out once in `load()`: `DeloadEngine` walks the whole history,
    /// and `preview` reads this on every render.
    @State private var isDeload = false
    @State private var recovery: [AnatomicalMuscle: MuscleRecoveryEngine.Recovery] = [:]
    @State private var states: [Target: SessionBuilderEngine.State] = [:]
    @State private var focus: Target?
    @State private var companions: [Target] = []
    @State private var resting: [Target] = []
    @State private var built: Built?
    /// The last saved note on each built exercise: a seat height or grip.
    @State private var machineNotes: [String: String] = [:]
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var isSaved = false
    @State private var showsEquipment = false
    @State private var detailExercise: Exercise?
    /// The slot whose swap list is open.
    @State private var swapSlot: RoutineExercise?
    /// The card being swiped and how far, so only that one moves.
    @State private var swipe: (id: UUID, dx: CGFloat)?
    /// When a card last moved under a swipe: the card's own tap fires on
    /// the same lift of the finger, and mustn't open its page as well.
    @State private var lastSwipeAt = Date.distantPast
    /// The swipe tip shows until the first swap, then the user knows it.
    @AppStorage("sessionBuilder.swapTipSeen") private var swapTipSeen = false
    /// Bumped by each pick from the muscle list, to scroll its next step in.
    @State private var listPicks = 0

    private typealias Target = SessionBuilderEngine.Target
    private static let minuteOptions = [SessionBuilderEngine.shortVersionMinutes, 30, 45, 60, 75]
    /// The lengths work and a lighter day size a session from. The short
    /// version is only ever the user's own pick.
    private static let usualMinuteOptions = minuteOptions.filter { $0 > SessionBuilderEngine.shortVersionMinutes }
    private static let focusAnchor = "focus"
    /// The map's two fills: multiply tints, which only read on the figure.
    private static let focusColor = AppColor.trainingPrimaryMuscleTint
    private static let companionColor = AppColor.trainingSecondaryMuscleTint
    /// The same orange and blue at ink weight, for the selected muscle
    /// chips and the key's dots: the multiply tints are too pale to fill
    /// under `AppColor.background` ink in light mode.
    private static let focusChipColor = AppColor.trainingPrimaryMuscle
    private static let companionChipColor = AppColor.trainingSecondaryMuscle
    private static let pictureHeight: CGFloat = 132
    /// How far a card must be swiped left to open its swap list.
    private static let swipeThreshold: CGFloat = 72
    /// How far the card follows the finger: past the threshold it resists.
    private static let swipeLimit: CGFloat = 112
    /// The exercise number's circle grows with the number's text size.
    @ScaledMetric(relativeTo: .footnote) private var badgeSize: CGFloat = 30

    /// The built session with what its page draws, worked out once when it
    /// is built rather than on every render: step pictures are a bundle
    /// lookup per exercise, the session map a pass over every lift.
    private struct Built {
        var focus: Target
        var plan: SessionBuilderEngine.Plan
        var exercises: [String: Exercise]
        var steps: [String: [String]]
        var highlights: [AnatomicalMuscle: MuscleHighlight]
        var routine: Routine { plan.routine }
    }

    private var profileRequest: ProgramRequest {
        ProgramRequest(profile: dataStore.profile, experienceRaw: storedExperience)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                ScrollViewReader { proxy in
                    // Overlapping, not stacked, while one page hands over to
                    // the other: the built workout slides in from the trailing
                    // edge and Back brings the picker in from the leading one.
                    ZStack(alignment: .top) {
                        if let built {
                            preview(built)
                                .transition(.sectionSwap(forward: true))
                        } else {
                            picker
                                .transition(.sectionSwap(forward: false))
                        }
                    }
                    .readableContentWidth()
                    // A muscle picked by name, low on the page, brings its
                    // next step into view; one tapped on the body already
                    // sits right above it.
                    .onChange(of: listPicks) {
                        AppAnimation.with(AppAnimation.springSnappy) {
                            proxy.scrollTo(Self.focusAnchor, anchor: .top)
                        }
                    }
                }
            }
            // Each page opens at its top, not where the other was left.
            .scrollPosition($scroll)
            .solidTopScrollEdge()
            .onChange(of: built == nil) { scroll.scrollTo(edge: .top) }
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle(built == nil ? "Plan a workout" : "Your workout")
            .navigationBarTitleDisplayMode(.inline)
            // A solid bar, so chips and pictures scrolling up never run
            // under the title and its buttons.
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar { toolbar }
            // The fade is drawn above the footer instead (see `footer`).
            .pinnedFooter(fadeHeight: 0) { footer }
            .task { await load() }
            .task(id: built?.routine.exercises.map(\.exerciseID)) {
                machineNotes = sessionService.previousNotes(forExerciseIDs: built?.routine.exercises.map(\.exerciseID) ?? [])
            }
            // A muscle tapped before recovery loaded gets its companions
            // again once it has, so resting ones drop out.
            .onChange(of: states) { if let focus { suggestCompanions(for: focus) } }
            .sheet(isPresented: $showsEquipment) {
                EquipmentProfileSheet(location: equipmentStore.location)
            }
            // Kit ticked from an empty plan's Equipment button builds the
            // workout again, so it fills without a trip back to the picker.
            .onChange(of: equipmentStore.current) { if built != nil { build() } }
            .sheet(item: $swapSlot) { slot in
                ExerciseSwapSheet(
                    currentName: library.displayName(for: slot.exerciseID),
                    alternatives: alternatives(for: slot),
                    kitSwitch: ExerciseKitVariantEngine.kitSwitch(
                        for: slot.exerciseID,
                        taken: Set(built?.routine.exercises.map(\.exerciseID) ?? []),
                        lookup: library.lookup(id:),
                        allows: equipmentStore.current.allows
                    )
                ) { exercise in swap(slot, to: exercise) }
            }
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
        // A built workout and its swaps leave only by Back, Save or Start,
        // not by a stray swipe.
        .interactiveDismissDisabled(built != nil && !isSaved)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if built == nil {
                Button("Cancel") { dismiss() }
            } else {
                Button("Back") { AppAnimation.with(AppAnimation.springSnappy) { built = nil } }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if let built {
                Button(isSaved ? LocalizedStringKey("routine.saved") : "Save") { save(built.routine) }
                    .accessibilityLabel(isSaved ? Text("routine.saved") : Text("Save as routine"))
                    .disabled(isSaved || built.routine.exercises.isEmpty)
            } else {
                // Dice, not the wand: the wand is Create workout's, below.
                Button("Pick for me", systemImage: "dice") { pickForMe() }
                    .disabled(states.isEmpty)
            }
        }
    }

    // MARK: - Picking

    private var picker: some View {
        VStack(alignment: .leading, spacing: Spacing.xxl) {
            placeCard
            bodyPicker(mapHighlights)

            // What a pick decides sits right under the body, so tapping a
            // muscle shows its next step without a scroll; the full list of
            // muscles follows for picking by name.
            if let focus {
                VStack(alignment: .leading, spacing: Spacing.xxl) {
                    statusCard(for: focus)
                    section("Train with it") {
                        VStack(alignment: .leading, spacing: Spacing.sm) {
                            chips(focus.companions.filter { !resting.contains($0) },
                                  tint: { _ in Self.companionChipColor },
                                  isSelected: { companions.contains($0) },
                                  action: toggleCompanion)
                            if !resting.isEmpty {
                                Text("Resting today: \(resting.map(\.displayName).formatted(.list(type: .and)))")
                                    .font(AppFont.scaled(13))
                                    .foregroundStyle(AppColor.textSecondary)
                            }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                // The anchor sits a gap above the card, so scrolling to it
                // leaves air under the title bar instead of a touching edge.
                .background(alignment: .top) {
                    Color.clear
                        .frame(height: Spacing.md)
                        .padding(.top, -Spacing.md)
                        .id(Self.focusAnchor)
                }
            }

            section("Minutes") {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    GlassSegmentedControl(options: Self.minuteOptions, selected: sessionMinutesBinding,
                                          label: { LocalizedStringKey("\($0)") })
                    if let workFit {
                        note(workFit.icon, workFit.reason)
                            .accessibilityIdentifier("builder-work-note")
                    }
                }
            }

            VStack(alignment: .leading, spacing: Spacing.lg) {
                ForEach(Target.Category.allCases, id: \.self) { category in
                    categoryGroup(category)
                }
            }
        }
        .padding(.horizontal, Spacing.screenPadding)
        .padding(.top, Spacing.lg)
        .padding(.bottom, Self.footerFadeHeight)
    }

    /// Where you train, and the kit that place has. The place decides
    /// which exercises the session may use.
    private var placeCard: some View {
        GlassCard {
            VStack(spacing: Spacing.md) {
                // Three equal segments can't hold a grown label without
                // breaking it mid-word; a menu showing only the current
                // place can't overflow.
                if dynamicTypeSize.isAccessibilitySize {
                    placeMenu
                } else {
                    GlassSegmentedControl(
                        options: TrainingLocation.allCases,
                        selected: placeBinding,
                        label: { LocalizedStringKey($0.displayName) },
                        icon: { $0.symbol }
                    )
                }
                equipmentButton
            }
        }
        .appAnimation(AppAnimation.quick, value: equipmentStore.location)
    }

    private var placeBinding: Binding<TrainingLocation> {
        Binding(get: { equipmentStore.location },
                set: { place in
                    Haptics.selection()
                    equipmentStore.select(place)
                })
    }

    private var placeMenu: some View {
        Menu {
            ForEach(TrainingLocation.allCases) { place in
                Button {
                    guard place != equipmentStore.location else { return }
                    placeBinding.wrappedValue = place
                } label: {
                    if place == equipmentStore.location {
                        Label(place.displayName, systemImage: "checkmark")
                    } else {
                        Label(place.displayName, systemImage: place.symbol)
                    }
                }
            }
        } label: {
            HStack(spacing: Spacing.sm) {
                Text(equipmentStore.location.displayName)
                    .font(AppFont.headline)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: Spacing.sm)
                Image(systemName: "chevron.down")
                    .font(AppFont.scaled(13, weight: .bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(AppColor.textPrimary)
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
            .contentShape(Capsule())
            .glassControl(.capsule)
        }
        .accessibilityLabel(Text("Where you train"))
        .accessibilityValue(Text(equipmentStore.location.displayName))
    }

    /// The kit count sits beside its label, or under it at accessibility
    /// sizes, where side by side would break both words mid-letter.
    private var equipmentButton: some View {
        Button { showsEquipment = true } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        equipmentTitle
                        HStack(spacing: Spacing.sm) {
                            equipmentCount
                            Spacer(minLength: Spacing.sm)
                            equipmentChevron
                        }
                    }
                } else {
                    HStack(spacing: Spacing.md) {
                        equipmentTitle
                        Spacer(minLength: Spacing.sm)
                        equipmentCount
                        equipmentChevron
                    }
                }
            }
            .frame(minHeight: Spacing.minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.cardPress)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Choose the equipment you have"))
    }

    /// The glyph sits in a fixed frame, so it stops growing at xxxLarge
    /// instead of spilling onto the label and the card's inset.
    private var equipmentTitle: some View {
        HStack(spacing: Spacing.md) {
            GlyphImage(glyph: EquipmentKind.dumbbell.glyph, size: 15,
                       dynamicTypeSize: min(dynamicTypeSize, .xxxLarge))
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: 28, height: 28)
            Text("Equipment")
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textPrimary)
        }
    }

    private var equipmentCount: some View {
        Text("\(equipmentStore.current.itemCount) selected")
            .font(AppFont.scaled(13))
            .foregroundStyle(AppColor.textSecondary)
            .monospacedDigit()
            .contentTransition(.numericText())
    }

    private var equipmentChevron: some View {
        Image(systemName: "chevron.right")
            .font(AppFont.scaled(13, weight: .semibold))
            .foregroundStyle(AppColor.textTertiary)
    }

    /// The body is the picker: a tapped muscle becomes the focus and the
    /// figure lights it orange, its companions blue.
    private func bodyPicker(_ highlights: [AnatomicalMuscle: MuscleHighlight]) -> some View {
        VStack(spacing: Spacing.md) {
            MuscleMapView(
                highlights: highlights,
                primaryColor: Self.focusColor,
                secondaryColor: Self.companionColor,
                onIdentify: { select(Target($0)) }
            )
            .frame(maxWidth: .infinity)
            .appAnimation(AppAnimation.settle, value: highlights)
            // One line under the figure that always says something: how to
            // pick before a pick, then what the two colours mean.
            Group {
                if focus != nil {
                    roleKey
                } else if !highlights.isEmpty {
                    MuscleHeatLegend(lowLabel: String(localized: "Recovered"),
                                     highLabel: String(localized: "Needs rest"))
                } else {
                    Text("Tap a muscle on the body")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .transition(.opacity)
        }
        .appAnimation(AppAnimation.quick, value: focus)
    }

    /// Fatigue heat before a pick; the session's muscles after.
    private var mapHighlights: [AnatomicalMuscle: MuscleHighlight] {
        guard let focus else {
            return recovery.compactMapValues { $0.fraction < 1 ? .intensity(1 - $0.fraction) : nil }
        }
        return Self.roleHighlights(focus: focus, others: companions)
    }

    /// Orange for the focus, blue for every other muscle in the session:
    /// the same meaning on the picker and on the built workout.
    private static func roleHighlights(focus: Target, others: [Target]) -> [AnatomicalMuscle: MuscleHighlight] {
        var map: [AnatomicalMuscle: MuscleHighlight] = [:]
        for other in others {
            for head in other.heads { map[head] = .secondary }
        }
        for head in focus.heads { map[head] = .primary }
        return map
    }

    /// Name and readiness on the left, the last 7 days' sets on the right,
    /// and that progress as one bar across the card's full width.
    private func statusCard(for target: Target) -> some View {
        let state = states[target]
        let goal = Int(MuscleVolumeTargets.weeklySets(for: profileRequest.experience).lowerBound)
        let done = Int((state?.weeklySets ?? 0).rounded())
        let fraction = goal > 0 ? min(1, CGFloat(done) / CGFloat(goal)) : 0
        return GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(target.displayName)
                            .font(AppFont.scaled(16, weight: .semibold))
                            .foregroundStyle(AppColor.textPrimary)
                            .contentTransition(.opacity)
                        Text(statusText(state?.recovery))
                            .font(AppFont.scaled(13))
                            .foregroundStyle(AppColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: Spacing.sm)
                    VStack(alignment: .trailing, spacing: Spacing.xxs) {
                        Text("\(done) / \(goal)")
                            .font(AppFont.scaled(16, weight: .semibold))
                            .foregroundStyle(AppColor.textPrimary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        // A rolling window, as the suggestions count it,
                        // not the calendar week the Train tab shows.
                        Text("sets in the last 7 days")
                            .font(AppFont.scaled(13))
                            .foregroundStyle(AppColor.textSecondary)
                            .multilineTextAlignment(.trailing)
                    }
                }
                // An empty bar says nothing the "0 / 10" doesn't.
                if done > 0 {
                    Capsule()
                        .fill(AppColor.track)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(AppColor.accentPrimary)
                                .scaleEffect(x: fraction, anchor: .leading)
                        }
                        .frame(height: 6)
                        .appAnimation(AppAnimation.settle, value: fraction)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(target.displayName))
            .accessibilityValue(Text("\(statusText(state?.recovery)), \(done) of \(goal) sets in the last 7 days"))
        }
    }

    private func statusText(_ recovery: MuscleRecoveryEngine.Recovery?) -> String {
        guard let recovery else { return String(localized: "Ready to train") }
        let percent = Int((recovery.fraction * 100).rounded())
        switch recovery.status {
        case .ready: return String(localized: "Ready to train")
        case .recovering: return String(localized: "\(percent)% recovered, a little less volume today")
        case .rest: return String(localized: "\(percent)% recovered, best to rest it today. You can still train it, lighter.")
        }
    }

    // MARK: - The built workout

    private func preview(_ built: Built) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if built.routine.exercises.isEmpty {
                // In the card the list would fill, so the page keeps its shape.
                GlassCard {
                    EmptyStateView(
                        icon: "dumbbell",
                        title: "No exercises with this equipment",
                        message: "Pick another muscle, or tick more equipment.",
                        action: .init(title: "Equipment") { showsEquipment = true },
                        style: .compact
                    )
                }
            } else {
                summaryCard(built)
                notes(built)
                ForEach(Array(built.routine.exercises.enumerated()), id: \.element.id) { index, slot in
                    swipeable(exerciseCard(slot, number: index + 1, in: built), slot: slot)
                        .scrollReveal()
                }
            }
        }
        .padding(.horizontal, Spacing.screenPadding)
        .padding(.top, Spacing.lg)
        .padding(.bottom, Self.footerFadeHeight)
    }

    /// The session at a glance: its name, the whole body with every muscle
    /// it trains, and three equal columns for exercises, sets and minutes.
    private func summaryCard(_ built: Built) -> some View {
        let routine = built.routine
        return GlassCard {
            VStack(spacing: Spacing.lg) {
                VStack(spacing: Spacing.xxs) {
                    Text(routine.name)
                        .font(AppFont.scaled(24, weight: .bold))
                        .foregroundStyle(AppColor.textPrimary)
                    if let subtitle = routine.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(AppFont.scaled(13))
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)

                MuscleMapView(
                    highlights: built.highlights,
                    primaryColor: Self.focusColor,
                    secondaryColor: Self.companionColor,
                    identifiesOnTap: false
                )
                .frame(height: 190)
                .frame(maxWidth: .infinity)

                HStack(spacing: 0) {
                    stat(routine.exercises.count, label: "Exercises")
                    statDivider
                    stat(RoutineSeedEngine.totalSets(in: routine), label: "Sets")
                    statDivider
                    // The estimate the saved routine shows on its card and
                    // page, so the number doesn't change on Save.
                    stat(RoutineSeedEngine.estimatedMinutes(
                        for: routine,
                        defaultRestSeconds: dataStore.profile.trainingPreferences?.restTimerDefault
                            ?? RoutineSeedEngine.fallbackRestSeconds
                    ), label: "Minutes")
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func stat(_ value: Int, label: LocalizedStringKey) -> some View {
        VStack(spacing: Spacing.xxs) {
            Text("\(value)")
                .font(AppFont.scaled(20, weight: .semibold, design: .rounded))
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .rollingNumber(value)
            Text(label)
                .font(AppFont.caption2)
                .foregroundStyle(AppColor.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var statDivider: some View {
        Rectangle()
            .fill(AppColor.glassBorder)
            .frame(width: 1, height: 32)
            .accessibilityHidden(true)
    }

    /// How to swap, why the session holds more than was picked, and the
    /// deload note.
    private func notes(_ built: Built) -> some View {
        let added = built.plan.added.map(\.displayName).formatted(.list(type: .and))
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            if !swapTipSeen {
                note("arrow.triangle.2.circlepath", Text("Swipe an exercise left to swap it for the next best."))
            }
            if !built.plan.added.isEmpty {
                note("plus.circle", Text("Added \(added) to fill your \(sessionMinutes) minutes."))
            }
            if isDeload {
                // Says what starting will do: the rows above keep the routine's
                // reps, and lifts with history open a third lower.
                note("leaf", Text("Deload week: lighter loads and about a third fewer reps on lifts you have logged before."))
            }
        }
    }

    // MARK: - Swapping

    /// A left swipe slides the card over a swap badge and, past the
    /// threshold, opens the swap list. Long-press and VoiceOver get the
    /// same action, since a swipe can't be discovered by either.
    private func swipeable(_ card: some View, slot: RoutineExercise) -> some View {
        let dx = swipe?.id == slot.id ? swipe?.dx ?? 0 : 0
        let progress = min(1, -dx / Self.swipeThreshold)
        return ZStack(alignment: .trailing) {
            swapBadge(armed: progress >= 1)
                .opacity(progress)
                .scaleEffect(0.7 + 0.3 * progress)
                .padding(.trailing, Spacing.lg)
                .accessibilityHidden(true)
            card
                .offset(x: dx)
                .accessibilityAction(named: Text("Swap exercise")) { swapSlot = slot }
        }
        .simultaneousGesture(swapSwipe(slot))
        .contextMenu {
            Button { swapSlot = slot } label: {
                Label("Swap exercise", systemImage: "arrow.triangle.2.circlepath")
            }
        }
    }

    private func swapBadge(armed: Bool) -> some View {
        VStack(spacing: Spacing.xs) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(armed ? AppColor.onAccent : AppColor.accentPrimary)
                .frame(width: Spacing.minimumHitTarget, height: Spacing.minimumHitTarget)
                .background(Circle().fill(armed ? AppColor.accentFill : AppColor.accentPrimary.opacity(0.15)))
            Text("Swap")
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.accentPrimary)
        }
        .appAnimation(AppAnimation.quick, value: armed)
    }

    /// Mostly-horizontal left drags only; vertical ones stay the scroll's.
    private func swapSwipe(_ slot: RoutineExercise) -> some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                let dx = value.translation.width
                guard dx < 0, abs(dx) > abs(value.translation.height) * 1.5 else { return }
                let resisted = dx < -Self.swipeLimit ? -Self.swipeLimit + (dx + Self.swipeLimit) * 0.2 : dx
                if (swipe?.dx ?? 0) > -Self.swipeThreshold, resisted <= -Self.swipeThreshold { Haptics.selection() }
                swipe = (slot.id, resisted)
                lastSwipeAt = Date()
            }
            .onEnded { _ in
                guard swipe?.id == slot.id else { return }
                lastSwipeAt = Date()
                let opens = (swipe?.dx ?? 0) <= -Self.swipeThreshold
                AppAnimation.with(AppAnimation.springSnappy) { swipe = nil }
                if opens { swapSlot = slot }
            }
    }

    private func alternatives(for slot: RoutineExercise) -> [SessionBuilderEngine.Alternative] {
        SessionBuilderEngine.alternatives(
            for: slot.exerciseID,
            taken: Set(built?.routine.exercises.map(\.exerciseID) ?? []),
            equipment: equipmentStore.current,
            experience: profileRequest.experience,
            familiar: Set(history.flatMap { $0.exercises.map(\.exerciseID) }),
            catalog: library.bundled
        )
    }

    /// Puts the pick in the slot and refreshes what its card draws. A
    /// saved routine no longer matches, so it can be saved again.
    private func swap(_ slot: RoutineExercise, to exercise: Exercise) {
        guard var updated = built else { return }
        updated.plan.routine = SessionBuilderEngine.swapping(slotID: slot.id, to: exercise.id,
                                                             in: updated.routine, catalog: library.bundled,
                                                             schemeReps: updated.plan.schemeReps[slot.id])
        updated.exercises[exercise.id] = exercise
        updated.steps[exercise.id] = ExerciseStepArt.assetNames(for: exercise.id)
        updated.highlights = Self.swappedHighlights(updated, swappedIn: exercise)
        Haptics.impact(.light)
        isSaved = false
        AppAnimation.with(AppAnimation.springSnappy) {
            built = updated
            swapTipSeen = true
        }
    }

    /// The map after a swap: a muscle no exercise trains any more goes
    /// dark, and one the new lift brings in lights up.
    private static func swappedHighlights(_ built: Built, swappedIn: Exercise) -> [AnatomicalMuscle: MuscleHighlight] {
        let trained = Set(built.routine.exercises
            .compactMap { built.exercises[$0.exerciseID] }
            .flatMap { SessionBuilderEngine.targets(of: $0) })
        let kept = built.plan.others.filter(trained.contains)
        let joined = SessionBuilderEngine.targets(of: swappedIn)
            .filter { $0 != built.focus && !kept.contains($0) }
        return roleHighlights(focus: built.focus, others: kept + joined)
    }

    private func note(_ icon: String, _ text: Text) -> some View {
        Label {
            text.fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icon).foregroundStyle(AppColor.accentPrimary)
        }
        .font(AppFont.scaled(13))
        .foregroundStyle(AppColor.textSecondary)
    }

    /// One exercise: how it's done on top (step pictures, or the muscle
    /// map where there are none yet), then its number, name and targets.
    /// Tapping opens the full exercise page.
    private func exerciseCard(_ slot: RoutineExercise, number: Int, in built: Built) -> some View {
        let exercise = built.exercises[slot.exerciseID]
        let steps = built.steps[slot.exerciseID] ?? []
        return Button {
            guard Date().timeIntervalSince(lastSwipeAt) > 0.4 else { return }
            detailExercise = exercise
        } label: {
            GlassCard {
                VStack(spacing: Spacing.lg) {
                    Group {
                        if steps.isEmpty {
                            ExerciseHeroView(exercise: exercise, interactive: false)
                        } else {
                            ExerciseStepStrip(assetNames: steps, height: Self.pictureHeight)
                        }
                    }
                    .frame(height: Self.pictureHeight)
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)

                    HStack(spacing: Spacing.md) {
                        Text("\(number)")
                            .font(AppFont.scaled(13, weight: .bold, design: .rounded))
                            .foregroundStyle(AppColor.accentInkOnWash)
                            .monospacedDigit()
                            .frame(width: badgeSize, height: badgeSize)
                            .background(Circle().fill(AppColor.accentPrimary.opacity(0.15)))
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(library.displayName(for: slot.exerciseID))
                                .font(AppFont.scaled(16, weight: .semibold))
                                .foregroundStyle(AppColor.textPrimary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(detail(for: slot))
                                .font(AppFont.scaled(13))
                                .foregroundStyle(AppColor.textSecondary)
                            if let note = machineNotes[slot.exerciseID] {
                                Label(note, systemImage: "slider.horizontal.3")
                                    .font(AppFont.scaled(13))
                                    .foregroundStyle(AppColor.textSecondary)
                                    .lineLimit(2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right")
                            .font(AppFont.scaled(13, weight: .semibold))
                            .foregroundStyle(AppColor.textTertiary)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .buttonStyle(.cardPress)
        .disabled(exercise == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel(for: slot, number: number))
        .accessibilityValue(Text(machineNotes[slot.exerciseID] ?? ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Shows how to do it"))
    }

    /// The row as a sentence: "×" and a clock-style rest read badly aloud.
    private func spokenLabel(for slot: RoutineExercise, number: Int) -> Text {
        let rest = Duration.seconds(slot.restSeconds ?? 0).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
        let effort = (slot.targetRPE ?? 0).formatted()
        let name = library.displayName(for: slot.exerciseID)
        return Text("Exercise \(number), \(name), \(slot.targetSets) sets of \(slot.targetReps) reps, RPE \(effort), \(rest) rest")
    }

    private func detail(for slot: RoutineExercise) -> LocalizedStringKey {
        let rest = Duration.seconds(slot.restSeconds ?? 0).formatted(.time(pattern: .minuteSecond))
        let effort = (slot.targetRPE ?? 0).formatted()
        return slot.supersetGroup == nil
            ? "\(slot.targetSets) × \(slot.targetReps) · RPE \(effort) · \(rest) rest"
            : "\(slot.targetSets) × \(slot.targetReps) · RPE \(effort) · \(rest) rest · Superset"
    }

    // MARK: - Pieces

    private func section<Content: View>(
        _ title: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title)
                .font(AppFont.eyebrow)
                .textCase(.uppercase)
                .tracking(1.2)
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    /// What the map's two colours mean once a muscle is picked. Drawn in
    /// the chips' ink-weight orange and blue: in light mode the figure's
    /// multiply tints are much paler, and a pale dot beside a rust chip
    /// didn't read as labelling it.
    private var roleKey: some View {
        HStack(spacing: Spacing.lg) {
            roleKeyItem("Focus", color: Self.focusChipColor)
            roleKeyItem("Train with it", color: Self.companionChipColor)
        }
        .font(AppFont.caption2)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func roleKeyItem(_ title: LocalizedStringKey, color: Color) -> some View {
        Label {
            Text(title).foregroundStyle(AppColor.textSecondary)
        } icon: {
            Image(systemName: "circle.fill").foregroundStyle(color)
        }
    }

    /// One body region: its name, then its muscles as chips.
    private func categoryGroup(_ category: Target.Category) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(category.displayName)
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textSecondary)
                .accessibilityAddTraits(.isHeader)
            // Companions read selected here too, in their own blue: plain
            // chips below the filled ones above said the same muscle was
            // both in and out of the workout.
            chips(category.targets,
                  tint: { $0 != focus && companions.contains($0) ? Self.companionChipColor : Self.focusChipColor },
                  isSelected: { $0 == focus || companions.contains($0) }) { target in
                select(target)
                listPicks += 1
            }
        }
    }

    private func chips(
        _ targets: [Target],
        tint: @escaping (Target) -> Color,
        isSelected: @escaping (Target) -> Bool,
        action: @escaping (Target) -> Void
    ) -> some View {
        FlowLayout(spacing: Spacing.chipSpacing) {
            ForEach(targets, id: \.self) { target in
                GlassChip(LocalizedStringKey(target.displayName), tint: tint(target), style: .prominent,
                          isSelected: isSelected(target)) {
                    action(target)
                }
            }
        }
    }

    private var footer: some View {
        Group {
            if let built {
                // Disabled rather than swapped for a caption, so the footer
                // keeps its height and the empty state above says why.
                PrimaryCTAButton(title: "Start workout", icon: "play.fill") { start(built.routine) }
                    .disabled(built.routine.exercises.isEmpty)
            } else if focus == nil {
                // The same button as "Start workout", which takes this slot
                // once the workout is built. Until a muscle is picked it
                // names what it's waiting for, so no hint line repeats it.
                PrimaryCTAButton(title: "Pick a muscle to start") {}
                    .disabled(true)
            } else {
                // Waits for recovery too: built before it, the session
                // would ignore which muscles should rest.
                PrimaryCTAButton(title: "Create workout", icon: "wand.and.stars") { build() }
                    .disabled(!library.isLoaded || states.isEmpty)
            }
        }
        .padding(.horizontal, Spacing.screenPadding)
        .padding(.top, Spacing.lg)
        .padding(.bottom, Spacing.sm)
        .background(alignment: .top) { footerFade }
    }

    /// The soft edge sits above the footer's solid band, not inside it:
    /// a row passing the fold fades out, and nothing is sliced to a
    /// sliver of letter tops at the band's edge. Each page's bottom
    /// padding matches its depth, so at the end of a scroll the fade only
    /// covers padding.
    private var footerFade: some View {
        LinearGradient(colors: [AppColor.background.opacity(0), AppColor.background],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: Self.footerFadeHeight)
            .offset(y: -Self.footerFadeHeight)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Deep enough that a chip row passing under it fades out whole.
    private static let footerFadeHeight = Spacing.xxxl

    // MARK: - Actions

    private func load() async {
        await library.load()
        await sessionService.refreshReadiness()
        // After the readiness read, so a low-recovery day shortens the
        // session the same way it lowers the loads.
        workFit = initialMinutes.map { WorkFit.shortVersion(minutes: $0) } ?? WorkFit.today(
            schedule: dataStore.profile.workSchedule?.planning(.training),
            lighterDay: NowInputReader.lighterDay(dataStore: dataStore),
            options: Self.usualMinuteOptions
        )
        history = dataStore.finishedWorkoutHistory()
        // The deload the started workout will apply: none once the user
        // has chosen normal suggestions this week.
        isDeload = sessionService.upcomingDeload() != nil
        // "Adapt to recovery" off leaves the muscles' windows alone too.
        let adapts = dataStore.profile.trainingPreferences?.adaptsToRecovery ?? true
        // Runs and rides tire the legs here too, as in Today's plan.
        // An injured area rests here as in Today's plan.
        recovery = InjuryEngine.applying(
            InjuryEngine.restingTargets(dataStore.profile.routinePause, now: Date(), calendar: .current),
            to: MuscleRecoveryEngine.recovery(from: history, library: library,
                                              readiness: adapts ? sessionService.readiness.level : nil,
                                              cardio: dataStore.recentRunsAndRides ?? [],
                                              groupClasses: dataStore.profile.trainingPreferences?.groupClasses ?? [])
        )
        states = SessionBuilderEngine.states(
            recovery: recovery,
            weekly: WeeklyMuscleHeatmap.frequencies(from: history, library: library)
        )
        if focus == nil, let initialFocus, states[initialFocus]?.recovery.status != .rest {
            suggestCompanions(for: initialFocus)
        }
    }

    /// The length the session is built for: the saved one, unless today's
    /// work leaves less.
    private var sessionMinutes: Int {
        workFit.map { min($0.minutes, minutes) } ?? minutes
    }

    private var sessionMinutesBinding: Binding<Int> {
        Binding(
            get: { sessionMinutes },
            set: { picked in
                minutes = picked
                workFit = nil
            }
        )
    }

    private func select(_ target: Target) {
        Haptics.selection()
        suggestCompanions(for: target)
    }

    private func suggestCompanions(for target: Target) {
        let suggestion = SessionBuilderEngine.companions(
            for: target, states: states, experience: profileRequest.experience
        )
        AppAnimation.with(AppAnimation.springSnappy) {
            focus = target
            resting = suggestion.resting
            companions = Array(suggestion.suggested.prefix(2))
        }
    }

    private func toggleCompanion(_ target: Target) {
        Haptics.selection()
        AppAnimation.with(AppAnimation.springSnappy) {
            if let index = companions.firstIndex(of: target) {
                companions.remove(at: index)
            } else {
                companions.append(target)
            }
        }
    }

    private func pickForMe() {
        guard let target = SessionBuilderEngine.smartFocus(states: states, experience: profileRequest.experience)
        else { return }
        select(target)
    }

    private func build() {
        guard let focus else { return }
        let request = SessionBuilderEngine.Request(
            focus: focus,
            companions: companions,
            minutes: sessionMinutes,
            experience: profileRequest.experience,
            equipment: equipmentStore.current,
            states: states,
            familiarExerciseIDs: Set(history.flatMap { $0.exercises.map(\.exerciseID) }),
            isDeload: isDeload
        )
        let plan = SessionBuilderEngine.build(request, catalog: library.bundled)
        let ids = plan.routine.exercises.map(\.exerciseID)
        let exercises = Dictionary(ids.compactMap { id in library.lookup(id: id).map { (id, $0) } },
                                   uniquingKeysWith: { first, _ in first })
        let result = Built(
            focus: focus,
            plan: plan,
            exercises: exercises,
            steps: Dictionary(ids.map { ($0, ExerciseStepArt.assetNames(for: $0)) }, uniquingKeysWith: { first, _ in first }),
            highlights: Self.roleHighlights(focus: focus, others: plan.others)
        )
        Haptics.impact(.light)
        isSaved = false
        AppAnimation.with(AppAnimation.springSnappy) { built = result }
    }

    private func save(_ routine: Routine) {
        Haptics.success()
        RoutineStore.shared.add([routine])
        isSaved = true
    }

    private func start(_ routine: Routine) {
        Haptics.impact(.medium)
        onStart(routine, isSaved)
        dismiss()
    }
}

#Preview("Plan a workout") {
    SessionBuilderSheet { _, _ in }
        .environment(DataStore(seedSampleData: true))
}

/// How today shortens the session: the time left before the next shift,
/// a long shift already worked today, or a lighter day after a late
/// shift, a short night or low energy.
struct WorkFit {
    let minutes: Int
    let reason: Text
    var icon = "briefcase"

    /// Today's "Short version": the minutes there are, without a reason
    /// to give.
    static func shortVersion(minutes: Int) -> WorkFit {
        WorkFit(minutes: minutes, reason: Text("Short version: \(minutes) minutes. Every set counts."), icon: "timer")
    }

    /// The shorter of what work leaves and a lighter day's length. Nil
    /// when neither changes the usual length.
    static func today(
        schedule: WorkSchedule?,
        lighterDay: LighterDayEngine.Reason?,
        options: [Int],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WorkFit? {
        let workFit = work(schedule: schedule, options: options, now: now, calendar: calendar)
        guard let lighterDay else { return workFit }
        let light = options.sorted().first { $0 >= LighterDayEngine.sessionMinutes } ?? LighterDayEngine.sessionMinutes
        if let workFit, workFit.minutes <= light { return workFit }
        return WorkFit(minutes: light, reason: lighterDay.builderNote(minutes: light))
    }

    /// The longest of `options` that fits before work starts again, and at
    /// most the second shortest after a long shift. Nil when work leaves the
    /// usual length alone.
    private static func work(
        schedule: WorkSchedule?,
        options: [Int],
        now: Date,
        calendar: Calendar
    ) -> WorkFit? {
        let blocks = WorkScheduleEngine.blocks(on: now, schedule: schedule, calendar: calendar)
        let minute = NowActionEngine.minuteOfDay(now, calendar: calendar)
        let sorted = options.sorted()
        if let room = WorkScheduleEngine.minutesBeforeWork(from: minute, blocks: blocks, buffer: schedule?.bufferMinutes ?? WorkScheduleEngine.bufferMinutes),
           let start = blocks.map(\.start).filter({ $0 > minute }).min(),
           let longest = sorted.last, room < longest {
            let fits = sorted.last(where: { $0 <= room }) ?? sorted[0]
            let clock = WorkScheduleEngine.clock(start, calendar: calendar)
            return WorkFit(minutes: fits, reason: Text("You leave for work at \(clock), so this one is \(fits) minutes."))
        }
        let shiftStarted = blocks.contains { $0.start <= minute }
        if shiftStarted, WorkScheduleEngine.isLongShift(on: now, schedule: schedule, calendar: calendar), sorted.count > 1 {
            return WorkFit(minutes: sorted[1], reason: Text("Long shift today, so this one is shorter. Keep the loads easy."))
        }
        return nil
    }
}

private extension LighterDayEngine.Reason {
    func builderNote(minutes: Int) -> Text {
        switch self {
        case .lateShift:  Text("Late shift yesterday, so this one is \(minutes) minutes. Keep the loads easy.")
        case .shortSleep: Text("Short night, so this one is \(minutes) minutes. Keep the loads easy.")
        case .lowRecovery: Text("Recovery is low today, so this one is \(minutes) minutes. Keep the loads easy.")
        case .lowEnergy:  Text("Low energy today, so this one is \(minutes) minutes. Keep the loads easy.")
        case .highStress: Text("Stress has run high for days, so this one is \(minutes) minutes. Keep your usual weights.")
        case .illness:    Text("Your overnight readings are higher than usual, so this one is \(minutes) minutes. Keep the loads easy.")
        case .illnessRest: Text("Your overnight readings have been higher two nights in a row. Rest or walk today, or keep it to \(minutes) easy minutes.")
        }
    }
}
