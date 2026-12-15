import SwiftUI

/// "Fresh today": the muscles ready for a session, as chips that open the
/// session builder around one, and the ones still recovering in a quiet
/// line under them.
struct FreshMusclesCard: View {
    let summary: FreshMusclesEngine.Summary
    let onPick: (SessionBuilderEngine.Target) -> Void

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Fresh today")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    (summary.fresh.isEmpty
                        ? Text("Everything is still recovering. A walk or easy cardio fits today.")
                        : Text("Tap one to build a session around it."))
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !summary.fresh.isEmpty {
                    FlowLayout(spacing: Spacing.chipSpacing) {
                        ForEach(summary.fresh, id: \.self) { target in
                            GlassChip(verbatim: target.displayName, isSelected: false) {
                                Haptics.impact(.light)
                                onPick(target)
                            }
                            .accessibilityHint(Text("Builds a session around this muscle"))
                            .accessibilityIdentifier("fresh-\(target.rawValue)")
                        }
                    }
                }
                Label {
                    Text("Still recovering: \(summary.recovering.map(\.displayName).formatted(.list(type: .and)))")
                } icon: {
                    Image(systemName: "hourglass")
                        .foregroundStyle(AppColor.textTertiary)
                }
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("fresh-muscles")
    }
}
