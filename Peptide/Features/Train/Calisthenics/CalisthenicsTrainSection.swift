import SwiftUI

/// Calisthenics on the Train tab: one card. Before the intro it invites;
/// after, it shows the lead skill's step moving inside a ring that fills
/// with the sessions at target, and starts today's session. Tapping the
/// card opens every ladder. Hidden while a workout runs, like the start
/// buttons above it.
struct CalisthenicsTrainSection: View {
    /// Every finished workout, newest first.
    let history: [WorkoutSession]

    @Environment(DataStore.self) private var dataStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var sessionService = WorkoutSessionService.shared
    @State private var showsIntro = false
    @State private var showsSkills = false
    @State private var startsAfterDismiss = false

    private static let figureDiameter: CGFloat = 84

    private var preferences: CalisthenicsPreferences? {
        dataStore.profile.trainingPreferences?.calisthenics
    }

    private var activePreferences: CalisthenicsPreferences? {
        preferences.flatMap { $0.enabled ? $0 : nil }
    }

    private var logs: [SkillLadderEngine.Log] {
        CalisthenicsSessionEngine.logs(from: history)
    }

    private var statuses: [SkillLadderEngine.Status] {
        guard let activePreferences else { return [] }
        return CalisthenicsSessionEngine.statuses(activePreferences, logs: logs)
    }

    var body: some View {
        if sessionService.activeSession == nil {
            card
                .sheet(isPresented: $showsIntro) {
                    CalisthenicsIntroSheet(initial: preferences, history: logs) { save($0) }
                }
                .sheet(isPresented: $showsSkills, onDismiss: startIfAsked) {
                    if let activePreferences {
                        CalisthenicsSkillsSheet(
                            preferences: activePreferences,
                            statuses: statuses,
                            logs: logs,
                            onStart: { startsAfterDismiss = true },
                            onEdit: { showsIntroAfterSkills() },
                            onTurnOff: turnOff
                        )
                    }
                }
        }
    }

    // MARK: Card

    @ViewBuilder
    private var card: some View {
        if let activePreferences, let lead = CalisthenicsSessionEngine.headline(statuses, preferences: activePreferences) {
            activeCard(lead)
        } else {
            inviteCard
        }
    }

    private func activeCard(_ lead: SkillLadderEngine.Status) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Button {
                Haptics.selection()
                showsSkills = true
            } label: {
                cardHeader(lead)
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))
            .accessibilityIdentifier("calisthenics-card")
            GlassButton(title: "Start calisthenics", icon: "figure.strengthtraining.functional", style: .primary, isFullWidth: true) {
                Haptics.impact(.medium)
                start()
            }
            .accessibilityIdentifier("calisthenics-start")
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    /// Figure beside the text, or above it at accessibility sizes so the
    /// words keep the full width.
    private var rowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.md))
            : AnyLayout(HStackLayout(spacing: Spacing.lg))
    }

    private func cardHeader(_ lead: SkillLadderEngine.Status) -> some View {
        let ladder = CalisthenicsLadder.ladder(lead.ladder)
        return rowLayout {
            MetricRing(
                progress: Double(lead.sessionsAtTarget) / Double(SkillLadderEngine.sessionsToAdvance),
                diameter: Self.figureDiameter,
                strokeWidth: 5,
                gradient: [AppColor.accentDark, AppColor.accentPrimary],
                raised: true
            ) {
                if let motion = SkillPose.motion(for: lead.step.exerciseID, loaded: lead.step.addsLoad) {
                    SkillMotionFigure(motion: motion)
                        .padding(Spacing.xs)
                }
            }
            .frame(width: Self.figureDiameter, height: Self.figureDiameter)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Calisthenics")
                    .font(AppFont.caption2.weight(.semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .textCase(.uppercase)
                Text(ExerciseLibrary.shared.displayName(for: lead.step.exerciseID))
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                Text("\(ladder.title) · step \(lead.stepIndex + 1) of \(ladder.steps.count)")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                Text(CalisthenicsCopy.prescription(lead.prescription))
                    .font(AppFont.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(AppColor.textPrimary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(AppFont.footnote.weight(.semibold))
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    private var inviteCard: some View {
        Button {
            Haptics.selection()
            showsIntro = true
        } label: {
            rowLayout {
                if let motion = SkillPose.motion(for: "Front_Lever") {
                    SkillMotionFigure(motion: motion)
                        .frame(width: Self.figureDiameter, height: Self.figureDiameter)
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Calisthenics")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("Bodyweight skills, step by step: front lever, handstand, L-sit, more pull-ups.")
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(AppFont.footnote.weight(.semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.cardPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityIdentifier("calisthenics-invite")
    }

    // MARK: Actions

    private func save(_ new: CalisthenicsPreferences) {
        var training = dataStore.profile.trainingPreferences ?? TrainingPreferences()
        training.calisthenics = new
        dataStore.updateTrainingPreferences(training)
    }

    private func turnOff() {
        guard var off = preferences else { return }
        off.enabled = false
        save(off)
    }

    private func showsIntroAfterSkills() {
        showsSkills = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            showsIntro = true
        }
    }

    private func startIfAsked() {
        guard startsAfterDismiss else { return }
        startsAfterDismiss = false
        start()
    }

    /// Today's session from the ladders, lightened by the same signals the
    /// gym workout uses: a lighter day (sleep, recovery, shift, illness)
    /// and a deload week.
    private func start() {
        guard activePreferences != nil else { return }
        let now = Date.now
        let lighterDay = NowInputReader.lighterDay(dataStore: dataStore, readiness: sessionService.readiness, now: now) != nil
        let deload = !sessionService.isDeloadDeclined
            && DeloadEngine.reason(history: history, now: now, calendar: .current, plan: dataStore.profile.program) != nil
        let routine = CalisthenicsSessionEngine.routine(
            statuses: statuses, logs: logs, lighterDay: lighterDay, deload: deload, now: now
        )
        sessionService.startWorkout(routine: routine, linksRoutine: false, now: now)
    }
}

/// Shared wording for ladder targets.
enum CalisthenicsCopy {
    static func prescription(_ prescription: SkillLadderEngine.Prescription) -> String {
        switch prescription.metric {
        case .reps: String(localized: "\(prescription.sets) × \(prescription.perSet) reps")
        case .seconds: String(localized: "\(prescription.sets) × \(prescription.perSet) s")
        }
    }

    static func target(_ step: CalisthenicsLadder.Step) -> String {
        switch step.metric {
        case .reps: String(localized: "\(step.sets) × \(step.target) reps")
        case .seconds: String(localized: "\(step.sets) × \(step.target) s")
        }
    }

    static func value(_ value: Int, metric: CalisthenicsLadder.Metric) -> String {
        switch metric {
        case .reps: String(localized: "\(value) reps")
        case .seconds: String(localized: "\(value) s")
        }
    }
}
