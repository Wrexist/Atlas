import SwiftUI
import Charts

/// A bounded history window; never presents a failed read as no training.
struct ExerciseHistorySection: View {
    let exercise: Exercise
    @Environment(DataStore.self) private var dataStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var visits: [ExerciseHistoryEngine.Visit] = []
    @State private var loading = true
    @State private var failed = false
    @State private var expanded = false
    /// Bars grow in from zero the first time the chart shows.
    @State private var barsShown = false
    private var unit: MeasurementUnit { dataStore.profile.bodyMetrics.unit }

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Your history").font(AppFont.headline)
                Text("Last 90 days · Completed working sets")
                    .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
                if loading {
                    // Row-shaped, like the page's own loading state.
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        ForEach(0..<3, id: \.self) { _ in
                            SkeletonBlock(height: 36, cornerRadius: Spacing.smallCornerRadius)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Loading history…")
                } else if failed {
                    Text("Couldn't load your exercise history.")
                        .font(AppFont.callout)
                    Button("Retry", action: reload).minimumHitArea()
                } else if visits.isEmpty {
                    EmptyStateView(
                        icon: "clock.arrow.circlepath",
                        title: "No workouts logged yet",
                        message: "No completed working sets for this exercise in the last 90 days. Your next saved workout will appear here.",
                        style: .compact
                    )
                } else {
                    if visits.count > 1 { activityChart }
                    let shown = Array(visits.prefix(expanded ? visits.count : 3))
                    ForEach(shown) { visit in
                        if visit.id != shown.first?.id { Divider() }
                        visitRow(visit)
                    }
                    if visits.count > 3 {
                        Button(expanded ? "Show fewer" : "Show all \(visits.count) workouts") {
                            AppAnimation.with(AppAnimation.springSnappy) { expanded.toggle() }
                        }.minimumHitArea()
                    }
                    Text("Warm-ups and unfinished sets are excluded. Set counts describe logged activity, not strength or muscle activation.")
                        .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("exercise-history")
        .task(id: dataStore.trainingRevision) { reload() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { reload() } }
    }

    private var latestVisitID: UUID? { visits.first?.id }

        private var activityChart: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Working sets · Latest \(min(visits.count, 8)) workouts")
                .font(AppFont.subheadline)
            Chart(Array(visits.prefix(8).reversed())) { visit in
                BarMark(x: .value("Workout", visit.id.uuidString),
                        y: .value("Working sets", barsShown ? visit.sets.count : 0))
                    // Ink for the past, the one accent for the latest workout.
                    .foregroundStyle(visit.id == latestVisitID ? AppColor.accentPrimary : AppColor.textSecondary)
            }
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
            .chartYScale(domain: 0...max(1, visits.prefix(8).map(\.sets.count).max() ?? 1))
            .frame(height: 100)
            .accessibilityHidden(true)
            .onAppear {
                AppAnimation.with(AppAnimation.springSmooth) { barsShown = true }
            }
            Text("Oldest to newest. Exact dates and sets are listed below.")
                .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
        }
    }

    private func visitRow(_ visit: ExerciseHistoryEngine.Visit) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            NavigationLink {
                WorkoutSessionDetailView(session: visit.session)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(visit.name)
                            .font(AppFont.subheadline.weight(.semibold))
                            .foregroundStyle(AppColor.textPrimary)
                        Text(visit.date.formatted(date: .abbreviated, time: .shortened))
                            .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
                    }
                    Spacer(minLength: Spacing.sm)
                    Image(systemName: "chevron.right")
                        .font(AppFont.scaled(13, weight: .semibold))
                        .foregroundStyle(AppColor.textTertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: Spacing.minimumHitTarget)
                .contentShape(Rectangle())
            }
            // A row, not an action: the accent stays on actions.
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))
            .accessibilityHint("Opens the saved workout and editing options")
            Text("^[\(visit.sets.count) working set](inflect: true)").font(AppFont.caption2)
            ForEach(visit.sets) { set in
                Text(RecapFormat.set(set, unit: unit))
                    .font(AppFont.callout).monospacedDigit()
                    .foregroundStyle(AppColor.textSecondary)
            }
        }
    }

    /// Keeps the current visits on screen while refreshing; only the first
    /// load shows the spinner.
    private func reload() {
        failed = false
        let now = Date()
        guard let start = Calendar.current.date(byAdding: .day, value: -90, to: now) else {
            loading = false
            failed = true
            return
        }
        do {
            let sessions = try SwiftDataRepository.shared.loadWorkoutRecapWeek(in: start..<now.addingTimeInterval(1))
            visits = ExerciseHistoryEngine.visits(exerciseID: exercise.id, sessions: sessions,
                                                  catalog: [exercise.id: exercise])
        } catch {
            visits = []
            failed = true
        }
        loading = false
    }
}
