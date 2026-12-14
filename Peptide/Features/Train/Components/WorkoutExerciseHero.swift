import SwiftUI

/// The workout screen's picture of the current lift: the step pictures when
/// the exercise has them, the moving figure for a calisthenics ladder step,
/// otherwise the muscle map; the muscle names across the full width
/// underneath.
struct WorkoutExerciseHero: View {
    let exercise: Exercise?
    /// A set carries weight, so a ladder step's figure wears the belt's plate.
    var loaded = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let steps = exercise.map { ExerciseStepArt.assetNames(for: $0.id) } ?? []
        let height: CGFloat = dynamicTypeSize.isAccessibilitySize ? 110 : 150
        VStack(spacing: Spacing.sm) {
            if !steps.isEmpty {
                ExerciseStepStrip(assetNames: steps, height: height)
            } else if let exercise, let motion = SkillPose.motion(for: exercise.id, loaded: loaded) {
                SkillFigureHero(motion: motion, exerciseName: exercise.displayName, side: height)
            } else {
                ExerciseHeroView(exercise: exercise, showsLegend: false)
            }
            // At accessibility sizes the hero is 120 pt: the legend would leave
            // no room for the figures. VoiceOver reads the names off the map.
            if let exercise, !dynamicTypeSize.isAccessibilitySize {
                ExerciseMuscleLegend(highlights: ExerciseAnatomyEngine.highlights(for: exercise))
            }
        }
    }
}
