import SwiftUI

/// Settings → Work hours. The usual week, the next two weeks' single
/// days that differ, and the travel each way. Atlas plans around it:
/// reminders step out of work, a workout only goes where a session fits,
/// and the evening close suggests a bedtime before an early shift.
/// Every change saves at once, like the other settings.
struct WorkScheduleView: View {
    @Environment(DataStore.self) private var dataStore
    @State private var editing: Editing?

    /// Single days shown ahead, today included.
    static let daysAhead = 14

    private struct Editing: Identifiable {
        enum Target: Equatable {
            case weekday(Weekday)
            case day(Date)
        }
        let target: Target
        let title: String
        let shift: WorkSchedule.Shift?
        let isException: Bool

        var id: String {
            switch target {
            case .weekday(let day): "w-\(day.rawValue)"
            case .day(let date): "d-\(date.timeIntervalSinceReferenceDate)"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xl) {
                GlassCard {
                    SettingsToggleRow(
                        icon: "briefcase.fill",
                        title: "Plan around work",
                        subtitle: "Reminders, workouts and bedtime step around your shifts",
                        isOn: enabledBinding
                    )
                    .accessibilityIdentifier("work-enabled")
                }

                if schedule.isEnabled {
                    section("Usual week") { usualWeek }
                    section("Next two weeks") { comingDays }
                    section("Travel each way") { commute }
                    whatChanges
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.bottom, Spacing.xxxxl)
            .readableContentWidth()
            .appAnimation(AppAnimation.quick, value: schedule.isEnabled)
        }
        .pageBackground()
        .navigationTitle("Work hours")
        .navigationBarTitleDisplayMode(.inline)
        .solidTopScrollEdge()
        .sheet(item: $editing) { editing in
            ShiftEditorSheet(
                title: editing.title,
                initial: editing.shift,
                canResetToUsual: editing.isException
            ) { choice in
                apply(choice, to: editing.target)
            }
        }
    }

    private var schedule: WorkSchedule { dataStore.workSchedule }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { schedule.isEnabled },
            set: { isOn in
                var updated = schedule
                updated.isEnabled = isOn
                dataStore.setWorkSchedule(updated)
            }
        )
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: Spacing.md) {
            HomeSectionHeader(title: title)
            content()
        }
    }

    // MARK: - Usual week

    private var usualWeek: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                ForEach(Array(Weekday.allCases.enumerated()), id: \.element) { index, day in
                    if index > 0 { Divider().overlay(AppColor.glassBorder) }
                    let shift = schedule.weekly[day.calendarWeekdayValue]
                    ShiftRow(
                        title: Self.weekdayName(day),
                        shift: shift,
                        isException: false
                    ) {
                        editing = Editing(target: .weekday(day), title: Self.weekdayName(day), shift: shift, isException: false)
                    }
                    .accessibilityIdentifier("work-weekday-\(day.rawValue)")
                }
            }
        }
    }

    // MARK: - Single days

    private var comingDays: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Tap a day for an extra shift, a swap or a day off.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                ForEach(Self.upcomingDays(), id: \.self) { day in
                    Divider().overlay(AppColor.glassBorder)
                    let shift = schedule.shift(on: day, calendar: .current)
                    let isException = schedule.isException(day, calendar: .current)
                    ShiftRow(
                        title: Self.dayName(day),
                        shift: shift,
                        isException: isException
                    ) {
                        editing = Editing(target: .day(day), title: Self.dayName(day), shift: shift, isException: isException)
                    }
                }
            }
        }
    }

    // MARK: - Commute

    private var commute: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Counted as busy before and after each shift.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                FlowLayout(spacing: Spacing.chipSpacing) {
                    ForEach(WorkSchedule.commuteChoices, id: \.self) { minutes in
                        GlassChip(Self.commuteLabel(minutes), isSelected: schedule.commuteMinutes == minutes) {
                            var updated = schedule
                            updated.commuteMinutes = minutes
                            dataStore.setWorkSchedule(updated)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// What Atlas does with the hours, so switching it on isn't a guess.
    private var whatChanges: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label("What changes", systemImage: "sparkles")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .padding(.bottom, Spacing.xxs)
                bullet("bell.fill", "Reminders that land at work move to your break, or to before or after the shift.")
                bullet("dumbbell.fill", "Workouts are planned where a whole session fits. A day with no room is a rest day.")
                bullet("moon.fill", "Closing the day suggests a bedtime with a full night before an early shift.")
                bullet("shippingbox.fill", "Weekly prep counts the lunch boxes your workdays need.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func bullet(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
            Image(systemName: icon)
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: settingsIconColumnWidth)
                .accessibilityHidden(true)
            Text(text)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Saving

    private func apply(_ choice: ShiftEditorSheet.Choice, to target: Editing.Target) {
        var updated = schedule
        switch target {
        case .weekday(let day):
            switch choice {
            case .work(let shift): updated.weekly[day.calendarWeekdayValue] = shift
            case .off, .usual:     updated.weekly[day.calendarWeekdayValue] = nil
            }
        case .day(let date):
            let key = DayKey.dashed(date, calendar: .current)
            updated.extraShifts[key] = nil
            updated.daysOff.remove(key)
            let usual = updated.usualShift(weekday: Calendar.current.component(.weekday, from: date))
            switch choice {
            case .work(let shift) where shift != usual:
                updated.extraShifts[key] = shift
            case .off where usual != nil:
                updated.daysOff.insert(key)
            case .work, .off, .usual:
                break
            }
        }
        dataStore.setWorkSchedule(updated)
    }

    // MARK: - Words

    private static func commuteLabel(_ minutes: Int) -> LocalizedStringKey {
        if minutes == 0 { return "None" }
        return "\(minutes) min"
    }

    static func upcomingDays(from now: Date = Date(), calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return (0..<daysAhead).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    static func weekdayName(_ day: Weekday, calendar: Calendar = .current) -> String {
        calendar.standaloneWeekdaySymbols[day.calendarWeekdayValue - 1].localizedCapitalized
    }

    static func dayName(_ day: Date) -> String {
        day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

/// A day and its shift, or "Off", with a chevron into the editor. A
/// single day that differs from the usual week says so.
private struct ShiftRow: View {
    let title: String
    let shift: WorkSchedule.Shift?
    let isException: Bool
    let onTap: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            onTap()
        } label: {
            HStack(spacing: Spacing.md) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: title)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                    if isException {
                        Text("Changed from the usual week")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.accentPrimary)
                    }
                }
                Spacer(minLength: Spacing.sm)
                Text(detail)
                    .font(AppFont.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(shift == nil ? AppColor.textTertiary : AppColor.textSecondary)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Spacing.minimumHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        guard let shift else { return String(localized: "Day off", comment: "Work hours row: no shift that day") }
        return WorkScheduleEngine.label(shift)
    }
}

#Preview {
    NavigationStack {
        WorkScheduleView()
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
