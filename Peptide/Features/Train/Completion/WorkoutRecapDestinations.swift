import SwiftUI

struct WorkoutRecapExercisesView: View {
    let store: WorkoutRecapStore
    let unit: MeasurementUnit
    @State private var editing = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if let summary = store.summary {
                    Text("^[\(summary.entries.count) exercise](inflect: true)").font(AppFont.subheadline)
                    ForEach(summary.entries) { entry in
                        NavigationLink {
                            WorkoutRecapExerciseDetail(store: store, entryID: entry.id, unit: unit)
                        } label: {
                            GlassCard {
                                VStack(alignment: .leading, spacing: Spacing.md) {
                                    HStack(alignment: .top, spacing: Spacing.md) {
                                        ExerciseImageView(exercise: ExerciseLibrary.shared.lookup(id: entry.exerciseID))
                                            .frame(width: 64, height: 76)
                                        VStack(alignment: .leading, spacing: Spacing.xs) {
                                            Text(entry.name).font(AppFont.headline)
                                            Text("^[\(entry.sets.count) working set](inflect: true)").font(AppFont.subheadline)
                                            if let volume = entry.volumeKg {
                                                Text(RecapFormat.volume(volume, unit: unit)).font(AppFont.subheadline)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").accessibilityHidden(true)
                                    }
                                    ForEach(entry.sets) { set in
                                        RecapSetRow(set: set, number: summary.session.workingNumber(of: set, inEntry: entry.id), unit: unit)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.buttonStyle(.plain)
                    }
                    if summary.entries.isEmpty {
                        Text(summary.session.exercises.isEmpty ? "No exercise or set details were recorded for this workout." : "No completed working sets in this workout.")
                    }
                }
            }.padding(Spacing.screenPadding)
        }
        .recapScreen(title: String(localized: "Exercises"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = true }.minimumHitArea() }
        }
        .sheet(isPresented: $editing) {
            WorkoutSavedEditor(session: store.session, unit: unit) { edited in
                try store.saveEdits(edited)
            }
        }
    }
}

struct RecapSetRow: View {
    let set: SetEntry
    /// Its place among the entry's working sets, as the live workout
    /// numbers it; nil for a warm-up. `set.index` counts warm-ups too, so
    /// a filtered list read "Set 3, 4, 5" with nothing before them.
    let number: Int?
    let unit: MeasurementUnit
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title).foregroundStyle(AppColor.textSecondary)
            Text(RecapFormat.set(set, unit: unit)).monospacedDigit()
        }.font(AppFont.subheadline).accessibilityElement(children: .combine)
    }

    /// "Set 2 · Unfinished", or "Warm-up".
    private var title: String {
        [
            number.map { String(localized: "Set \($0)") } ?? String(localized: "Warm-up"),
            set.completed ? nil : String(localized: "Unfinished"),
        ].compactMap { $0 }.joined(separator: " · ")
    }
}

struct WorkoutRecapExerciseDetail: View {
    let store: WorkoutRecapStore
    let entryID: UUID
    let unit: MeasurementUnit
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if let entry = store.session.exercises.first(where: { $0.id == entryID }) {
                    Text(ExerciseLibrary.shared.displayName(for: entry.exerciseID)).font(AppFont.title2)
                    Text("All logged sets").font(AppFont.headline)
                    Text("Warm-ups and unfinished sets are excluded from completion totals.")
                        .font(AppFont.subheadline).foregroundStyle(AppColor.textSecondary)
                    ForEach(entry.sets.sorted { $0.index < $1.index }) { set in
                        GlassCard {
                            RecapSetRow(set: set, number: entry.workingNumber(of: set), unit: unit)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if let note = entry.note, !note.isEmpty { Text(note).font(AppFont.body) }
                }
            }.padding(Spacing.screenPadding)
        }.recapScreen(title: String(localized: "Exercise details"))
    }
}

struct WorkoutMuscleDetailsView: View {
    let summary: WorkoutRecapEngine.Summary
    let unit: MeasurementUnit
    @State private var showsList = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                GlassSegmentedControl(
                    options: [false, true],
                    selected: $showsList,
                    label: { $0 ? "Muscle list" : "Muscle map" }
                )
                if showsList {
                    muscleList
                } else {
                    RecapAnatomy(muscles: summary.muscles).frame(maxWidth: 420).frame(maxWidth: .infinity)
                    RecapMuscleNames(muscles: summary.muscles)
                }
                RecapMissingMapping(count: summary.missingMappings)
                if summary.muscles.isEmpty { Text("No muscle mapping is available for these logged exercises.") }
            }.padding(Spacing.screenPadding)
        }.recapScreen(title: String(localized: "Muscle details"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                RecapInfoButton(title: "About muscle mapping", showsTitle: false) {
                    Text("Highlights are estimated from your logged exercises and completed working sets. They are not a direct measurement of muscle activation.")
                    Text("Warm-ups and unfinished sets are excluded. One set can contribute to several muscles; these counts must not be added to find workout sets.")
                    Text("A muscle can be primary in one exercise and supporting in another. Primary takes precedence on the map; exercise details show both roles. Gray means not highlighted by this mapping, not unused.")
                }
            }
        }
    }

    @ViewBuilder private var muscleList: some View {
        Text("Trained muscles").font(AppFont.headline)
        ForEach(summary.muscles) { muscle in
            NavigationLink {
                WorkoutMuscleContributionsView(muscle: muscle, session: summary.session, unit: unit)
            } label: {
                GlassCard {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: muscle.role == .primary ? "circle.fill" : "circle.lefthalf.filled")
                            .foregroundStyle(muscle.role == .primary ? AppColor.trainingPrimaryMuscle : AppColor.trainingSecondaryMuscle)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text(muscle.displayName).font(AppFont.headline)
                            Text("\(muscle.role.displayName) · ^[\(muscle.setCount) contributing set](inflect: true)")
                                .font(AppFont.subheadline).foregroundStyle(AppColor.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.buttonStyle(.plain).accessibilityIdentifier("recap-muscle-\(muscle.id)")
        }
    }
}

struct WorkoutMuscleContributionsView: View {
    let muscle: WorkoutRecapEngine.Muscle
    let session: WorkoutSession
    let unit: MeasurementUnit
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                Text("^[\(muscle.setCount) contributing working set](inflect: true)").font(AppFont.headline)
                ForEach(muscle.contributions) { contribution in
                    GlassCard {
                        VStack(alignment: .leading, spacing: Spacing.md) {
                            Text(contribution.name).font(AppFont.headline)
                            Text(contribution.role.displayName).font(AppFont.subheadline)
                            ForEach(contribution.sets) { set in
                                RecapSetRow(set: set, number: session.workingNumber(of: set, inEntry: contribution.entryID), unit: unit)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.padding(Spacing.screenPadding)
        }.recapScreen(title: muscle.displayName)
    }
}

struct WorkoutWeeklyProgressView: View {
    let store: WorkoutRecapStore
    let unit: MeasurementUnit
    @State private var summaryService = OnDeviceSummaryService.shared
    var body: some View {
        ScrollView {
            if let week = store.week {
                weeklyContent(week)
            } else if store.historyUnavailable {
                VStack(spacing: Spacing.lg) {
                    Text("Weekly progress is unavailable.")
                    Button("Retry") { Task { await store.load() } }.minimumHitArea()
                }.padding(Spacing.screenPadding)
            } else { ProgressView("Loading weekly progress…").padding(Spacing.screenPadding) }
        }.recapScreen(title: store.week?.title ?? String(localized: "This week"))
            .refreshWorkoutRecap(store)
    }

    private func weeklyContent(_ week: WorkoutRecapEngine.Week) -> some View {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                HStack(alignment: .firstTextBaseline) {
                    Text("^[\(week.count) workout](inflect: true) \(week.phrase)").font(AppFont.title2)
                    Spacer(minLength: Spacing.sm)
                    RecapInfoButton(title: "How workouts are counted", showsTitle: false) {
                        Text("Workouts are grouped by their start date in your current calendar and time zone. Finished workouts with working sets and saved manual workouts count. Warm-up-only and unfinished sessions are excluded.")
                    }
                }
                if let facts = OnDeviceSummaryEngine.week(week, unit: unit), let text = summaryService.text(for: facts) {
                    RecapSummaryLine(text: text)
                }
                GlassCard {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        Text("Completed workouts per day").font(AppFont.headline)
                        HStack(alignment: .bottom, spacing: Spacing.sm) {
                            ForEach(week.days) { day in
                                VStack(spacing: Spacing.sm) {
                                    Text(day.count.formatted()).font(AppFont.subheadline).monospacedDigit()
                                    RoundedRectangle(cornerRadius: Spacing.iconCornerRadius)
                                        .fill(day.count > 0 ? AppColor.accentFill : AppColor.surfaceSecondary)
                                        .frame(height: day.count == 0 ? 2 : 100 * CGFloat(day.count) / CGFloat(max(1, week.days.map(\.count).max() ?? 1)))
                                    Text(day.date.formatted(.dateTime.weekday(.narrow))).font(AppFont.subheadline)
                                }.frame(maxWidth: .infinity)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(Text("\(day.date.formatted(.dateTime.weekday(.wide))), ^[\(day.count) workout](inflect: true)"))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let volume = week.volumeKg {
                    GlassCard {
                        VStack(alignment: .leading, spacing: Spacing.sm) {
                            Text("Recorded volume \(week.phrase)").font(AppFont.headline)
                            Text(RecapFormat.volume(volume, unit: unit)).font(AppFont.title2).monospacedDigit()
                            Text("Supported external-load sets only. More logged volume is not a direct measure of strength.")
                                .font(AppFont.subheadline).foregroundStyle(AppColor.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if week.count == 0 {
                    EmptyStateView(
                        icon: "calendar",
                        title: "No workouts logged yet",
                        message: week.isCurrent ? "No completed workouts this week yet." : "No completed workouts that week.",
                        style: .compact
                    )
                }
            }.padding(Spacing.screenPadding)
                .task(id: OnDeviceSummaryEngine.week(week, unit: unit)) {
                    if let facts = OnDeviceSummaryEngine.week(week, unit: unit) { await summaryService.prepare(facts) }
                }
    }
}

/// Refreshes the current-calendar projection when a visible recap crosses a
/// day/time-zone boundary, or returns from the background. No polling timer.
private struct RecapRefreshModifier: ViewModifier {
    let store: WorkoutRecapStore
    @Environment(\.scenePhase) private var scenePhase
    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await store.load() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                Task { await store.load() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                Task { await store.load() }
            }
    }
}

extension View {
    func refreshWorkoutRecap(_ store: WorkoutRecapStore) -> some View {
        modifier(RecapRefreshModifier(store: store))
    }
    func recapScreen(title: String) -> some View {
        background(AppColor.background.ignoresSafeArea())
            .foregroundStyle(AppColor.textPrimary).tint(AppColor.accentPrimary)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}
