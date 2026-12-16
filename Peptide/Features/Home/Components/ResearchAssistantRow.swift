import SwiftUI

/// Quiet entry into the AI research assistant from Today. The chat's only
/// other door is an icon in the Library toolbar, behind a modal most users
/// never open. Same shape as `ProtocolsDiscoverRow`: one labeled row, no
/// tutorial. The caller decides whether a tap opens the chat or the paywall.
struct ResearchAssistantRow: View {
    /// True when the tap opens the paywall instead of the chat.
    var isLocked = false
    let onTap: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.light)
            onTap()
        } label: {
            HStack(spacing: Spacing.md) {
                IconTile("sparkles", size: 32, silhouette: .circle)

                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Ask Winday")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("Ask about a compound or a study and get answers with citations.")
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(cornerRadius: Spacing.cardCornerRadius)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Ask Winday. Ask about a compound or a study and get answers with citations.")
        .accessibilityHint(isLocked ? "Opens Winday Pro" : "Opens Ask Winday")
    }
}

#Preview {
    ResearchAssistantRow(isLocked: true, onTap: {})
        .padding()
        .background(AppColor.background)
        .preferredColorScheme(.dark)
}
