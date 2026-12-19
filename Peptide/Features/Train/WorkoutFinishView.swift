import SwiftUI

/// Presented only after a confirmed durable local save.
struct WorkoutFinishView: View {
    let unit: MeasurementUnit
    let onClose: () -> Void
    let celebratesSave: Bool
    /// Records this save set.
    private let savedPRs: [PRDetectionService.DetectedPR]
    @State private var store: WorkoutRecapStore
    @State private var summaryService = OnDeviceSummaryService.shared
    @State private var editing = false
    @State private var sharing = false
    @State private var announced = false
    @State private var celebrated = false
    @State private var showsConfetti = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(DataStore.self) private var dataStore

    init(session: WorkoutSession, detectedPRs: [PRDetectionService.DetectedPR],
         unit: MeasurementUnit, celebratesSave: Bool = true,
         onClose: @escaping () -> Void) {
        self.unit = unit
        self.onClose = onClose
        self.celebratesSave = celebratesSave
        self.savedPRs = detectedPRs
        _store = State(initialValue: WorkoutRecapStore(session: session, isReopened: !celebratesSave))
    }

    var body: some View {
        ScrollView {
            if let summary = store.summary {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    hero(summary)
                        .sectionAppear(index: 0)
                    // A ladder moving up is rarer than a PR: it leads.
                    if celebratesSave, !store.unlocks.isEmpty {
                        RecapSkillUnlocks(unlocks: store.unlocks)
                            .sectionAppear(index: 1)
                    }
                    // The peak of the workout goes straight under the
                    // headline, not below the weekly roll-up.
                    if !detectedPRs.isEmpty {
                        RecapNewPRs(prs: detectedPRs, entries: summary.entries, unit: unit)
                            .sectionAppear(index: 1)
                    }
                    if let facts = recapFacts(summary), let text = summaryService.text(for: facts) {
                        RecapSummaryLine(text: text)
                    }
                    VStack(alignment: .trailing, spacing: 0) {
                        RecapMetrics(summary: summary, unit: unit)
                        RecapCalculationNotes(summary: summary)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    .sectionAppear(index: 2)
                    // What the workout did for each muscle's week, right
                    // under the totals: the "you got stronger" moment.
                    RecapWeeklyVolume(session: summary.session)
                        .sectionAppear(index: 3)
                    GlassCard {
                        VStack(alignment: .leading, spacing: Spacing.md) {
                            Text("Muscle focus").font(AppFont.headline)
                            Text("Estimated from your logged exercises")
                                .font(AppFont.subheadline).foregroundStyle(AppColor.textSecondary)
                            RecapAnatomy(muscles: summary.muscles, animatesReveal: true)
                                .frame(maxWidth: 250).frame(maxWidth: .infinity)
                            RecapMuscleNames(muscles: summary.muscles)
                            RecapMissingMapping(count: summary.missingMappings)
                            NavigationLink {
                                WorkoutMuscleDetailsView(summary: summary, unit: unit)
                            } label: {
                                HStack {
                                    Text("View details")
                                    Spacer()
                                    Image(systemName: "chevron.right").accessibilityHidden(true)
                                }
                                .font(AppFont.subheadline)
                                .frame(minHeight: Spacing.minimumHitTarget)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(ScalePressStyle())
                            .accessibilityIdentifier("recap-muscles")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .sectionAppear(index: 4)
                    VStack(spacing: Spacing.sm) {
                        NavigationLink {
                            WorkoutRecapExercisesView(store: store, unit: unit)
                        } label: {
                            RecapNavigationRow(icon: "list.bullet") {
                                Text("^[\(summary.entries.count) exercise](inflect: true) · View workout")
                            }
                        }.buttonStyle(ScalePressStyle()).accessibilityIdentifier("recap-exercises")
                        NavigationLink {
                            WorkoutWeeklyProgressView(store: store, unit: unit)
                        } label: {
                            RecapNavigationRow(icon: "chart.bar.fill") {
                                if let week = store.week {
                                    Text("^[\(week.count) workout](inflect: true) \(week.phrase)")
                                } else {
                                    Text("Weekly progress unavailable")
                                }
                            }
                        }.buttonStyle(ScalePressStyle()).accessibilityIdentifier("recap-weekly")
                    }
                    .sectionAppear(index: 5)
                    // Below everything the recap reports: optional, and
                    // only right after the save.
                    if celebratesSave {
                        if let grams = proteinLeftToday {
                            RecapProteinLeft(grams: grams)
                        }
                        RecapSavorRow(day: summary.session.dayAnchor)
                    }
                    if store.metadataUnavailable {
                        Text("Exercise metadata is unavailable. Your saved sets are still shown.").font(AppFont.subheadline)
                        Button("Retry exercise metadata") { Task { await store.load() } }.frame(minHeight: Spacing.minimumHitTarget)
                    }
                }.padding(Spacing.screenPadding)
                    .task(id: recapFacts(summary)) {
                        if let facts = recapFacts(summary) { await summaryService.prepare(facts) }
                    }
            } else { ProgressView("Loading workout…").padding(Spacing.xxl) }
        }
        .background(AppColor.background.ignoresSafeArea())
        .foregroundStyle(AppColor.textPrimary).tint(AppColor.accentPrimary)
        .navigationTitle("Summary").navigationBarTitleDisplayMode(.inline)
        // Cards scrolling up stop at a hard edge instead of reading
        // through the title as a blurred ghost.
        .solidTopScrollEdge()
        .toolbarBackground(AppColor.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { editing = true }.frame(minHeight: Spacing.minimumHitTarget)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Spacing.xs) {
                RecapAction(title: String(localized: "Done"), action: onClose).accessibilityIdentifier("recap-done")
                Button { sharing = true } label: {
                    Label("Share workout", systemImage: "square.and.arrow.up")
                        .font(AppFont.subheadline).frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                }.disabled(store.summary == nil)
            }.padding(.horizontal, Spacing.screenPadding).padding(.top, Spacing.sm)
                // A pinned footer at the largest sizes would take a fifth
                // of the screen from the recap above it.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .background(AppColor.background)
        }
        .sheet(isPresented: $editing) {
            WorkoutSavedEditor(session: store.session, unit: unit) { edited in
                try store.saveEdits(edited)
            }
        }
        .sheet(isPresented: $sharing) {
            if let summary = store.summary { WorkoutShareView(summary: summary, unit: unit) }
        }
        .task {
            await store.load()
            if celebratesSave && !announced {
                announced = true
                celebrated = true
                Haptics.success()
                AccessibilityNotification.Announcement(String(localized: "Workout saved")).post()
                await celebratePRs()
            }
        }
        .refreshWorkoutRecap(store)
        .overlay {
            if showsConfetti {
                ConfettiView(colors: [AppColor.accentPrimary, AppColor.accentLight, AppColor.achievement])
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
    }

    /// Hidden once the workout is edited, from here or from the exercise
    /// list: the edit re-derives stored records, so these could name a set
    /// the user just corrected.
    private var detectedPRs: [PRDetectionService.DetectedPR] {
        store.wasEdited ? [] : savedPRs
    }

    /// Protein still to eat today, as the Now card counts it; nil without
    /// a target, once it's nearly met, or before anything is logged today:
    /// someone who doesn't log food would only see the whole target.
    private var proteinLeftToday: Int? {
        let eaten = dataStore.liveConsumption()
        guard eaten.caloriesKcal > 0 || eaten.proteinG > 0 else { return nil }
        let target = dataStore.profile.nutritionTargets?.proteinG
        return NowActionEngine.proteinLeft(target.map { max(0, $0 - eaten.proteinG) })
    }

    /// The week count only reads as "this week" when the recap charts the
    /// current week, not a past session's own week.
    private func recapFacts(_ summary: WorkoutRecapEngine.Summary) -> OnDeviceSummaryEngine.Facts? {
        let weekCount = store.week.flatMap { $0.isCurrent ? $0.count : nil }
        return OnDeviceSummaryEngine.workout(summary, newPRCount: detectedPRs.count, weekCount: weekCount, unit: unit)
    }

    /// A fresh save leads with the XP it earned and the level ring;
    /// reopening an old session from history leads with when it happened.
    @ViewBuilder
    private func hero(_ summary: WorkoutRecapEngine.Summary) -> some View {
        if celebratesSave, let gain = store.levelGain, gain.earnedXP > 0 {
            RecapLevelHero(gain: gain, name: summary.name, date: summary.session.dayAnchor) {
                Task { await burst() }
            }
        } else {
            header(summary)
        }
    }

    private func header(_ summary: WorkoutRecapEngine.Summary) -> some View {
        VStack(spacing: Spacing.sm) {
            if celebratesSave {
                Image(systemName: "checkmark.circle")
                    .font(AppFont.scaled(52, weight: .regular, relativeTo: .largeTitle))
                    .foregroundStyle(AppColor.success).accessibilityHidden(true)
                    .symbolEffect(.bounce, value: celebrated)
                Text("Workout saved").font(AppFont.title)
                Text(summary.name).font(AppFont.headline).multilineTextAlignment(.center)
                // The day and time it started, like history and the detail
                // header, so a workout past midnight reads as one day everywhere.
                Text(summary.session.dayAnchor.formatted(date: .abbreviated, time: .shortened))
                    .font(AppFont.subheadline).foregroundStyle(AppColor.textSecondary)
            } else {
                Text(summary.name).font(AppFont.title).multilineTextAlignment(.center)
                if summary.session.finishedAt != nil {
                    Text(summary.session.dayAnchor.formatted(date: .complete, time: .shortened))
                        .font(AppFont.subheadline).foregroundStyle(AppColor.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, Spacing.sm)
    }

    /// One burst for a fresh save that set a PR. Reduce Motion skips it.
    private func celebratePRs() async {
        guard celebratesSave, !detectedPRs.isEmpty else { return }
        await burst()
    }

    /// Confetti for a level-up or a PR; a second trigger while one is
    /// falling doesn't restart it.
    private func burst() async {
        guard !reduceMotion, !showsConfetti else { return }
        showsConfetti = true
        try? await Task.sleep(for: .seconds(2.5))
        showsConfetti = false
    }
}

/// The recap's tappable rows — weekly progress, the exercise list — on the
/// same card as everything around them, with a trailing chevron.
private struct RecapNavigationRow<Title: View>: View {
    let icon: String
    @ViewBuilder let title: Title

    var body: some View {
        GlassCard {
            HStack(spacing: Spacing.md) {
                // Capped so the glyph doesn't take the title's width at
                // accessibility sizes.
                Image(systemName: icon)
                    .foregroundStyle(AppColor.success)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
                title.font(AppFont.subheadline)
                Spacer(minLength: Spacing.sm)
                Image(systemName: "chevron.right")
                    .foregroundStyle(AppColor.textSecondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Spacing.minimumHitTarget)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

struct RecapNewPRs: View {
    let prs: [PRDetectionService.DetectedPR]
    let entries: [WorkoutRecapEngine.Entry]
    let unit: MeasurementUnit

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "trophy.fill")
                        .foregroundStyle(AppColor.achievement)
                        .accessibilityHidden(true)
                    Text("New PRs").font(AppFont.headline)
                }
                .accessibilityAddTraits(.isHeader)
                ForEach(prs, id: \.self) { pr in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(exerciseName(pr.exerciseID)).font(AppFont.subheadline)
                            Text(pr.kind.title)
                                .font(AppFont.caption2).foregroundStyle(AppColor.textSecondary)
                        }
                        Spacer(minLength: Spacing.sm)
                        Text(pr.kind.valueLabel(pr.value, unit: unit)).font(AppFont.headline).monospacedDigit().fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func exerciseName(_ id: String) -> String {
        entries.first { $0.exerciseID == id }?.name ?? String(localized: "Exercise")
    }
}

struct RecapMissingMapping: View {
    let count: Int
    var body: some View {
        if count > 0 {
            Text("Muscle mapping unavailable for ^[\(count) exercise](inflect: true)")
                .font(AppFont.subheadline).foregroundStyle(AppColor.textSecondary)
        }
    }
}

/// Caveats on the totals above, behind an info button rather than as
/// permanent fine print on the celebration screen.
struct RecapCalculationNotes: View {
    let summary: WorkoutRecapEngine.Summary

    private var hasNotes: Bool {
        summary.session.exercises.isEmpty || summary.duration == .unavailable || summary.duration == .notTracked
            || summary.volumeKg == nil || summary.excludedVolumeSets > 0 || summary.hasLegacyLoad
    }

    var body: some View {
        if hasNotes {
            RecapInfoButton(title: "How these are counted") {
                if summary.session.exercises.isEmpty { Text("No exercise or set details were recorded for this workout.") }
                if summary.duration == .unavailable { Text("Duration unavailable: no valid elapsed time was recorded.") }
                if summary.duration == .notTracked { Text("This workout was logged without a timer.") }
                if summary.volumeKg == nil { Text("No supported external-load volume recorded.") }
                else if summary.excludedVolumeSets > 0 {
                    Text("Volume excludes ^[\(summary.excludedVolumeSets) set](inflect: true) without supported external-load measurements.")
                }
                if summary.hasLegacyLoad { Text("Volume uses loads as entered. No equipment multiplier is assumed.") }
            }
        }
    }
}
