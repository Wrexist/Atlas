import SwiftUI

/// One calisthenics ladder: the current step's figure moving inside a
/// raised ring that fills with the sessions at target, and the whole
/// ladder as a row of small figures under it, steps ahead dimmed.
///
/// `justAdvanced` (`SkillLadderEngine.Move.advanced`) plays the unlock the
/// way the workout recap's level ring does: the ring fills the last of the
/// old step, then the figure moves into the new step's position and the
/// ring starts again. Reduce Motion cross-fades the figure instead.
struct SkillLadderStrip: View {
    let ladder: CalisthenicsLadder
    let stepIndex: Int
    /// Of the step's last sessions, how many hit the target on every set
    /// (`SkillLadderEngine.Status.sessionsAtTarget`).
    let sessionsAtTarget: Int
    let justAdvanced: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownIndex: Int
    @State private var fill: Double
    /// Off while the unlock plays, so the figure holds still to morph.
    @State private var isSettled: Bool
    @State private var played = false

    private static let heroDiameter: CGFloat = 176
    private static let heroStroke: CGFloat = 10
    private static let thumbnail: CGFloat = 44
    private static let thumbnailRing: CGFloat = 60
    private static let lockedOpacity = 0.35

    init(ladder: CalisthenicsLadder, stepIndex: Int, sessionsAtTarget: Int, justAdvanced: Bool) {
        self.ladder = ladder
        let current = min(max(stepIndex, 0), max(ladder.steps.count - 1, 0))
        self.stepIndex = current
        self.sessionsAtTarget = sessionsAtTarget
        self.justAdvanced = justAdvanced
        let unlocks = justAdvanced && current > 0
        _shownIndex = State(initialValue: unlocks ? current - 1 : current)
        // The unlocking session is the second at target: the ring starts
        // at the first and fills the rest.
        _fill = State(initialValue: unlocks
            ? 1 / Double(SkillLadderEngine.sessionsToAdvance)
            : Self.fraction(sessionsAtTarget))
        _isSettled = State(initialValue: !unlocks)
    }

    var body: some View {
        VStack(spacing: Spacing.lg) {
            hero
            caption
            steps
        }
        .frame(maxWidth: .infinity)
        .task { await ExerciseLibrary.shared.load() }
        .task { await playUnlock() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityName))
        .accessibilityValue(Text(sessionsLine))
    }

    // MARK: Hero

    private var hero: some View {
        MetricRing(
            progress: fill,
            diameter: Self.heroDiameter,
            strokeWidth: Self.heroStroke,
            gradient: [AppColor.accentDark, AppColor.accentPrimary, AppColor.accentLight],
            celebrateAtCompletion: true,
            raised: true
        ) {
            heroFigure
                .id(reduceMotion ? shownIndex : 0)
                .transition(.opacity)
                .tiltParallax(depth: 4)
        }
    }

    @ViewBuilder
    private var heroFigure: some View {
        if let motion = motion(at: shownIndex) {
            if isSettled {
                SkillMotionFigure(motion: motion)
            } else {
                SkillPoseFigure(pose: motion.start)
            }
        }
    }

    private var caption: some View {
        VStack(spacing: Spacing.xxs) {
            Text(name(at: shownIndex))
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .contentTransition(.opacity)
            Text(justAdvanced && isSettled ? String(localized: "New step unlocked") : stepLine)
                .font(AppFont.footnote)
                .foregroundStyle(justAdvanced && isSettled ? AppColor.accentPrimary : AppColor.textSecondary)
                .contentTransition(.opacity)
        }
        .multilineTextAlignment(.center)
    }

    // MARK: Ladder row

    private var steps: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(Array(ladder.steps.indices), id: \.self) { index in
                thumbnail(at: index)
            }
        }
    }

    @ViewBuilder
    private func thumbnail(at index: Int) -> some View {
        let figure = SkillPoseFigure(pose: pose(at: index))
            .frame(width: Self.thumbnail, height: Self.thumbnail)
        if index == shownIndex {
            MetricRing(
                progress: fill,
                diameter: Self.thumbnailRing - 2,
                strokeWidth: 3,
                gradient: [AppColor.accentDark, AppColor.accentPrimary],
                raised: true
            ) {
                figure
            }
            .frame(width: Self.thumbnailRing, height: Self.thumbnailRing)
        } else {
            figure
                .frame(width: Self.thumbnailRing, height: Self.thumbnailRing)
                .opacity(index > shownIndex ? Self.lockedOpacity : 1)
        }
    }

    // MARK: Unlock

    /// Fill the old step's ring, move the figure into the new step, then
    /// let it start moving. Reduce Motion fades between the two.
    private func playUnlock() async {
        guard justAdvanced, !played, shownIndex != stepIndex else { return }
        played = true
        try? await Task.sleep(for: .milliseconds(450))
        AppAnimation.with(AppAnimation.springGentle) { fill = 1 }
        try? await Task.sleep(for: .milliseconds(900))
        withAnimation(reduceMotion ? AppAnimation.fadeIn : AppAnimation.springSmooth) {
            shownIndex = stepIndex
        }
        Haptics.impact(.heavy)
        AppAnimation.with(AppAnimation.springGentle) { fill = Self.fraction(sessionsAtTarget) }
        try? await Task.sleep(for: .milliseconds(900))
        AppAnimation.with(AppAnimation.fadeIn) { isSettled = true }
    }

    // MARK: Values

    private static func fraction(_ sessions: Int) -> Double {
        Double(min(max(sessions, 0), SkillLadderEngine.sessionsToAdvance))
            / Double(SkillLadderEngine.sessionsToAdvance)
    }

    private func step(at index: Int) -> CalisthenicsLadder.Step? {
        ladder.steps.indices.contains(index) ? ladder.steps[index] : nil
    }

    private func motion(at index: Int) -> SkillPose.Motion? {
        guard let step = step(at: index) else { return nil }
        return SkillPose.motion(for: step.exerciseID, loaded: step.addsLoad)
    }

    private func pose(at index: Int) -> SkillPose {
        if let pose = motion(at: index)?.start { return pose }
        return SkillPose(joints: SkillPose.Joints([]), props: [], primary: [], secondary: [],
                         carriesPlate: false, isHold: false)
    }

    private func name(at index: Int) -> String {
        guard let step = step(at: index) else { return "" }
        return ExerciseLibrary.shared.displayName(for: step.exerciseID)
    }

    private var stepLine: String {
        String(localized: "Step \(shownIndex + 1) of \(ladder.steps.count)")
    }

    private var sessionsLine: String {
        String(localized: "\(min(max(sessionsAtTarget, 0), SkillLadderEngine.sessionsToAdvance)) of \(SkillLadderEngine.sessionsToAdvance) sessions at target")
    }

    private var accessibilityName: String {
        String(localized: "\(name(at: stepIndex)), step \(stepIndex + 1) of \(ladder.steps.count)")
    }
}

#Preview {
    VStack(spacing: Spacing.xl) {
        SkillLadderStrip(ladder: .ladder(.frontLever), stepIndex: 1, sessionsAtTarget: 1, justAdvanced: false)
        SkillLadderStrip(ladder: .ladder(.lSit), stepIndex: 2, sessionsAtTarget: 0, justAdvanced: true)
    }
    .padding()
    .background(AppColor.background)
}
