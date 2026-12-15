import SwiftUI

/// Work and sleep in three short steps: the shift, the days it is worked,
/// and the night. A small ring at the top draws the day as it is picked,
/// so every tap shows where it lands. Saving switches the work hours on.
struct WorkSleepSetupSheet: View {
    let schedule: WorkSchedule
    let onSave: (WorkSchedule) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.shift
    @State private var forward = true
    @State private var shift = WorkSchedule.Shift.standard
    @State private var days: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
    @State private var bedtime = DayRingEngine.defaultBedtime
    @State private var sleep = WorkScheduleEngine.sleepMinutes
    @State private var pickedSleep = false

    enum Step: Int, CaseIterable {
        case shift, days, sleep
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xl) {
                progress
                DayRing(day: preview, now: nil, handles: ringHandles, onDrag: drag) { ringCenter }
                    .frame(maxWidth: 220)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Preview of a workday"))
                    .accessibilityValue(ringSummary)
                DayRingLegend(day: preview)

                VStack(alignment: .leading, spacing: Spacing.lg) {
                    Text(title)
                        .font(AppFont.title3)
                        .foregroundStyle(AppColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(step)
                .transition(.sectionSwap(forward: forward))
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.lg)
            .appAnimation(AppAnimation.step, value: step)
        }
        .pinnedFooter(fadeHeight: Spacing.md) { footer }
        .onAppear(perform: pickInitial)
        .liquidGlassPresentation(detents: [.large])
    }

    // MARK: - Pieces

    private var progress: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(Step.allCases, id: \.self) { item in
                Capsule()
                    .fill(item.rawValue <= step.rawValue ? AppColor.accentPrimary : AppColor.track)
                    .frame(height: 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Step \(step.rawValue + 1) of \(Step.allCases.count)"))
    }

    /// The line the current step edits leads; the other sits under it.
    private var ringCenter: some View {
        let work = WorkScheduleEngine.label(shift)
        let sleep = "\(WorkScheduleEngine.clock(preview.bedtime))–\(WorkScheduleEngine.clock(preview.wake))"
        let sleepLeads = step == .sleep
        return VStack(spacing: Spacing.xxs) {
            centerLine(sleepLeads ? sleep : work, icon: sleepLeads ? "moon.fill" : nil, leads: true)
            centerLine(sleepLeads ? work : sleep, icon: sleepLeads ? "briefcase.fill" : "moon.fill", leads: false)
        }
        .minimumScaleFactor(0.55)
        .lineLimit(1)
    }

    private func centerLine(_ text: String, icon: String?, leads: Bool) -> some View {
        Label {
            Text(verbatim: text)
                .monospacedDigit()
                .contentTransition(.numericText())
        } icon: {
            if let icon { Image(systemName: icon) }
        }
        .labelStyle(.titleAndIcon)
        .font(leads ? AppFont.headline : AppFont.caption2)
        .foregroundStyle(leads ? AppColor.textPrimary : AppColor.textSecondary)
    }

    private var title: LocalizedStringKey {
        switch step {
        case .shift: "When do you work?"
        case .days:  "Which days?"
        case .sleep: "When do you sleep?"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .shift: shiftStep
        case .days:  daysStep
        case .sleep: sleepStep
        }
    }

    private var shiftStep: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            FlowLayout(spacing: Spacing.chipSpacing) {
                ForEach(WorkSchedule.Shift.presets, id: \.self) { preset in
                    GlassChip(verbatim: WorkScheduleEngine.label(preset), isSelected: shift == preset) {
                        shift = preset
                    }
                }
            }
            .accessibilityIdentifier("setup-presets")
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
        }
    }

    private var daysStep: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.xs) {
                ForEach(Weekday.allCases) { day in
                    DayToggle(title: day.shortName, isOn: days.contains(day)) {
                        days.formSymmetricDifference([day])
                    }
                }
            }
            .accessibilityIdentifier("setup-days")
            if schedule.rotationWeeks > 1 {
                Label {
                    Text("This replaces your \(schedule.rotationWeeks)-week rotation with one week.")
                } icon: {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(AppColor.accentPrimary)
                }
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            }
            Text("Weeks that differ, a rotation or a single day off: change them on the Work & sleep page after this.")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sleepStep: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label("Usually in bed", systemImage: "moon.fill")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                FlowLayout(spacing: Spacing.chipSpacing) {
                    ForEach(WorkSchedule.bedtimeChoices, id: \.self) { minute in
                        GlassChip(verbatim: WorkScheduleEngine.clock(minute), isSelected: bedtime == minute) {
                            bedtime = minute
                        }
                    }
                }
                .accessibilityIdentifier("setup-bedtime")
            }
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label("Sleep you need", systemImage: "bed.double.fill")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                FlowLayout(spacing: Spacing.chipSpacing) {
                    ForEach(WorkSchedule.sleepChoices, id: \.self) { minutes in
                        GlassChip(WorkScheduleView.hours(minutes), isSelected: sleep == minutes) {
                            sleep = minutes
                            pickedSleep = true
                        }
                    }
                }
            }
            if preview.bedtime != DayRingEngine.wrap(bedtime) {
                Label {
                    Text("Before a \(WorkScheduleEngine.clock(shift.start)) shift, Winday moves bed to \(WorkScheduleEngine.clock(preview.bedtime)) so you still get a full night.")
                } icon: {
                    Image(systemName: "sparkles")
                        .foregroundStyle(AppColor.accentPrimary)
                }
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.contentAppear)
            }
        }
        .appAnimation(AppAnimation.settle, value: preview.bedtime)
    }

    private var footer: some View {
        VStack(spacing: Spacing.sm) {
            PrimaryCTAButton(title: step == .sleep ? "Done" : "Next", icon: step == .sleep ? "checkmark" : "arrow.right") {
                advance()
            }
            .disabled(step == .days && days.isEmpty)
            .accessibilityIdentifier("setup-next")
            // Cancel on the first step and Back after it share one slot,
            // so the main button never moves between steps.
            Group {
                if step == .shift {
                    Button("Cancel") { dismiss() }
                } else {
                    Button("Back") { move(to: Step(rawValue: step.rawValue - 1) ?? .shift) }
                }
            }
            .font(AppFont.subheadline)
            .foregroundStyle(AppColor.textSecondary)
            .frame(minHeight: Spacing.minimumHitTarget)
        }
        .padding(.horizontal, Spacing.screenPadding)
        .padding(.top, Spacing.lg)
        .padding(.bottom, Spacing.md)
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
            DatePicker(selection: ShiftEditorSheet.time(minute), displayedComponents: .hourAndMinute) {
                Text(label)
            }
            .labelsHidden()
        }
        .frame(minHeight: Spacing.minimumHitTarget)
    }

    // MARK: - State

    /// A workday with the picks so far, after a day off.
    private var preview: DayRingEngine.Day {
        DayRingEngine.day(
            today: finalShift,
            yesterday: nil,
            commute: schedule.commuteMinutes,
            bedtime: bedtime,
            sleep: sleep,
            morning: schedule.morningNeed
        )
    }

    private var ringSummary: Text { WorkScheduleView.summary(preview) }

    /// The knobs for what this step sets: the shift's ends, then the night.
    private var ringHandles: [DayRingDragEngine.Handle: Int] {
        DayRingDragEngine.handles(in: preview).filter { handle, _ in
            switch step {
            case .shift: !handle.isSleep
            case .days:  false
            case .sleep: handle.isSleep
            }
        }
    }

    private func drag(_ handle: DayRingDragEngine.Handle, to minute: Int, isFinal: Bool) {
        switch handle {
        case .bedtime:
            bedtime = DayRingDragEngine.bedtime(at: minute)
        case .wake:
            sleep = DayRingDragEngine.sleep(wakingAt: minute, bedtime: DayRingEngine.wrap(bedtime))
            pickedSleep = true
        case .workStart, .workEnd:
            shift = DayRingDragEngine.moving(finalShift, handle, to: minute)
        }
    }

    /// The shift with its break inside it: a preset's own, else the
    /// middle of the shift.
    private var finalShift: WorkSchedule.Shift {
        var result = shift
        if result.pause == nil {
            result.breakStart = ShiftEditorSheet.middle(of: result)
            result.breakMinutes = result.breakMinutes > 0 ? result.breakMinutes : 30
        }
        return result
    }

    private func pickInitial() {
        let usual = (1...7).compactMap { schedule.weekly[$0] }
        if let common = Dictionary(grouping: usual, by: { $0 }).max(by: { $0.value.count < $1.value.count })?.key {
            shift = common
        }
        let worked = Weekday.allCases.filter { schedule.weekly[$0.calendarWeekdayValue] != nil }
        if !worked.isEmpty { days = Set(worked) }
        bedtime = schedule.bedtime(beforeWorkday: false)
        sleep = schedule.sleepNeed
    }

    private func advance() {
        guard let next = Step(rawValue: step.rawValue + 1) else {
            finish()
            return
        }
        move(to: next)
    }

    private func move(to next: Step) {
        Haptics.selection()
        forward = next.rawValue > step.rawValue
        AppAnimation.with(AppAnimation.step) { step = next }
    }

    private func finish() {
        var updated = schedule
        updated.isEnabled = true
        // The setup picks one plain week; a rotation saved before is
        // replaced, as the days step says.
        let picked = finalShift
        updated.rotationWeeks = 1
        updated.rotationStart = nil
        updated.weekly = [:]
        for day in Weekday.allCases where days.contains(day) {
            updated.weekly[day.calendarWeekdayValue] = picked
        }
        updated.bedtimeMinutes = bedtime
        if pickedSleep {
            updated.sleepMinutes = sleep
            updated.pinned.insert(.sleep)
        }
        Haptics.success()
        onSave(updated)
        dismiss()
    }
}

/// One weekday as a round toggle, seven to a row like the Clock app's
/// repeat days: filled in the accent when worked.
private struct DayToggle: View {
    static let size: CGFloat = 40

    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Text(verbatim: title)
                .font(AppFont.chipText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isOn ? AppColor.onAccent : AppColor.textSecondary)
                .frame(width: Self.size, height: Self.size)
                .background {
                    Circle().fill(isOn ? AppColor.accentFill : AppColor.track)
                }
                .frame(maxWidth: .infinity, minHeight: Spacing.minimumHitTarget)
                .contentShape(Rectangle())
                .appAnimation(AppAnimation.quick, value: isOn)
        }
        .buttonStyle(ScalePressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("setup-day")
    }
}
