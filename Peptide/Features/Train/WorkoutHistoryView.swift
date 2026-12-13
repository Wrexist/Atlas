import SwiftUI

/// Real history list — replaces the hardcoded "No workouts logged
/// yet" placeholder that persisted forever even after 30 finished
/// workouts (audit Train C2). Reads from SwiftDataRepository and
/// groups by month so the user can scan through their year.
struct WorkoutHistoryView: View {
    @State private var groupedSessions: [MonthGroup] = []
    @State private var hasLoaded: Bool = false
    /// Grows a page at a time so long-time users can reach older months
    /// without the first open decoding years of sessions.
    @State private var fetchLimit = SwiftDataRepository.workoutHistoryFetchLimit
    @State private var hasOlderSessions = false
    @State private var sessionService = WorkoutSessionService.shared
    /// Workouts other apps saved to Apple Health, newest first, as Health
    /// typed them. Empty unless Health is connected on this device.
    @State private var healthWorkouts: [ImportedCardioWorkout] = []
    /// `healthWorkouts` with the types the user picked laid over them.
    @State private var cardio: [ImportedCardioWorkout] = []
    /// Health was connected before workouts joined the read types, so
    /// the user hasn't been asked for them yet.
    @State private var needsWorkoutAccess = false
    @State private var inspectedCardio: ImportedCardioWorkout?
    /// The Health list opens capped, so a Watch that records every walk
    /// doesn't push Atlas's own workouts a month of rows down.
    @State private var showsAllCardio = false
    private static let cardioPreviewCount = 3
    @Environment(DataStore.self) private var dataStore
    @ScaledMetric(relativeTo: .headline) private var activityIconWidth: CGFloat = 28

    private var unit: MeasurementUnit { dataStore.profile.bodyMetrics.unit }

    /// Health workouts minus those whose exercises were logged in Atlas,
    /// which appear as Atlas workouts below instead.
    private var shownCardio: [ImportedCardioWorkout] {
        CardioWorkoutEngine.unlogged(cardio, sessions: groupedSessions.flatMap(\.sessions))
    }

    /// Explicit type rather than a `.init` shorthand inside the call —
    /// leading-dot syntax in an optional-typed ternary is the kind of
    /// inference that reads fine and resolves badly.
    private var startAction: EmptyStateView.Action? {
        guard sessionService.activeSession == nil else { return nil }
        return EmptyStateView.Action(title: "Start a workout", icon: "play.fill") {
            sessionService.startWorkout()
        }
    }

    var body: some View {
        Group {
            if !hasLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if groupedSessions.isEmpty && shownCardio.isEmpty && !needsWorkoutAccess {
                EmptyStateView(
                    icon: "calendar",
                    title: "No workouts logged yet",
                    message: "Once you finish your first session, it'll show up here, grouped by month.",
                    // TrainContainerView presents the active workout as soon
                    // as `activeSession` appears, so starting one here needs
                    // no plumbing back through the parent.
                    action: startAction
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content
            }
        }
        .onAppear(perform: reload)
        // A workout finished or edited elsewhere bumps the training revision.
        .onChange(of: dataStore.trainingRevision) { _, _ in reload() }
        .task(id: dataStore.profile.healthConnected) { await loadCardio() }
        // A type picked on another device arrives with the synced profile.
        .onChange(of: dataStore.profile.workoutTypeOverrides) { _, overrides in
            cardio = WorkoutTypeOverrideStore.applied(overrides, to: healthWorkouts)
        }
        .sheet(item: $inspectedCardio) { workout in
            CardioWorkoutDetailSheet(
                workout: workout,
                unit: unit,
                isTypeOverridden: isTypeOverridden(workout),
                onPickType: { setType($0, for: workout.id) }
            )
        }
    }

    /// Always hosted inside TrainContainerView's `NavigationStack`, so it
    /// pushes through that stack's `TrainNavigation` destinations rather
    /// than nesting a stack of its own.
    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.lg, pinnedViews: [.sectionHeaders]) {
                if !shownCardio.isEmpty || needsWorkoutAccess {
                    cardioSection
                }
                ForEach(groupedSessions, id: \.month) { group in
                    Section {
                        VStack(spacing: Spacing.sm) {
                            ForEach(group.sessions) { session in
                                NavigationLink(value: TrainNavigation.workoutDetail(session.id)) {
                                    row(for: session)
                                }
                                .buttonStyle(ScalePressStyle(pressedScale: 0.98))
                            }
                        }
                    } header: {
                        sectionHeader(
                            group.month.formatted(.dateTime.month(.wide).year()),
                            detail: Text("^[\(group.sessions.count) workout](inflect: true)")
                        )
                    }
                }
                if hasOlderSessions {
                    GlassButton(title: "Load older workouts", icon: "clock.arrow.circlepath", style: .secondary) {
                        fetchLimit += SwiftDataRepository.workoutHistoryFetchLimit
                        reload()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.bottom, Spacing.xxxl)
        }
    }

    /// The month's workout count sits beside its name, so a long history
    /// scans as a tally per month rather than an unbroken list.
    private func sectionHeader(_ label: String, detail: Text?) -> some View {
        HStack {
            Text(label)
                .font(AppFont.eyebrow)
                .tracking(1.2)
                .foregroundStyle(AppColor.textSecondary)
            Spacer()
            if let detail {
                detail
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, Spacing.xs)
        .padding(.vertical, Spacing.sm)
        .background(AppColor.background)
    }

    private func row(for session: WorkoutSession) -> some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(session.displayDate)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                Text(session.displayName)
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                Text(summaryLine(for: session))
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
            }
            Spacer(minLength: Spacing.sm)
            if let duration = session.durationLabel {
                Label(duration, systemImage: "clock")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
                    .monospacedDigit()
                    .fixedSize()
            }
            Image(systemName: "chevron.right")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(Spacing.md)
        .contentShape(Rectangle())
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Apple Health workouts

    /// Runs, rides and walks other apps recorded, above Atlas's own
    /// sessions, with this week's total minutes in the header.
    private var cardioSection: some View {
        Section {
            VStack(spacing: Spacing.sm) {
                if needsWorkoutAccess {
                    GlassEntryRow(
                        icon: "figure.run",
                        title: "Show workouts from Apple Health",
                        subtitle: Text("Runs, rides and walks from your Apple Watch or other apps"),
                        action: requestWorkoutAccess
                    )
                    .accessibilityHint("Asks Apple Health for access to workouts")
                }
                let cardio = shownCardio
                ForEach(showsAllCardio ? cardio : Array(cardio.prefix(Self.cardioPreviewCount))) { workout in
                    Button {
                        inspectedCardio = workout
                    } label: {
                        cardioRow(for: workout)
                    }
                    .buttonStyle(ScalePressStyle(pressedScale: 0.98))
                    .contextMenu {
                        WorkoutTypeMenuItems(
                            current: workout.activity,
                            isOverridden: isTypeOverridden(workout),
                            onPick: { setType($0, for: workout.id) }
                        )
                    }
                }
                if cardio.count > Self.cardioPreviewCount {
                    Button(showsAllCardio ? "Show fewer" : "Show all (\(cardio.count))") {
                        AppAnimation.with(AppAnimation.springSnappy) { showsAllCardio.toggle() }
                    }
                    .font(AppFont.subheadline)
                    .minimumHitArea()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } header: {
            sectionHeader(
                String(localized: "From Apple Health"),
                detail: shownCardio.isEmpty ? nil : Text("\(CardioWorkoutEngine.minutesThisWeek(shownCardio)) min this week")
            )
        }
    }

    private func cardioRow(for workout: ImportedCardioWorkout) -> some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            Image(systemName: workout.activity.symbol)
                .font(AppFont.scaled(20, weight: .semibold))
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: activityIconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(workout.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                Text(workout.activity.name)
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                if workout.activity == .other {
                    Text("Choose type")
                        .font(AppFont.footnote)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppColor.accentLight)
                }
                Text(CardioWorkoutEngine.summary(of: workout, unit: unit))
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
            }
            Spacer(minLength: Spacing.sm)
            Label(CardioWorkoutEngine.durationLabel(workout.duration), systemImage: "clock")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textSecondary)
                .monospacedDigit()
                .fixedSize()
            Image(systemName: "chevron.right")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(Spacing.md)
        .contentShape(Rectangle())
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .combine)
    }

    /// Reads only while Health is connected here, so a user who never
    /// connected sees nothing new.
    private func loadCardio() async {
        #if DEBUG
        if HealthWorkoutsFixture.isRequested {
            healthWorkouts = HealthWorkoutsFixture.workouts()
            cardio = WorkoutTypeOverrideStore.applied(dataStore.profile.workoutTypeOverrides, to: healthWorkouts)
            return
        }
        #endif
        dataStore.adoptLegacyWorkoutTypeOverrides()
        let health = HealthKitService.shared
        guard dataStore.profile.healthConnected, health.isAvailable else {
            healthWorkouts = []
            cardio = []
            needsWorkoutAccess = false
            return
        }
        needsWorkoutAccess = await health.hasUnrequestedWorkoutReadTypes()
        healthWorkouts = await health.externalWorkouts(days: CardioWorkoutEngine.historyWindowDays)
        cardio = WorkoutTypeOverrideStore.applied(dataStore.profile.workoutTypeOverrides, to: healthWorkouts)
    }

    /// Shown as something other than what Health recorded.
    private func isTypeOverridden(_ workout: ImportedCardioWorkout) -> Bool {
        healthWorkouts.first { $0.id == workout.id }.map { $0.activity != workout.activity } ?? false
    }

    /// Saves the picked type and shows it at once, in the list and in the
    /// open sheet. Picking Health's own type (or nil) clears the pick.
    private func setType(_ activity: CardioActivity?, for workoutID: UUID) {
        Haptics.selection()
        let recorded = healthWorkouts.first { $0.id == workoutID }?.activity
        dataStore.setWorkoutType(activity == recorded ? nil : activity, forHealthWorkout: workoutID)
        cardio = WorkoutTypeOverrideStore.applied(dataStore.profile.workoutTypeOverrides, to: healthWorkouts)
        if inspectedCardio?.id == workoutID {
            inspectedCardio = cardio.first { $0.id == workoutID }
        }
    }

    private func requestWorkoutAccess() {
        Task {
            _ = await HealthKitService.shared.requestAuthorization()
            await loadCardio()
        }
    }

    private func summaryLine(for session: WorkoutSession) -> String {
        let exercises = session.loggedExerciseCount == 1
            ? String(localized: "1 exercise")
            : String(localized: "\(session.loggedExerciseCount) exercises")
        let sets = session.completedSetCount == 1
            ? String(localized: "1 set")
            : String(localized: "\(session.completedSetCount) sets")
        guard session.totalVolumeKg > 0 else { return "\(exercises) · \(sets)" }
        return "\(exercises) · \(sets) · \(unit.workoutVolumeLabel(session.totalVolumeKg))"
    }

    // MARK: - Grouping

    private struct MonthGroup: Hashable {
        /// Start of the calendar month.
        let month: Date
        var sessions: [WorkoutSession]
    }

    /// Newest month first, newest session first within each month.
    private static func group(_ sessions: [WorkoutSession], calendar: Calendar = .current) -> [MonthGroup] {
        let sorted = sessions.sorted { $0.dayAnchor > $1.dayAnchor }
        var groups: [MonthGroup] = []
        for session in sorted {
            let month = calendar.dateInterval(of: .month, for: session.dayAnchor)?.start ?? session.day(in: calendar)
            if groups.last?.month == month {
                groups[groups.count - 1].sessions.append(session)
            } else {
                groups.append(MonthGroup(month: month, sessions: [session]))
            }
        }
        return groups
    }

    private func reload() {
        let page = SwiftDataRepository.shared.loadWorkoutSessionPage(limit: fetchLimit)
        hasOlderSessions = page.reachedLimit
        groupedSessions = Self.group(page.sessions.filter { $0.finishedAt != nil })
        hasLoaded = true
    }
}

private extension WorkoutSession {
    /// "Mon, Aug 12" in the user's locale — the row header.
    var displayDate: String {
        dayAnchor.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// The recap's duration, so history, detail and recap agree. Nil when
    /// the workout's time wasn't tracked or can't be trusted.
    var durationLabel: String? {
        let duration = WorkoutRecapEngine.duration(of: self)
        guard case .tracked = duration else { return nil }
        return duration.label
    }
}
