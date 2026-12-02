import SwiftUI

/// Settings' drill-in to the work hours, laid out like the other entry
/// rows, its subtitle saying whether Atlas plans around work.
struct WorkScheduleEntryRow: View {
    @Environment(DataStore.self) private var dataStore

    var body: some View {
        GlassCard {
            NavigationLink {
                WorkScheduleView()
            } label: {
                HStack(spacing: Spacing.md) {
                    Image(systemName: "briefcase.fill")
                        .font(AppFont.scaled(13))
                        .foregroundStyle(AppColor.textSecondary)
                        .frame(width: settingsIconColumnWidth)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Work hours")
                            .font(AppFont.subheadline)
                            .foregroundStyle(AppColor.textPrimary)
                        Text(subtitle)
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .foregroundStyle(AppColor.textTertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: Spacing.minimumHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("work-hours-row")
        }
    }

    private var subtitle: LocalizedStringKey {
        let schedule = dataStore.workSchedule
        guard schedule.isEnabled else { return "Plan reminders and workouts around your shifts" }
        if schedule.rotationWeeks > 1 { return "\(schedule.rotationWeeks)-week cycle" }
        return "\((1...7).filter { schedule.weekly[$0] != nil }.count) workdays a week"
    }
}
