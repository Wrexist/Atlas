import SwiftUI

/// "Reps left on the last set?" under an exercise once its working sets
/// are in: four chips that store the answer as RPE, which progression
/// and muscle recovery already read. No pop-up and no verdict; skipping
/// is fine, tapping the picked chip again clears it, and the chips leave
/// with the exercise.
struct EffortStrip: View {
    /// The last working set's stored effort, shown as the picked chip.
    let rpe: Double?
    /// Off while the workout is paused, like the set checks.
    let isEnabled: Bool
    /// Nil when the picked chip is tapped again, to take the answer back.
    let onPick: (Double?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("Reps left on the last set?")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
            HStack(spacing: Spacing.chipSpacing) {
                ForEach(ProgressionEngine.repsInReserveOptions, id: \.self) { repsLeft in
                    let value = ProgressionEngine.rpe(repsInReserve: repsLeft)
                    GlassChip(verbatim: label(repsLeft), isSelected: rpe == value) {
                        onPick(rpe == value ? nil : value)
                    }
                    .accessibilityLabel(Self.repsLeftText(repsLeft))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(!isEnabled)
    }

    private func label(_ repsLeft: Int) -> String {
        repsLeft >= ProgressionEngine.repsInReserveOptions.last ?? 3 ? "\(repsLeft)+" : "\(repsLeft)"
    }

    /// A stored answer in the question's own terms, "2 reps left", rather
    /// than the RPE it is kept as.
    static func repsLeftText(rpe: Double) -> Text {
        repsLeftText(max(0, Int((10 - rpe).rounded())))
    }

    private static func repsLeftText(_ repsLeft: Int) -> Text {
        let most = ProgressionEngine.repsInReserveOptions.last ?? 3
        return repsLeft >= most
            ? Text("\(most) or more reps left")
            : Text("\(repsLeft) reps left")
    }
}
