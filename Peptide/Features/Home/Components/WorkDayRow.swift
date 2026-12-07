import SwiftUI

/// One quiet line under Today's greeting on a workday: the shift and its
/// break, so it's plain why reminders and the workout moved. Tapping it
/// opens the work hours.
struct WorkDayRow: View {
    let shift: WorkSchedule.Shift
    /// A learned time waits in the work hours for a yes or no.
    var hasTimeToCheck = false
    let onTap: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            onTap()
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "briefcase.fill")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textSecondary)
                    .accessibilityHidden(true)
                // The break drops before the shift's times ever wrap.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.xs) {
                        hours
                        breakTime
                    }
                    hours
                }
                Spacer(minLength: Spacing.xs)
                if hasTimeToCheck {
                    Label("New time to check", systemImage: "sparkles")
                        .font(AppFont.footnote.weight(.semibold))
                        .foregroundStyle(AppColor.accentPrimary)
                        .fixedSize()
                }
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .lineLimit(1)
            .contentShape(Rectangle())
            .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("work-day-row")
    }

    private var hours: some View {
        Text("Work \(WorkScheduleEngine.label(shift))", comment: "Today row on a workday, e.g. Work 08:00–17:00")
            .font(AppFont.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(AppColor.textPrimary)
            .fixedSize()
    }

    @ViewBuilder
    private var breakTime: some View {
        if let pause = shift.pause {
            Text("Break \(WorkScheduleEngine.clock(pause.lowerBound))", comment: "Today row detail: when the work break starts, e.g. Break 12:00")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize()
        }
    }
}

#Preview {
    WorkDayRow(shift: .standard, onTap: {})
        .padding(Spacing.screenPadding)
        .background(AppColor.background)
}
