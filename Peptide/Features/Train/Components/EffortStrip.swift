import SwiftUI

/// "Reps left on the last set?" under an exercise once its working sets
/// are in: four chips that store the answer as RPE, which progression
/// and muscle recovery already read. No pop-up and no verdict; skipping
/// is fine, and the chips leave with the exercise.
struct EffortStrip: View {
    /// The last working set's stored effort, shown as the picked chip.
    let rpe: Double?
    /// Off while the workout is paused, like the set checks.
    let isEnabled: Bool
    let onPick: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Reps left on the last set?")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
            HStack(spacing: Spacing.chipSpacing) {
                ForEach(ProgressionEngine.repsInReserveOptions, id: \.self) { repsLeft in
                    let value = ProgressionEngine.rpe(repsInReserve: repsLeft)
                    GlassChip(verbatim: label(repsLeft), isSelected: rpe == value) {
                        onPick(value)
                    }
                    .accessibilityLabel(accessibilityLabel(repsLeft))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(!isEnabled)
    }

    private func label(_ repsLeft: Int) -> String {
        repsLeft >= ProgressionEngine.repsInReserveOptions.last ?? 3 ? "\(repsLeft)+" : "\(repsLeft)"
    }

    private func accessibilityLabel(_ repsLeft: Int) -> Text {
        repsLeft >= ProgressionEngine.repsInReserveOptions.last ?? 3
            ? Text("\(repsLeft) or more reps left")
            : Text("\(repsLeft) reps left")
    }
}
