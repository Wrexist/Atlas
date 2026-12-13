import SwiftUI

/// Settings' drill-in to work and sleep, laid out like the other entry
/// rows, its subtitle saying whether Atlas plans around work.
struct WorkScheduleEntryRow: View {
    /// Shared with Profile's row to the same screen, so one destination
    /// reads as one feature.
    static let symbol = "briefcase.fill"

    @Environment(DataStore.self) private var dataStore

    var body: some View {
        GlassCard {
            NavigationLink {
                WorkScheduleView()
            } label: {
                HStack(spacing: Spacing.md) {
                    Image(systemName: Self.symbol)
                        .font(AppFont.scaled(13))
                        .foregroundStyle(AppColor.textSecondary)
                        .frame(width: settingsIconColumnWidth)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Work & sleep")
                            .font(AppFont.subheadline)
                            .foregroundStyle(AppColor.textPrimary)
                        Self.subtitle(dataStore.workSchedule)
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

    /// "5 workdays a week, bed 23:00", or what setting it up does.
    static func subtitle(_ schedule: WorkSchedule) -> Text {
        guard schedule.isEnabled else { return Text("Add your shifts and bedtime") }
        let bed = WorkScheduleEngine.clock(schedule.bedtime(beforeWorkday: false))
        if schedule.rotationWeeks > 1 { return Text("\(schedule.rotationWeeks)-week cycle, bed \(bed)") }
        return Text("\((1...7).filter { schedule.weekly[$0] != nil }.count) workdays a week, bed \(bed)")
    }
}
