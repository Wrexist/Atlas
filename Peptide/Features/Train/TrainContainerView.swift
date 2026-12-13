import SwiftUI

/// Train-tab root. Hosts a segmented switcher between the three
/// surface modes — Overview (start, the muscle heatmap and the latest
/// workout), Routines (saved templates, one tap to start) and Exercises
/// (the searchable library). History is pushed from the latest
/// workout's "View all" rather than being a fourth peer: it's a record
/// to look back at, not a place to start from.
/// The single `path` lets every sub-screen push the same destination
/// types (`TrainNavigation`) without each tab re-creating its own stack.
struct TrainContainerView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppState.self) private var appState
    @State private var exerciseBrowsing = ExerciseBrowsingState()
    @State private var overviewScroll = ScrollPosition(edge: .top)
    @Namespace private var exerciseTransition
    @State private var section: Section = .overview
    /// Whether the last switch moved to a section further right, so the
    /// new panel arrives from that side.
    @State private var sectionMovedForward = true
    /// Owned here rather than per-section so a screen can push
    /// programmatically — creating a routine goes straight into its
    /// builder instead of leaving the user to find the new empty row.
    @State private var path: [TrainNavigation] = []
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var sessionService = WorkoutSessionService.shared
    @State private var showActiveWorkout = false
    /// The relaunch auto-present below happens once. `onAppear` fires on
    /// every return to this tab, and re-opening a workout the user just
    /// minimized would make minimizing pointless.
    @State private var restoredActiveWorkout = false
    @State private var isVisible = false
    @State private var showStaleNotice = false
    /// The page's large title folds into the bar once a section scrolls,
    /// so the header doesn't keep a quarter of the screen.
    @State private var titleCollapsed = false
    @State private var staleNoticeMessage: LocalizedStringResource = ""

    enum Section: String, CaseIterable, Identifiable {
        case overview, routines, exercises
        var id: String { rawValue }

        var displayName: LocalizedStringKey {
            switch self {
            case .overview:  "Overview"
            case .routines:  "Routines"
            case .exercises: "Exercises"
            }
        }
    }

    var body: some View {
        // Same split as the Library: iPad regular gets the sections in a
        // sidebar column with pushes landing in the detail column, while
        // compact keeps the single stack (a collapsed split view swallows
        // value pushes from the sidebar).
        Group {
            if sizeClass == .regular {
                splitLayout
            } else {
                stackLayout
            }
        }
        .environment(\.resumeActiveWorkout, { showActiveWorkout = true })
        .fullScreenCover(isPresented: $showActiveWorkout, onDismiss: { appState.activeWorkoutCoverDidDismiss() }) {
            ActiveWorkoutView()
        }
        .onAppear {
            isVisible = true
            // Before the restore below: a workout forgotten overnight is
            // closed, not re-opened.
            sessionService.closeIfStale()
            surfaceStaleClosure()
            // If a workout was already in progress when this view
            // mounted (process re-launch, app re-entry), surface it
            // immediately so the user doesn't have to discover it
            // through the banner.
            guard !restoredActiveWorkout else { return }
            restoredActiveWorkout = true
            if sessionService.activeSession != nil {
                showActiveWorkout = true
            }
        }
        .onDisappear { isVisible = false }
        .onChange(of: appState.minimizeActiveWorkoutRequest) {
            // A deep link or quick action is routing elsewhere; the cover
            // would hide where it lands.
            showActiveWorkout = false
        }
        // The overview presents the builder Today asked for.
        .onChange(of: appState.pendingSessionBuilder, initial: true) { _, pending in
            if pending { section = .overview }
        }
        .onChange(of: sessionService.staleClosure) { _, closure in
            guard closure != nil else { return }
            // Left open overnight, the workout screen would come back
            // to an empty "no workout" state.
            showActiveWorkout = false
            // Off-screen, the notice waits for the next `onAppear`.
            if isVisible { surfaceStaleClosure() }
        }
        .onChange(of: sessionService.activeSession?.id) { oldID, newID in
            // Auto-present whenever a different session begins —
            // including one that replaced a minimized workout, where
            // the id goes straight from the old session to the new one.
            // We do not act on the `newID == nil` (session ended)
            // branch — the ActiveWorkoutView dismisses itself via
            // `dismiss()` after transitioning through WorkoutFinishView,
            // so the cover lifecycle is owned downstream.
            if let newID, newID != oldID { showActiveWorkout = true }
        }
    }

    private var stackLayout: some View {
        NavigationStack(path: $path) {
            trainRoot
                .navigationDestination(for: TrainNavigation.self) { trainDestination(for: $0) }
                .safeAreaInset(edge: .bottom) { workoutBannerSlot }
        }
        .onAppear(perform: openHealthWorkoutsFixture)
    }

    /// Screenshot runs that hand the history Health workouts open it
    /// directly, so the capture never depends on scrolling to a link.
    private func openHealthWorkoutsFixture() {
        #if DEBUG
        if HealthWorkoutsFixture.isRequested && path.isEmpty {
            path.append(.workoutHistory)
        }
        #endif
    }

    /// A sidebar link replaces the detail stack's root and a link inside
    /// the detail pushes onto it, so `path` drives the right column the
    /// same way it drives the phone stack.
    private var splitLayout: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            trainRoot
                .safeAreaInset(edge: .bottom) { workoutBannerSlot }
        } detail: {
            NavigationStack(path: $path) {
                EmptyStateView(
                    icon: "dumbbell",
                    title: "Pick a workout",
                    message: "Select a routine, exercise, or past session to see it here."
                )
                .padding(Spacing.screenPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColor.background)
                .navigationDestination(for: TrainNavigation.self) { trainDestination(for: $0) }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var trainRoot: some View {
        VStack(spacing: 0) {
            if !titleCollapsed {
                pageTitle
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            sectionPicker
            // Keyed on the section so the body moves with the pill
            // instead of swapping under it. A ZStack, so the outgoing and
            // incoming panels overlap rather than splitting the height.
            ZStack {
                content
                    .id(section)
                    .transition(.sectionSwap(forward: sectionMovedForward))
            }
            // Content fades out under the pills instead of being cut by
            // a hard line where the scroll view starts.
            .mask {
                VStack(spacing: 0) {
                    // A mask reads only alpha; the ink is any opaque colour.
                    LinearGradient(colors: [.clear, AppColor.textPrimary], startPoint: .top, endPoint: .bottom)
                        .frame(height: Spacing.xxl)
                    Rectangle()
                }
            }
        }
        .pageBackground()
        .environment(\.trainTitleCollapse, { collapsed in
            guard collapsed != titleCollapsed else { return }
            AppAnimation.with(AppAnimation.springSnappy) { titleCollapsed = collapsed }
        })
        .onChange(of: section) { _, _ in
            AppAnimation.with(AppAnimation.springSnappy) { titleCollapsed = false }
        }
        .overlay(alignment: .top) {
            SyncToast(
                isShowing: $showStaleNotice,
                message: staleNoticeMessage,
                autoDismissAfter: .seconds(4)
            )
            .padding(.top, Spacing.sm)
        }
        .navigationTitle("Train")
        // The title is drawn above the pills instead of by the bar. The
        // bar's large title collapses with a scroll view it finds below
        // the pills, whose resting offset already reads as scrolled, so it
        // sat half cut under the bar. The title stays for the back button;
        // the bar shows it, through the principal item, only once folded.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Train")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .opacity(titleCollapsed ? 1 : 0)
                    .accessibilityHidden(!titleCollapsed)
            }
            ToolbarItem(placement: .topBarTrailing) { ProfileToolbarButton() }
        }
    }

    @ViewBuilder
    private func trainDestination(for destination: TrainNavigation) -> some View {
        switch destination {
        case .exerciseDetail(let id):
            if zoomsIntoExercises {
                ExerciseDetailView(exerciseID: id)
                    .navigationTransition(.zoom(sourceID: id, in: exerciseTransition))
            } else {
                ExerciseDetailView(exerciseID: id)
            }
        case .workoutDetail(let id):
            // Resolve the session lazily so the destination
            // works for deep-links from outside the History
            // list (Spotlight, Live Activity, weekly recap)
            // without forcing the caller to hold the value.
            workoutDetailDestination(for: id)
        case .workoutHistory:
            // Pushed from the latest workout's "View all"; not a section of its own.
            WorkoutHistoryView()
                .navigationTitle("History")
        case .routineBuilder(let id):
            RoutineBuilderView(routineID: id)
        }
    }

    /// The zoom grows the detail out of the tapped row, which only reads
    /// as a push within one column. In the split view the row stays put
    /// in the sidebar while the detail swaps in beside it.
    private var zoomsIntoExercises: Bool {
        !reduceMotion && sizeClass != .regular
    }

    private var workoutBannerSlot: some View {
        ZStack {
            if showsWorkoutBanner {
                activeWorkoutBanner
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: showsWorkoutBanner)
    }

    private func surfaceStaleClosure() {
        guard let closure = sessionService.staleClosure else { return }
        sessionService.acknowledgeStaleClosure()
        staleNoticeMessage = closure == .finished
            ? "Saved your unfinished workout to History"
            : "Cleared an empty workout left open"
        showStaleNotice = true
    }

    private var showsWorkoutBanner: Bool {
        sessionService.activeSession != nil && !showActiveWorkout
    }

    /// Sticky "Resume workout" pill shown when a session is in
    /// progress and the cover has been dismissed (the user minimized
    /// the workout from its toolbar).
    private var activeWorkoutBanner: some View {
        Button {
            showActiveWorkout = true
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "dumbbell.fill")
                    .font(AppFont.scaled(20, weight: .semibold))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Workout in progress")
                        .font(AppFont.callout.weight(.semibold))
                    if let active = sessionService.activeSession {
                        HStack(spacing: Spacing.xs) {
                            // Active time, not wall clock: frozen while
                            // paused, and pauses don't count.
                            TimelineView(.animation(minimumInterval: 1, paused: active.isPaused)) { context in
                                Text(WorkoutClock.label(active.elapsedSeconds(now: context.date)))
                                    .fixedSize()
                                    .accessibilityLabel(WorkoutClock.spoken(active.elapsedSeconds(now: context.date)))
                            }
                            Text("·")
                                .accessibilityHidden(true)
                            Text("^[\(active.completedSetCount) set](inflect: true) logged")
                                .rollingNumber(active.completedSetCount)
                        }
                        .font(AppFont.caption2)
                        .monospacedDigit()
                    }
                }
                Spacer()
                Image(systemName: "chevron.up")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(AppColor.onAccent)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .background(
                RoundedRectangle(cornerRadius: Spacing.cardCornerRadius, style: .continuous)
                    .fill(AppColor.accentFill)
            )
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.bottom, Spacing.xs)
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityHint("Opens your workout")
    }

    /// The tab's large title, set like the system's on the other tabs but
    /// in the page itself, on the content's gutter.
    private var pageTitle: some View {
        Text("Train")
            .font(AppFont.scaled(34, weight: .bold, relativeTo: .largeTitle))
            .foregroundStyle(AppColor.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.bottom, Spacing.sm)
            .accessibilityAddTraits(.isHeader)
    }

    private var sectionPicker: some View {
        // A filled capsule under the selected section rather than an
        // underline: Train's sections are peers you switch between, and a
        // filled pill says "you are here" at a glance where a 3pt rule
        // under one word does not. `.segmented` Picker still reads too
        // "system settings" for this surface.
        //
        // At accessibility sizes even one label fills most of the width,
        // and a sideways-scrolling row of pills reads as clipped text
        // ("Routin" cut at the edge) because nothing tells the user it
        // scrolls. A menu showing only the current section can't overflow.
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                sectionMenu
                    .padding(.horizontal, Spacing.screenPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ViewThatFits(in: .horizontal) {
                    sectionControl
                        .padding(.horizontal, Spacing.screenPadding)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    scrollingSectionControl
                }
            }
        }
        .padding(.top, Spacing.xs)
        // The tab's one vertical rhythm, so the first card doesn't sit
        // tighter under the pills than any other gap on the screen.
        .padding(.bottom, Spacing.lg)
    }

    private var sectionMenu: some View {
        Menu {
            ForEach(Section.allCases) { option in
                Button {
                    guard option != section else { return }
                    Haptics.selection()
                    AppAnimation.with(AppAnimation.springSnappy) {
                        sectionSelection.wrappedValue = option
                    }
                } label: {
                    if option == section {
                        Label(option.displayName, systemImage: "checkmark")
                    } else {
                        Text(option.displayName)
                    }
                }
            }
        } label: {
            HStack(spacing: Spacing.sm) {
                Text(section.displayName)
                    .font(AppFont.headline)
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.down")
                    .font(AppFont.scaled(13, weight: .bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(AppColor.textPrimary)
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.sm)
            .frame(minHeight: Spacing.minimumHitTarget)
            .contentShape(Capsule())
            .glassControl(.capsule)
        }
        .accessibilityLabel(Text("Section"))
        .accessibilityValue(Text(section.displayName))
    }

    private var scrollingSectionControl: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                sectionControl
                    // Every label at its full single-line width, so the
                    // row grows past the screen and scrolls instead of
                    // truncating "Routines" at the edge.
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, Spacing.screenPadding)
            }
            .scrollClipDisabled()
            .onChange(of: section) { _, newSection in
                AppAnimation.with(AppAnimation.springSnappy) {
                    proxy.scrollTo(newSection, anchor: .center)
                }
            }
        }
    }

    private var sectionControl: some View {
        GlassSegmentedControl(
            options: Section.allCases,
            selected: sectionSelection,
            style: .prominent,
            label: { $0.displayName }
        )
    }

    /// Records the direction before the section changes, inside the same
    /// animation, so the incoming panel's transition already knows it.
    private var sectionSelection: Binding<Section> {
        Binding(
            get: { section },
            set: { newSection in
                let order = Section.allCases
                sectionMovedForward = (order.firstIndex(of: newSection) ?? 0) > (order.firstIndex(of: section) ?? 0)
                section = newSection
            }
        )
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .overview:
            TrainOverviewView(scrollPosition: $overviewScroll)
        case .routines:
            RoutinesView(path: $path)
        case .exercises:
            ExerciseLibraryView(browsing: exerciseBrowsing, transitionNamespace: zoomsIntoExercises ? exerciseTransition : nil)
        }
    }

    @ViewBuilder
    private func workoutDetailDestination(for id: UUID) -> some View {
        if let session = SwiftDataRepository.shared.loadWorkoutSession(id: id) {
            WorkoutSessionDetailView(session: session)
        } else {
            // Session was deleted between deep-link generation and
            // open — fall through to an empty state rather than
            // crashing on a stale UUID.
            EmptyStateView(
                icon: "questionmark.circle",
                title: "Workout not found",
                message: "This session may have been deleted."
            )
            .navigationTitle("Workout")
        }
    }
}

/// Reports to the Train header whether a section's scroll view has left
/// its top, so the page title can fold into the bar. Collapses past a
/// short scroll and opens again only back at the top, so a scroll that
/// rests between the two doesn't flicker the title.
private struct CollapsesTrainTitle: ViewModifier {
    @Environment(\.trainTitleCollapse) private var collapse

    func body(content: Content) -> some View {
        content.onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            if offset > 24 {
                collapse(true)
            } else if offset <= 4 {
                collapse(false)
            }
        }
    }
}

extension View {
    /// Lets this Train section's scrolling fold the tab's page title.
    func collapsesTrainTitle() -> some View {
        modifier(CollapsesTrainTitle())
    }
}

extension EnvironmentValues {
    /// Set by `TrainContainerView`; a section's scroll view calls it
    /// through `collapsesTrainTitle()`.
    @Entry var trainTitleCollapse: (Bool) -> Void = { _ in }

    /// Re-presents the in-progress workout's full-screen cover. Set by
    /// `TrainContainerView`, which owns that cover, so a screen deeper in
    /// the Train stack can offer "Resume" without holding the flag.
    @Entry var resumeActiveWorkout: () -> Void = {}
}

#Preview {
    TrainContainerView()
        .environment(DataStore(seedSampleData: true))
        .environment(AppState())
        .preferredColorScheme(.dark)
}
