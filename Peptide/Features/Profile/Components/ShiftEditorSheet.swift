import SwiftUI

/// One day's work: on or off, start and end, and the break. Common
/// shifts are one tap, and a weekday of the usual week can copy itself to
/// other weekdays. Opened from a weekday of the usual week or from a
/// single date, which can also go back to the usual week.
struct ShiftEditorSheet: View {
    enum Choice: Equatable {
        case work(WorkSchedule.Shift)
        case off
        /// A single date back on the usual week.
        case usual
    }

    let title: String
    let initial: WorkSchedule.Shift?
    /// Set for a single date that differs from the usual week.
    let canResetToUsual: Bool
    /// Weekdays the same shift can be copied to; empty for a single date.
    var otherDays: [Weekday] = []
    /// The choice, and the other weekdays it also goes on.
    let onSave: (Choice, Set<Weekday>) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var works = true
    @State private var shift = WorkSchedule.Shift.standard
    @State private var hasBreak = true
    @State private var alsoOn: Set<Weekday> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Text(verbatim: title)
                    .font(AppFont.title3)
                    .foregroundStyle(AppColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                GlassSegmentedControl(options: [true, false], selected: $works, label: { works -> LocalizedStringKey in
                    works ? "Work" : "Day off"
                })
                .accessibilityIdentifier("shift-works")

                if works {
                    presets
                    GlassCard {
                        VStack(alignment: .leading, spacing: Spacing.md) {
                            timeRow("Starts", icon: "play.circle.fill", minute: $shift.start)
                            Divider().overlay(AppColor.glassBorder)
                            timeRow("Ends", icon: "stop.circle.fill", minute: $shift.end)
                            if shift.isOvernight {
                                Text("Ends the next morning.")
                                    .font(AppFont.caption2)
                                    .foregroundStyle(AppColor.textTertiary)
                                    .padding(.leading, settingsIconColumnWidth + Spacing.md)
                            }
                        }
                    }
                    breakCard
                }
                if !otherDays.isEmpty { copyCard }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.lg)
            .appAnimation(AppAnimation.quick, value: works)
            .appAnimation(AppAnimation.quick, value: hasBreak)
        }
        .pinnedFooter(fadeHeight: Spacing.md) {
            VStack(spacing: Spacing.sm) {
                PrimaryCTAButton(title: "Save", icon: "checkmark") { save(works ? .work(finalShift) : .off, alsoOn: alsoOn) }
                    .accessibilityIdentifier("shift-save")
                if canResetToUsual {
                    Button("Use the usual week") { save(.usual, alsoOn: []) }
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .frame(minHeight: Spacing.minimumHitTarget)
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.lg)
            .padding(.bottom, Spacing.md)
        }
        .onAppear(perform: pickInitial)
        .onChange(of: [shift.start, shift.end, shift.breakMinutes]) {
            shift = Self.keepingBreakInside(shift)
        }
        .liquidGlassPresentation(detents: [.large])
    }

    /// Common shifts, one tap to fill the times and break.
    private var presets: some View {
        FlowLayout(spacing: Spacing.chipSpacing) {
            ForEach(WorkSchedule.Shift.presets, id: \.self) { preset in
                GlassChip(verbatim: WorkScheduleEngine.label(preset), isSelected: shift == preset && hasBreak) {
                    shift = preset
                    hasBreak = true
                }
            }
        }
        .accessibilityIdentifier("shift-presets")
    }

    /// The same day's work on other weekdays too.
    private var copyCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Label("Also on", systemImage: "square.on.square")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                FlowLayout(spacing: Spacing.chipSpacing) {
                    ForEach(otherDays) { day in
                        GlassChip(verbatim: day.shortName, isSelected: alsoOn.contains(day)) {
                            alsoOn.formSymmetricDifference([day])
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("shift-also-on")
    }

    private var breakCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SettingsToggleRow(
                    icon: "cup.and.saucer.fill",
                    title: "Break",
                    subtitle: "Lunch and supplement reminders move here",
                    isOn: $hasBreak
                )
                if hasBreak {
                    Divider().overlay(AppColor.glassBorder)
                    timeRow("Break starts", icon: "clock.fill", minute: breakStart)
                    FlowLayout(spacing: Spacing.chipSpacing) {
                        ForEach(WorkSchedule.Shift.breakLengths, id: \.self) { length in
                            GlassChip("\(length) min", isSelected: shift.breakMinutes == length) {
                                shift.breakMinutes = length
                            }
                        }
                    }
                    .padding(.leading, settingsIconColumnWidth + Spacing.md)
                }
            }
        }
    }

    private func timeRow(_ label: LocalizedStringKey, icon: String, minute: Binding<Int>) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: icon)
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: settingsIconColumnWidth)
                .accessibilityHidden(true)
            Text(label)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textPrimary)
            Spacer(minLength: Spacing.sm)
            DatePicker(selection: Self.time(minute), displayedComponents: .hourAndMinute) {
                Text(label)
            }
            .labelsHidden()
        }
        .frame(minHeight: Spacing.minimumHitTarget)
    }

    /// The break start, defaulting to the middle of the shift.
    private var breakStart: Binding<Int> {
        Binding(
            get: { shift.breakStart ?? Self.middle(of: shift) },
            set: { shift.breakStart = $0 }
        )
    }

    private var finalShift: WorkSchedule.Shift {
        var result = shift
        if hasBreak {
            result.breakStart = shift.breakStart ?? Self.middle(of: shift)
            result = Self.keepingBreakInside(result)
        } else {
            result.breakStart = nil
        }
        return result
    }

    private func pickInitial() {
        works = initial != nil
        shift = initial ?? .standard
        hasBreak = initial.map { $0.breakStart != nil } ?? true
    }

    private func save(_ choice: Choice, alsoOn: Set<Weekday>) {
        Haptics.success()
        onSave(choice, alsoOn)
        dismiss()
    }

    /// A break the moved hours left outside the shift goes back to the
    /// middle of it: one outside is ignored by the ring and reminders.
    static func keepingBreakInside(_ shift: WorkSchedule.Shift) -> WorkSchedule.Shift {
        guard shift.breakStart != nil, shift.pause == nil else { return shift }
        var moved = shift
        moved.breakStart = middle(of: shift)
        return moved
    }

    /// Halfway through the shift, on the half hour.
    static func middle(of shift: WorkSchedule.Shift) -> Int {
        let middle = (shift.start + shift.endOnStartDay) / 2
        return (middle - middle % 30) % (24 * 60)
    }

    /// A minute of the day as a date today, for the time picker.
    static func time(_ minute: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: minute.wrappedValue / 60, minute: minute.wrappedValue % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minute.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }
}

#Preview {
    Color.clear.sheet(isPresented: .constant(true)) {
        ShiftEditorSheet(title: "Monday", initial: .standard, canResetToUsual: false, otherDays: [.tuesday, .wednesday]) { _, _ in }
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
