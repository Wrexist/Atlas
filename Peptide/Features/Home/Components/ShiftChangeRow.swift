import SwiftUI

/// Today's one-time question when the last workdays didn't match the
/// work hours: check them, or say nothing changed. Either answer keeps
/// it away for two weeks.
struct ShiftChangeRow: View {
    let onCheck: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "briefcase.fill")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.accentPrimary)
                .accessibilityHidden(true)
            Text("Did your shifts change?")
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textPrimary)
                .lineLimit(2)
            Spacer(minLength: Spacing.xs)
            Button {
                Haptics.selection()
                onDismiss()
            } label: {
                Text("No")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
                    .minimumHitArea()
            }
            .buttonStyle(ScalePressStyle())
            .accessibilityIdentifier("shift-change-no")
            Button {
                Haptics.selection()
                onCheck()
            } label: {
                Text("Check")
                    .font(AppFont.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.accentPrimary)
                    .minimumHitArea()
            }
            .buttonStyle(ScalePressStyle())
            .accessibilityIdentifier("shift-change-check")
        }
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    ShiftChangeRow(onCheck: {}, onDismiss: {})
        .padding(Spacing.screenPadding)
        .background(AppColor.background)
}
