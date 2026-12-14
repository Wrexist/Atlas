#if DEBUG
import SwiftUI

/// Screenshot runs only: `--skill-figures-fixture` lays every calisthenics
/// ladder strip and every step's figure over the app, so the figures can
/// be judged side by side in light and dark without the calisthenics mode
/// that will host them.
enum SkillFiguresFixture {
    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("--skill-figures-fixture")
            && UserDefaults.standard.bool(forKey: "com.peptidesai.app.screenshotMode.enabled")
    }
}

struct SkillFiguresGallery: View {
    var body: some View {
        if SkillFiguresFixture.isRequested {
            ScrollView {
                VStack(spacing: Spacing.lg) {
                    ForEach(Array(ladders.enumerated()), id: \.offset) { offset, ladder in
                        strip(ladder, offset: offset)
                    }
                    poseGrid
                }
                .padding(Spacing.screenPadding)
            }
            .background(AppColor.background.ignoresSafeArea())
            .accessibilityIdentifier("skill-figures-gallery")
        }
    }

    /// The front lever first, so a capture right after launch catches its
    /// unlock playing.
    private var ladders: [CalisthenicsLadder] {
        let all = CalisthenicsLadder.all
        return all.filter { $0.id == .frontLever } + all.filter { $0.id != .frontLever }
    }

    /// The front lever plays its unlock; the rest sit at a spread of
    /// steps and sessions, so the row shows done, current and locked.
    private func strip(_ ladder: CalisthenicsLadder, offset: Int) -> some View {
        let unlocks = ladder.id == .frontLever
        let step = unlocks ? 2 : offset % ladder.steps.count
        return SkillLadderStrip(
            ladder: ladder,
            stepIndex: step,
            sessionsAtTarget: unlocks ? 0 : offset % 3,
            justAdvanced: unlocks
        )
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityIdentifier("skill-ladder-\(ladder.id.rawValue)")
    }

    /// Every step's top and bottom (or hold and breath) at hero size.
    private var poseGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Spacing.md) {
            ForEach(stepIDs, id: \.self) { id in
                if let motion = SkillPose.motion(for: id) {
                    VStack(spacing: Spacing.xxs) {
                        HStack(spacing: 0) {
                            SkillPoseFigure(pose: motion.start)
                            SkillPoseFigure(pose: motion.end)
                        }
                        Text(verbatim: id)
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    .padding(Spacing.sm)
                    .glassSurface(cornerRadius: Spacing.smallCornerRadius)
                }
            }
        }
        .accessibilityIdentifier("skill-pose-grid")
    }

    private var stepIDs: [String] {
        var seen = Set<String>()
        return CalisthenicsLadder.all.flatMap(\.steps).map(\.exerciseID).filter { seen.insert($0).inserted }
    }
}
#endif
