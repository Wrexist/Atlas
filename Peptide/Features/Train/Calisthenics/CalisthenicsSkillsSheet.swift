import SwiftUI

/// Every ladder the setup trains. The goal skills lead, each as its moving
/// figure in a ring with the whole ladder under it; a step unlocked since
/// the user last looked plays its unlock once, and the best set of each
/// recent session draws its curve. The strength ladders follow as compact
/// rows with today's target.
struct CalisthenicsSkillsSheet: View {
    let preferences: CalisthenicsPreferences
    let statuses: [SkillLadderEngine.Status]
    /// Every finished workout as ladder logs, for the goal curves.
    let logs: [SkillLadderEngine.Log]
    let onStart: () -> Void
    let onEdit: () -> Void
    let onTurnOff: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Read before the first frame: the strip sets up its unlock in init.
    @State private var unseen: Set<String>

    /// The unlocks already celebrated, as "ladder:step", so reopening the
    /// sheet, or opening it after the workout recap showed the unlock,
    /// doesn't replay them.
    private static let celebratedKey = "calisthenics.celebratedSteps"

    init(
        preferences: CalisthenicsPreferences,
        statuses: [SkillLadderEngine.Status],
        logs: [SkillLadderEngine.Log],
        onStart: @escaping () -> Void,
        onEdit: @escaping () -> Void,
        onTurnOff: @escaping () -> Void
    ) {
        self.preferences = preferences
        self.statuses = statuses
        self.logs = logs
        self.onStart = onStart
        self.onEdit = onEdit
        self.onTurnOff = onTurnOff
        let seen = Self.seen(UserDefaults.standard.string(forKey: Self.celebratedKey) ?? "")
        _unseen = State(initialValue: Set(statuses.filter { $0.move == .advanced }.map(Self.key).filter { !seen.contains($0) }))
    }

    private static let rowFigure: CGFloat = 56
    /// How far back a goal's curve reaches.
    private static let curveWeeks = 12

    private var goalStatuses: [SkillLadderEngine.Status] {
        statuses.filter { preferences.goals.contains($0.ladder) }
    }

    private var strengthStatuses: [SkillLadderEngine.Status] {
        statuses.filter { !preferences.goals.contains($0.ladder) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    ForEach(goalStatuses, id: \.ladder) { status in
                        goalCard(status)
                    }
                    strengthSection
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.vertical, Spacing.lg)
                .readableContentWidth()
            }
            .safeAreaInset(edge: .bottom) { startButton }
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle(Text("Calisthenics"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button(action: onEdit) {
                            Label("Change goals and levels", systemImage: "slider.horizontal.3")
                        }
                        Button(role: .destructive) {
                            onTurnOff()
                            dismiss()
                        } label: {
                            Label("Turn off calisthenics", systemImage: "power")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .accessibilityLabel(Text("Options"))
                    }
                }
            }
            .onAppear(perform: noteUnlocks)
        }
    }

    // MARK: Goals

    private func goalCard(_ status: SkillLadderEngine.Status) -> some View {
        let ladder = CalisthenicsLadder.ladder(status.ladder)
        return VStack(spacing: Spacing.md) {
            Text(ladder.title)
                .font(AppFont.caption2.weight(.semibold))
                .foregroundStyle(AppColor.textSecondary)
                .textCase(.uppercase)
                .frame(maxWidth: .infinity, alignment: .leading)
            SkillLadderStrip(
                ladder: ladder,
                stepIndex: status.stepIndex,
                sessionsAtTarget: status.sessionsAtTarget,
                justAdvanced: unseen.contains(Self.key(status))
            )
            Text(statusLine(status))
                .font(AppFont.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(status.paused ? AppColor.textSecondary : AppColor.textPrimary)
                .multilineTextAlignment(.center)
            SkillCurveChart(ladder: ladder, points: SkillLadderEngine.history(of: ladder, logs: logs, since: curveStart))
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    // MARK: Strength

    private var strengthSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Strength")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
            VStack(spacing: 0) {
                ForEach(Array(strengthStatuses.enumerated()), id: \.element.ladder) { offset, status in
                    if offset > 0 { Divider().padding(.leading, Self.rowFigure + Spacing.md) }
                    strengthRow(status)
                }
            }
            .padding(.horizontal, Spacing.cardPadding)
            .padding(.vertical, Spacing.sm)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        }
    }

    private func strengthRow(_ status: SkillLadderEngine.Status) -> some View {
        let ladder = CalisthenicsLadder.ladder(status.ladder)
        return HStack(spacing: Spacing.md) {
            Group {
                if let pose = SkillPose.pose(for: status.step.exerciseID, loaded: status.step.addsLoad) {
                    SkillPoseFigure(pose: pose)
                }
            }
            .frame(width: Self.rowFigure, height: Self.rowFigure)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(ExerciseLibrary.shared.displayName(for: status.step.exerciseID))
                    .font(AppFont.subheadline.weight(.semibold))
                    .foregroundStyle(AppColor.textPrimary)
                Text("\(ladder.title) · step \(status.stepIndex + 1) of \(ladder.steps.count)")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(statusLine(status))
                .font(AppFont.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(status.paused ? AppColor.textSecondary : AppColor.textPrimary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
    }

    private var curveStart: Date {
        Calendar.current.date(byAdding: .weekOfYear, value: -Self.curveWeeks, to: .now) ?? .distantPast
    }

    private func statusLine(_ status: SkillLadderEngine.Status) -> String {
        if status.paused { return String(localized: "Resting a sore joint") }
        return CalisthenicsCopy.prescription(status.prescription)
    }

    // MARK: Start

    private var startButton: some View {
        PrimaryCTAButton(title: "Start calisthenics", icon: "play.fill") {
            Haptics.impact(.medium)
            onStart()
            dismiss()
        }
        .accessibilityIdentifier("calisthenics-skills-start")
        .padding(.horizontal, Spacing.screenPadding)
        .padding(.bottom, Spacing.sm)
    }

    // MARK: Unlocks

    private static func key(_ status: SkillLadderEngine.Status) -> String {
        "\(status.ladder.rawValue):\(status.stepIndex)"
    }

    private static func seen(_ stored: String) -> Set<String> {
        Set(stored.split(separator: ",").map(String.init))
    }

    /// Marks the unlocks playing now as seen, so the next open is calm.
    private func noteUnlocks() {
        Self.markCelebrated(statuses.filter { unseen.contains(Self.key($0)) })
    }

    static func markCelebrated(_ unlocks: [SkillLadderEngine.Status]) {
        let defaults = UserDefaults.standard
        let stored = seen(defaults.string(forKey: celebratedKey) ?? "")
        defaults.set(stored.union(unlocks.map(key)).sorted().joined(separator: ","), forKey: celebratedKey)
    }
}
