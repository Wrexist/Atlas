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
            content
                .lineLimit(1)
                .contentShape(Rectangle())
                .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("work-day-row")
    }

    private var content: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "briefcase.fill")
                .font(AppFont.scaled(13, weight: .semibold))
                .foregroundStyle(AppColor.textSecondary)
                .accessibilityHidden(true)
            // The break drops first, then the words of the check
            // label, before the shift's times ever shrink.
            ViewThatFits(in: .horizontal) {
                line(showsBreak: true, labelStyle: .titleAndIcon)
                line(showsBreak: false, labelStyle: .titleAndIcon)
                line(showsBreak: false, labelStyle: .iconOnly)
            }
            Image(systemName: "chevron.right")
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityHidden(true)
        }
    }

    private func line(showsBreak: Bool, labelStyle: some LabelStyle) -> some View {
        HStack(spacing: Spacing.xs) {
            hours
            if showsBreak { breakTime }
            Spacer(minLength: Spacing.xs)
            if hasTimeToCheck {
                Label("New time to check", systemImage: "sparkles")
                    .labelStyle(labelStyle)
                    .font(AppFont.footnote.weight(.semibold))
                    .foregroundStyle(AppColor.accentPrimary)
            }
        }
    }

    private var hours: some View {
        Text("Work \(WorkScheduleEngine.label(shift))", comment: "Today row on a workday, e.g. Work 08:00–17:00")
            .font(AppFont.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(AppColor.textPrimary)
            .minimumScaleFactor(0.8)
    }

    @ViewBuilder
    private var breakTime: some View {
        if let pause = shift.pause {
            Text("Break \(WorkScheduleEngine.clock(pause.lowerBound))", comment: "Today row detail: when the work break starts, e.g. Break 12:00")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
        }
    }
}

#Preview {
    WorkDayRow(shift: .standard, onTap: {})
        .padding(Spacing.screenPadding)
        .background(AppColor.background)
}

#Preview("Time to check, AX3") {
    WorkDayRow(shift: .standard, hasTimeToCheck: true, onTap: {})
        .padding(Spacing.screenPadding)
        .background(AppColor.background)
        .dynamicTypeSize(.accessibility3)
}
