import SwiftUI

/// Browse-and-filter view over the bundled exercise dataset. The
/// search bar matches against name, primary/secondary muscles, and
/// raw equipment string; the chip rows above the list filter by
/// collapsed muscle group and equipment kind. Single-select to keep
/// the UX legible — multi-select can come back when the dataset
/// surfaces enough categorical signal (e.g. tagged movement
/// patterns) to justify it.
///
/// The library service load is idempotent and runs in `.task` so the
/// initial render shows the SwiftUI search-bar skeleton immediately
/// instead of blocking on the JSON parse.
struct ExerciseLibraryView: View {
    @Bindable var browsing: ExerciseBrowsingState
    var transitionNamespace: Namespace.ID?
    @State private var library = ExerciseLibrary.shared
    @State private var isLoading = true
    @State private var showsBodyPicker = false
    /// Read so the list redraws and re-sorts when the name language flips.
    @AppStorage(ExerciseNames.storageKey) private var nameLanguage: String?

    var body: some View {
        VStack(spacing: 0) {
            filterShelf
                .background(AppColor.background)

            content
        }
        .pageBackground()
        .searchable(
            text: $browsing.query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text("Search exercises, muscles, equipment")
        )
        .task { await loadLibrary() }
        .sheet(isPresented: $showsBodyPicker) {
            BodyMusclePicker(selection: bodyPickSelection, equipment: browsing.equipmentFilter)
        }
    }

    private func loadLibrary() async {
        isLoading = true
        await library.load()
        isLoading = false
    }

    // MARK: - Filter shelf

    private var filterShelf: some View {
        ExerciseFilterShelf(
            muscle: $browsing.muscleFilter,
            equipment: $browsing.equipmentFilter,
            equipmentCounts: library.equipmentCounts(
                query: browsing.query.isEmpty ? nil : browsing.query,
                muscleGroup: browsing.muscleFilter
            )
        ) {
            bodyPickerButton
        } trailing: {
            ExerciseNameLanguageToggle(stored: $nameLanguage)
        }
    }

    /// Opens the body map. Icon only: the tiles beside it already name
    /// the regions, so a second text label read as a duplicate filter.
    private var bodyPickerButton: some View {
        Button {
            showsBodyPicker = true
        } label: {
            Image(systemName: "figure.arms.open")
                .font(AppFont.scaled(16, weight: .semibold))
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: Spacing.xxl + Spacing.xs, height: Spacing.xxl + Spacing.xs)
                .glassControl(.circle, interactive: false)
                .minimumHitArea()
        }
        .buttonStyle(.scalePress)
        .accessibilityLabel("Pick on body map")
        .accessibilityIdentifier("exercise-body-picker")
    }

    /// Picking on the body starts a fresh browse, so it drops any search
    /// text that would hide the exercises the picker just counted.
    private var bodyPickSelection: Binding<MuscleGroup?> {
        Binding(
            get: { browsing.muscleFilter },
            set: { group in
                if group != nil { browsing.query = "" }
                browsing.muscleFilter = group
            }
        )
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        // The filter sorts by the shown names; reading the choice here
        // re-runs it when the language flips.
        let _ = nameLanguage
        let results = library.filter(
            query: browsing.query.isEmpty ? nil : browsing.query,
            muscleGroup: browsing.muscleFilter,
            equipment: browsing.equipmentFilter
        )

        if !library.isLoaded && isLoading {
            ExerciseRowSkeletonList()
        } else if library.bundled.isEmpty {
            emptyLibraryState
        } else if results.isEmpty {
            noResultsState
        } else {
            list(for: results)
        }
    }

    private func list(for results: [Exercise]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                resultsCount(results.count)

                ForEach(results) { exercise in
                    VStack(spacing: 0) {
                        NavigationLink(value: TrainNavigation.exerciseDetail(exercise.id)) {
                            ExerciseRow(exercise: exercise)
                                .exerciseTransitionSource(id: exercise.id, namespace: transitionNamespace)
                        }
                        .buttonStyle(ScalePressStyle(pressedScale: 0.99))
                        .padding(.horizontal, Spacing.screenPadding)

                        if exercise.id != results.last?.id {
                            Divider()
                                .background(AppColor.glassBorder)
                                .padding(.leading, Spacing.screenPadding + ExerciseRow.tileSize + Spacing.md)
                        }
                    }
                    .id(exercise.id)
                }
            }
            .scrollTargetLayout()
            .padding(.bottom, Spacing.xxxl)
            .appAnimation(AppAnimation.springSnappy, value: results.map(\.id))
        }
        .scrollPosition(id: $browsing.visibleExerciseID, anchor: .top)
        .collapsesTrainTitle()
        .scrollDismissesKeyboard(.interactively)
    }

    private func resultsCount(_ count: Int) -> some View {
        HStack {
            Text("^[\(count) exercise](inflect: true)")
                .font(AppFont.footnote)
                .contentTransition(.numericText())
                .foregroundStyle(AppColor.textSecondary)
            Spacer()
            if browsing.muscleFilter != nil || browsing.equipmentFilter != nil || !browsing.query.isEmpty {
                Button("Clear filters") {
                    browsing.clear()
                }
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.accentPrimary)
            }
        }
        .padding(.horizontal, Spacing.screenPadding)
        .padding(.vertical, Spacing.sm)
    }

    private var noResultsState: some View {
        EmptyStateView(
            icon: "magnifyingglass",
            title: "No matches",
            message: "Try a different muscle group or clear the filters to widen your search.",
            // "Clear the filters" also lives in the filter shelf, which by
            // this point has usually scrolled out of reach.
            action: .init(title: "Clear filters", icon: "xmark.circle.fill") {
                browsing.clear()
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyLibraryState: some View {
        EmptyStateView(
            icon: "exclamationmark.triangle",
            title: "Library unavailable",
            message: "We couldn't load the exercise database. Tap Retry to try again.",
            action: .init(title: "Retry", icon: "arrow.clockwise") {
                library.reset()
                Task { await loadLibrary() }
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    NavigationStack {
        ExerciseLibraryView(browsing: ExerciseBrowsingState())
            .navigationDestination(for: TrainNavigation.self) { dest in
                switch dest {
                case .exerciseDetail(let id): ExerciseDetailView(exerciseID: id)
                case .routineBuilder(let id): RoutineBuilderView(routineID: id)
                case .workoutDetail, .workoutHistory: WorkoutHistoryView()
                }
            }
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
