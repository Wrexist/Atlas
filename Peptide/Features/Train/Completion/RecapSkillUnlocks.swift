import SwiftUI

/// The calisthenics steps this workout unlocked, each as its new figure
/// moving, with the ladder and what the next session asks for. Showing it
/// counts as the celebration, so the skills sheet doesn't replay it.
struct RecapSkillUnlocks: View {
    let unlocks: [SkillLadderEngine.Status]

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let figure: CGFloat = 72

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("New step unlocked")
                    .font(AppFont.caption2.weight(.semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .textCase(.uppercase)
                    .accessibilityAddTraits(.isHeader)
                ForEach(unlocks, id: \.ladder) { status in
                    row(status)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { CalisthenicsSkillsSheet.markCelebrated(unlocks) }
    }

    /// Figure beside the text, or above it at accessibility sizes so the
    /// words keep the full width.
    private var rowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.sm))
            : AnyLayout(HStackLayout(spacing: Spacing.md))
    }

    private func row(_ status: SkillLadderEngine.Status) -> some View {
        let ladder = CalisthenicsLadder.ladder(status.ladder)
        return rowLayout {
            Group {
                if let motion = SkillPose.motion(for: status.step.exerciseID, loaded: status.step.addsLoad) {
                    SkillMotionFigure(motion: motion)
                }
            }
            .frame(width: Self.figure, height: Self.figure)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(ExerciseLibrary.shared.displayName(for: status.step.exerciseID))
                    .font(AppFont.headline)
                Text("\(ladder.title) · step \(status.stepIndex + 1) of \(ladder.steps.count)")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                Text("Next session: \(CalisthenicsCopy.prescription(status.prescription))")
                    .font(AppFont.footnote.weight(.semibold))
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
