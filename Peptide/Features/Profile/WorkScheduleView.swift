import SwiftUI

/// Settings → Work & sleep. A 24-hour ring of the picked day (its night,
/// trips and shift) over a strip of the coming two weeks, the night the
/// bedtime is planned on, the usual week (or a rotation of up to four
/// weeks), how the user's day around work runs, what Atlas plans around
/// it, and what it learned from the user's sleep, meals and workouts.
/// Before work is set up, the page is one card that opens a three-step
/// setup. Every change saves at once, like the other settings.
struct WorkScheduleView: View {
    @Environment(DataStore.self) private var dataStore
    @State private var editing: Editing?
    /// The rotation week shown in the usual week, from 0.
    @State private var shownWeek: Int?
    /// The day on the ring.
    @State private var selectedDay = Calendar.current.startOfDay(for: Date())
    @State private var showSetup = false
    /// A ring knob being dragged and where it is; the ring draws the day
    /// as if it were saved, and it is saved when the finger lifts.
    @State private var dragging: RingDrag?
    @AppStorage(SleepDebtBedtimeEngine.enabledKey) private var catchesUpSleep = true
    /// The same switch as the close sheet's "Remind me 30 min before".
    @AppStorage(BedtimeReminderScheduler.enabledKey) private var remindsAtBedtime = true
    @AppStorage(CarryOverNote.enabledKey) private var asksForCarryOver = true
    @AppStorage(RecoveryDriversEngine.lateEveningKey) private var lateEveningPatterns = true

    private struct RingDrag: Equatable {
        let handle: DayRingDragEngine.Handle
        let minute: Int
    }

    /// Single days shown ahead, today included.
    static let daysAhead = 14

    private struct Editing: Identifiable {
        enum Target: Equatable {
            case weekday(Weekday, week: Int)
            case day(Date)
        }
        let target: Target
        let title: String
        let shift: WorkSchedule.Shift?
        let isException: Bool

        var id: String {
            switch target {
            case .weekday(let day, let week): "w-\(week)-\(day.rawValue)"
            case .day(let date): "d-\(date.timeIntervalSinceReferenceDate)"
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xl) {
                if schedule.isEnabled {
                    dayCard
                    section("Sleep") { sleepCard }
                    section("Repeats") { usualWeek }
                    section("Your day") { yourDay }
                    section("What Winday plans around work") { adapts }
                    section("Learned from you") {
                        // Read once per redraw: it decodes the reminder
                        // settings, and a ring drag redraws every frame.
                        let suggestions = currentSuggestions()
                        if !suggestions.isEmpty { suggestionCard(suggestions) }
                        learning(asked: Set(suggestions.map(\.id)))
                    }
                } else {
                    setupCard
                        .transition(.contentAppear)
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.bottom, Spacing.xxxxl)
            .readableContentWidth()
            .appAnimation(AppAnimation.settle, value: schedule.isEnabled)
            .appAnimation(AppAnimation.quick, value: schedule.rotationWeeks)
        }
        .pageBackground()
        .navigationTitle("Work & sleep")
        .navigationBarTitleDisplayMode(.inline)
        .solidTopScrollEdge()
        .task { await dataStore.learnWorkHabits(force: true) }
        .sheet(item: $editing) { editing in
            ShiftEditorSheet(
                title: editing.title,
                initial: editing.shift,
                canResetToUsual: editing.isException,
                otherDays: Self.otherDays(for: editing.target)
            ) { choice, alsoOn in
                apply(choice, to: editing.target, alsoOn: alsoOn)
            }
        }
        .sheet(isPresented: $showSetup) {
            WorkSleepSetupSheet(schedule: schedule) { updated in
                save { $0 = updated }
                Task { await dataStore.learnWorkHabits(force: true) }
            }
        }
    }

    // MARK: - Setup

    /// Before work is set up: what it does, a ring of a usual day, and
    /// one button into the three steps. Once set up and switched off, it
    /// turns back on as it was, the steps kept as the second way.
    private var setupCard: some View {
        GlassCard {
            VStack(spacing: Spacing.lg) {
                DayRing(day: DayRingEngine.day(on: Self.nextWeekday(), schedule: Self.sampleSchedule(from: schedule), calendar: .current), now: nil) {
                    Image(systemName: "briefcase.fill")
                        .font(AppFont.title2)
                        .foregroundStyle(AppColor.textSecondary)
                }
                .frame(maxWidth: 200)
                .accessibilityHidden(true)
                VStack(spacing: Spacing.sm) {
                    Text(wasSetUp ? "Planning around work is off" : "Add your work and sleep")
                        .font(AppFont.title3)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(wasSetUp
                         ? "Your shifts and bedtime are kept. Turn it back on to plan around them again."
                         : "Three quick steps. Winday then moves reminders, workouts and bedtime around your shifts.")
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.center)
                if wasSetUp {
                    PrimaryCTAButton(title: "Turn back on", icon: "arrow.right") { enabledBinding.wrappedValue = true }
                        .accessibilityIdentifier("work-turn-back-on")
                    GlassButton(title: "Set up again", style: .ghost) { showSetup = true }
                        .accessibilityIdentifier("work-setup-start")
                } else {
                    PrimaryCTAButton(title: "Get started", icon: "arrow.right") { showSetup = true }
                        .accessibilityIdentifier("work-setup-start")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.sm)
        }
        .padding(.top, Spacing.md)
    }

    /// The usual week the setup ring shows before anything is saved.
    private static func sampleSchedule(from schedule: WorkSchedule) -> WorkSchedule {
        var sample = schedule
        sample.isEnabled = true
        return sample
    }

    /// The next Monday-to-Friday day, so the setup ring shows a shift.
    private static func nextWeekday(from now: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
            .first { (2...6).contains(calendar.component(.weekday, from: $0)) } ?? today
    }

    // MARK: - The day

    private var ringDay: DayRingEngine.Day {
        let shown = dragging.map { dragged(schedule, $0) } ?? schedule
        return DayRingEngine.day(on: selectedDay, schedule: shown, calendar: .current)
    }

    private var savedDay: DayRingEngine.Day {
        DayRingEngine.day(on: selectedDay, schedule: schedule, calendar: .current)
    }

    /// `schedule` with a knob moved: the night's ends change the usual
    /// bedtime and the sleep need; the shift's ends change that day, or
    /// every such weekday when the day keeps to the usual week.
    private func dragged(_ schedule: WorkSchedule, _ drag: RingDrag) -> WorkSchedule {
        var updated = schedule
        switch drag.handle {
        case .bedtime:
            updated.bedtimeMinutes = DayRingDragEngine.bedtime(at: drag.minute)
        case .wake:
            updated.sleepMinutes = DayRingDragEngine.sleep(wakingAt: drag.minute, bedtime: DayRingEngine.wrap(savedDay.bedtime))
            updated.pinned.insert(.sleep)
        case .workStart, .workEnd:
            guard let shift = schedule.shift(on: selectedDay, calendar: .current) else { return schedule }
            let moved = DayRingDragEngine.moving(shift, drag.handle, to: drag.minute)
            updated = Self.applied(.work(moved), to: dragTarget, alsoOn: [], in: schedule)
        }
        return updated
    }

    /// What dragging the shift changes: the date when it already differs
    /// from the usual week, else every such weekday.
    private var dragTarget: Editing.Target {
        let calendar = Calendar.current
        if schedule.hasSingleDayChange(selectedDay, calendar: calendar) { return .day(selectedDay) }
        let weekday = Weekday.allCases.first { $0.calendarWeekdayValue == calendar.component(.weekday, from: selectedDay) } ?? .monday
        return .weekday(weekday, week: schedule.rotationWeek(of: selectedDay, calendar: calendar))
    }

    private func drag(_ handle: DayRingDragEngine.Handle, to minute: Int, isFinal: Bool) {
        let drag = RingDrag(handle: handle, minute: minute)
        guard isFinal else {
            dragging = drag
            return
        }
        let updated = dragged(schedule, drag)
        dragging = nil
        if updated != schedule { dataStore.setWorkSchedule(updated) }
    }

    private var isToday: Bool { Calendar.current.isDateInToday(selectedDay) }

    /// The picked day on the ring, the strip of coming days under it,
    /// and the two ways to change it: every such weekday, or that date.
    private var dayCard: some View {
        GlassCard {
            VStack(spacing: Spacing.lg) {
                DayRing(
                    day: ringDay,
                    now: isToday ? Self.minuteNow() : nil,
                    handles: DayRingDragEngine.handles(in: dragging == nil ? ringDay : savedDay),
                    onDrag: drag
                ) { ringCenter }
                    .frame(maxWidth: 260)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: Self.dayTitle(selectedDay)))
                    .accessibilityValue(Self.summary(ringDay))
                    .accessibilityIdentifier("work-day-ring")
                DayRingLegend(day: ringDay)
                Text("Drag the ring to change times.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                WorkWeekStrip(entries: stripEntries, selected: $selectedDay)
                editButtons
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.top, Spacing.md)
    }

    /// The day's name, or while the shift is dragged, which days it changes.
    private var eyebrow: String {
        guard let dragging, !dragging.handle.isSleep else { return Self.dayTitle(selectedDay) }
        switch dragTarget {
        case .weekday(let day, let week): return everyTitle(day, week: week)
        case .day(let date): return String(localized: "Only \(Self.dayName(date))")
        }
    }

    private var ringCenter: some View {
        VStack(spacing: Spacing.xxs) {
            Text(verbatim: eyebrow)
                .font(AppFont.eyebrow)
                .textCase(.uppercase)
                .foregroundStyle(AppColor.textTertiary)
            Group {
                if let shift = ringDay.shift {
                    Text(verbatim: WorkScheduleEngine.label(shift))
                } else {
                    Text("Day off", comment: "Work hours row: no shift that day")
                }
            }
            .font(AppFont.title3)
            .monospacedDigit()
            .foregroundStyle(AppColor.textPrimary)
            .contentTransition(.numericText())
            Label {
                Text(verbatim: "\(WorkScheduleEngine.clock(ringDay.bedtime))–\(WorkScheduleEngine.clock(ringDay.wake))")
                    .monospacedDigit()
                    .contentTransition(.numericText())
            } icon: {
                Image(systemName: "moon.fill")
                    .foregroundStyle(AppColor.sleepCore)
            }
            .font(AppFont.caption2)
            .foregroundStyle(AppColor.textSecondary)
            .padding(.top, Spacing.xxs)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .appAnimation(AppAnimation.springSmooth, value: ringDay)
    }

    private var editButtons: some View {
        let calendar = Calendar.current
        let weekday = Weekday.allCases.first { $0.calendarWeekdayValue == calendar.component(.weekday, from: selectedDay) } ?? .monday
        let week = schedule.rotationWeek(of: selectedDay, calendar: calendar)
        let changed = schedule.hasSingleDayChange(selectedDay, calendar: calendar)
        let every = everyLabel(weekday, week: week)
        let editWeekday = {
            Haptics.selection()
            editing = Editing(
                target: .weekday(weekday, week: week),
                title: everyTitle(weekday, week: week),
                shift: schedule.patternShift(week: week, weekday: weekday.calendarWeekdayValue),
                isException: false
            )
        }
        let editDay = {
            Haptics.selection()
            editing = Editing(
                target: .day(selectedDay),
                title: String(localized: "Only \(Self.dayName(selectedDay))"),
                shift: schedule.shift(on: selectedDay, calendar: calendar),
                isException: changed
            )
        }
        // Side by side while both titles fit whole, else stacked.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.sm) {
                GlassButton(title: every, icon: "repeat", style: .secondary, action: editWeekday)
                    .accessibilityIdentifier("work-edit-weekday")
                GlassButton(title: "Change only this day", icon: "calendar", style: .secondary, action: editDay)
                    .accessibilityIdentifier("work-edit-day")
            }
            VStack(spacing: Spacing.sm) {
                GlassButton(title: every, icon: "repeat", style: .secondary, isFullWidth: true, action: editWeekday)
                    .accessibilityIdentifier("work-edit-weekday")
                GlassButton(title: "Change only this day", icon: "calendar", style: .secondary, isFullWidth: true, action: editDay)
                    .accessibilityIdentifier("work-edit-day")
            }
        }
    }

    private func everyTitle(_ day: Weekday, week: Int) -> String {
        let name = Calendar.current.weekdaySymbols[day.calendarWeekdayValue - 1]
        return schedule.rotationWeeks > 1 ? String(localized: "Every \(name), week \(week + 1)") : String(localized: "Every \(name)")
    }

    private func everyLabel(_ day: Weekday, week: Int) -> LocalizedStringKey {
        let name = Calendar.current.weekdaySymbols[day.calendarWeekdayValue - 1]
        return schedule.rotationWeeks > 1 ? "Change every \(name), week \(week + 1)" : "Change every \(name)"
    }

    private var stripEntries: [WorkWeekStrip.Entry] {
        Self.upcomingDays().map { date in
            WorkWeekStrip.Entry(
                date: date,
                day: DayRingEngine.day(on: date, schedule: schedule, calendar: .current),
                isChanged: schedule.hasSingleDayChange(date, calendar: .current)
            )
        }
    }

    private static func minuteNow(calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: Date())
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    private static func dayTitle(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) {
            return String(localized: "Today")
        }
        if Calendar.current.isDateInTomorrow(day) {
            return String(localized: "Tomorrow")
        }
        return dayName(day)
    }

    static func summary(_ day: DayRingEngine.Day) -> Text {
        let sleep = "\(WorkScheduleEngine.clock(day.bedtime))–\(WorkScheduleEngine.clock(day.wake))"
        guard let shift = day.shift else { return Text("Day off, sleep \(sleep)") }
        return Text("Work \(WorkScheduleEngine.label(shift)), sleep \(sleep)")
    }

    // MARK: - Sleep

    /// The usual bedtime, the sleep the user needs and the time from
    /// waking to leaving: what the night on the ring is drawn from.
    private var sleepCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                ChoiceRow(
                    icon: "moon.fill",
                    title: "Usually in bed",
                    caption: "Before an early shift Winday suggests an earlier night.",
                    choices: Array(Set(WorkSchedule.bedtimeChoices + [schedule.bedtime(beforeWorkday: false)])).sorted(),
                    selected: schedule.bedtime(beforeWorkday: false),
                    label: Self.clockLabel
                ) { minute in save { $0.bedtimeMinutes = minute } }
                .accessibilityIdentifier("work-bedtime")
                Divider().overlay(AppColor.glassBorder)
                learnableRow(.sleep)
                Divider().overlay(AppColor.glassBorder)
                learnableRow(.morning)
                Divider().overlay(AppColor.glassBorder)
                SettingsToggleRow(
                    icon: "arrow.uturn.backward",
                    title: "Catch up on short nights",
                    subtitle: "After a short week, closing the day suggests up to 30 min earlier",
                    isOn: $catchesUpSleep
                )
                .accessibilityIdentifier("work-sleep-catch-up")
                Divider().overlay(AppColor.glassBorder)
                SettingsToggleRow(
                    icon: "bell",
                    title: "Remind me at bedtime",
                    subtitle: "30 min before, with the sleep left before your next shift",
                    isOn: $remindsAtBedtime
                )
                .accessibilityIdentifier("work-bedtime-reminder")
                // The habit re-plan ends with the bedtime reminder, so the
                // before-bed habits it named ring on their own again.
                .onChange(of: remindsAtBedtime) {
                    Task { await dataStore.rescheduleHabitReminders() }
                }
                Divider().overlay(AppColor.glassBorder)
                SettingsToggleRow(
                    icon: "note.text",
                    title: "Empty your head",
                    subtitle: "Closing the day asks for one thing to take into tomorrow. It shows first in Now that morning.",
                    isOn: $asksForCarryOver
                )
                .accessibilityIdentifier("work-carry-over")
                // Off takes a note already written off tomorrow's card.
                .onChange(of: asksForCarryOver) {
                    NotificationCenter.default.post(name: .eveningCloseDidChange, object: nil)
                }
                Divider().overlay(AppColor.glassBorder)
                SettingsToggleRow(
                    icon: "waveform.path.ecg",
                    title: "Late evenings in recovery patterns",
                    subtitle: "Compare your overnight HRV after late workouts and late shifts",
                    isOn: $lateEveningPatterns
                )
                .accessibilityIdentifier("work-late-evening-patterns")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var schedule: WorkSchedule { dataStore.workSchedule }

    /// Saved once and switched off since: turning it back on keeps the
    /// week as it was, where the setup would flatten it to one shift.
    private var wasSetUp: Bool { dataStore.profile.workSchedule.map { !$0.weekly.isEmpty } ?? false }

    private func save(_ change: (inout WorkSchedule) -> Void) {
        var updated = schedule
        change(&updated)
        dataStore.setWorkSchedule(updated)
    }

    private var enabledBinding: Binding<Bool> {
        Binding(get: { schedule.isEnabled }, set: { isOn in
            save { $0.isEnabled = isOn }
            if isOn { Task { await dataStore.learnWorkHabits(force: true) } }
        })
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: Spacing.md) {
            HomeSectionHeader(title: title)
            content()
        }
    }

    // MARK: - Usual week

    private var currentWeek: Int { schedule.rotationWeek(of: Date(), calendar: .current) }

    private var week: Int { min(shownWeek ?? currentWeek, schedule.rotationWeeks - 1) }

    private var usualWeek: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("How often the week repeats")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                FlowLayout(spacing: Spacing.chipSpacing) {
                    ForEach(WorkSchedule.rotationChoices, id: \.self) { weeks in
                        GlassChip(Self.rotationLabel(weeks), isSelected: schedule.rotationWeeks == weeks) {
                            shownWeek = nil
                            save { $0.setRotation(weeks: weeks, now: Date(), calendar: .current) }
                        }
                    }
                }
                .accessibilityIdentifier("work-rotation")
                if schedule.rotationWeeks > 1 { rotationWeekPicker }
            }
        }
    }

    /// Which rotation week the rows show, and which one this week is.
    private var rotationWeekPicker: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            GlassSegmentedControl(
                options: Array(0..<schedule.rotationWeeks),
                selected: Binding(get: { week }, set: { shownWeek = $0 }),
                label: { index -> LocalizedStringKey in "Week \(index + 1)" }
            )
            HStack(spacing: Spacing.sm) {
                Text("This week is week \(currentWeek + 1).")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                Spacer(minLength: Spacing.sm)
                if week != currentWeek {
                    Button("Make it this week") {
                        Haptics.selection()
                        save { $0.anchor(week: week, at: Date(), calendar: .current) }
                    }
                    .font(AppFont.chipText)
                    .foregroundStyle(AppColor.accentPrimary)
                    .frame(minHeight: Spacing.minimumHitTarget)
                }
            }
        }
        .padding(.top, Spacing.xs)
    }

    // MARK: - Your day

    private var yourDay: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                ChoiceRow(
                    icon: "car.fill",
                    title: "Travel each way",
                    caption: "Counted as busy before and after each shift.",
                    choices: WorkSchedule.commuteChoices,
                    selected: schedule.commuteMinutes,
                    label: Self.minutesOrNone
                ) { minutes in save { $0.commuteMinutes = minutes } }
                Divider().overlay(AppColor.glassBorder)
                ChoiceRow(
                    icon: "arrow.left.and.right",
                    title: "Gap around work",
                    caption: "Moved reminders keep this distance from work.",
                    choices: WorkSchedule.bufferChoices,
                    selected: schedule.bufferMinutes,
                    label: Self.minutesOrNone
                ) { minutes in save { $0.bufferMinutes = minutes } }
                Divider().overlay(AppColor.glassBorder)
                ChoiceRow(
                    icon: "dumbbell.fill",
                    title: "Room for a workout",
                    caption: "A workout is only planned where this much time is free.",
                    choices: WorkSchedule.trainingChoices,
                    selected: schedule.trainingMinutes,
                    label: Self.minutes
                ) { minutes in save { $0.trainingMinutes = minutes } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("work-your-day")
    }

    /// A setting Atlas learns: the learned value shows as picked until
    /// the user picks one, which then stays until they let Atlas learn it.
    @ViewBuilder
    private func learnableRow(_ value: WorkSchedule.Learnable) -> some View {
        let isLearned = schedule.isLearned(value)
        let current = value == .sleep ? schedule.sleepNeed : schedule.morningNeed
        let base = value == .sleep ? WorkSchedule.sleepChoices : WorkSchedule.morningChoices
        let learnedValue = value == .sleep ? schedule.learned?.sleepMinutes : schedule.learned?.morningMinutes
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ChoiceRow(
                icon: value == .sleep ? "bed.double.fill" : "sunrise.fill",
                title: value == .sleep ? "Sleep you need" : "Waking to leaving",
                caption: value == .sleep
                    ? "Bedtime before a shift is planned to give you this."
                    : "From waking until you leave for work.",
                choices: Array(Set(base + [current])).sorted(),
                selected: current,
                label: value == .sleep ? Self.hours : Self.minutes
            ) { minutes in
                save {
                    if value == .sleep { $0.sleepMinutes = minutes } else { $0.morningMinutes = minutes }
                    $0.pinned.insert(value)
                }
            }
            if isLearned {
                Label("Learned from your sleep", systemImage: "sparkles")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.accentPrimary)
                    .padding(.leading, settingsIconColumnWidth + Spacing.md)
            } else if schedule.learns, learnedValue != nil, schedule.pinned.contains(value) {
                Button {
                    Haptics.selection()
                    save { $0.pinned.remove(value) }
                } label: {
                    Label("Let Winday learn this", systemImage: "sparkles")
                }
                .font(AppFont.chipText)
                .foregroundStyle(AppColor.accentPrimary)
                .padding(.leading, settingsIconColumnWidth + Spacing.md)
                .frame(minHeight: Spacing.minimumHitTarget)
            }
        }
    }

    // MARK: - What Atlas plans around

    private var adapts: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SettingsToggleRow(
                    icon: "briefcase.fill",
                    title: "Plan around work",
                    subtitle: "Reminders, workouts and bedtime step around your shifts",
                    isOn: enabledBinding
                )
                .accessibilityIdentifier("work-enabled")
                Divider().overlay(AppColor.glassBorder)
                adaptRow(.reminders, icon: "bell.fill", title: "Reminders", subtitle: "Ones that land at work move to your break, or to before or after the shift")
                Divider().overlay(AppColor.glassBorder)
                adaptRow(.training, icon: "dumbbell.fill", title: "Workouts", subtitle: "Planned where a whole session fits, shorter before work or after a long shift")
                Divider().overlay(AppColor.glassBorder)
                adaptRow(.bedtime, icon: "moon.fill", title: "Bedtime", subtitle: "Closing the day suggests a bedtime with a full night before an early shift")
                Divider().overlay(AppColor.glassBorder)
                adaptRow(.prep, icon: "shippingbox.fill", title: "Meal prep", subtitle: "Weekly prep counts the lunch boxes your workdays need")
            }
        }
    }

    private func adaptRow(_ area: WorkSchedule.Area, icon: String, title: LocalizedStringKey, subtitle: LocalizedStringKey) -> some View {
        SettingsToggleRow(
            icon: icon,
            title: title,
            subtitle: subtitle,
            isOn: Binding(
                get: { schedule.adapts.contains(area) },
                set: { isOn in save { $0.adapts = isOn ? $0.adapts.union([area]) : $0.adapts.subtracting([area]) } }
            )
        )
        .accessibilityIdentifier("work-adapt-\(area.rawValue)")
    }

    // MARK: - Learning

    private func learning(asked: Set<String>) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SettingsToggleRow(
                    icon: "sparkles",
                    title: "Learn from you",
                    subtitle: "Your sleep, meals and workouts from the last four weeks",
                    isOn: Binding(get: { schedule.learns }, set: { isOn in
                        // Learning again also lets a turned-down time be asked again.
                        save {
                            $0.learns = isOn
                            if isOn { $0.ignoredTimes = [] }
                        }
                        if isOn { Task { await dataStore.learnWorkHabits(force: true) } }
                    })
                )
                .accessibilityIdentifier("work-learns")
                if schedule.learns {
                    Divider().overlay(AppColor.glassBorder)
                    LearnedFacts(learned: schedule.learned, asked: asked)
                        .padding(.leading, settingsIconColumnWidth + Spacing.md)
                }
            }
        }
    }

    // MARK: - Suggested times

    private func currentSuggestions() -> [LearnedTimeEngine.Suggestion] {
        LearnedTimeEngine.suggestions(
            schedule: schedule,
            reminders: DailyReminderSettings.load(training: dataStore.profile.trainingPreferences)
        )
    }

    private func suggestionCard(_ suggestions: [LearnedTimeEngine.Suggestion]) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                    if index > 0 {
                        Divider().overlay(AppColor.glassBorder)
                    }
                    SuggestionRow(suggestion: suggestion) { accepted in
                        answer(suggestion, accepted: accepted)
                    }
                }
            }
        }
        .accessibilityIdentifier("work-suggestions")
    }

    /// Taking a time moves the reminder to it on that day type; keeping
    /// pins the user's own there.
    private func answer(_ suggestion: LearnedTimeEngine.Suggestion, accepted: Bool) {
        save {
            if accepted {
                $0.acceptedTimes.insert(suggestion.id)
                $0.ignoredTimes.remove(suggestion.id)
            } else {
                $0.ignoredTimes.insert(suggestion.id)
                $0.acceptedTimes.remove(suggestion.id)
            }
        }
    }

    // MARK: - Saving

    private func apply(_ choice: ShiftEditorSheet.Choice, to target: Editing.Target, alsoOn: Set<Weekday>) {
        save { $0 = Self.applied(choice, to: target, alsoOn: alsoOn, in: $0) }
    }

    private static func applied(_ choice: ShiftEditorSheet.Choice, to target: Editing.Target, alsoOn: Set<Weekday>, in schedule: WorkSchedule) -> WorkSchedule {
        var updated = schedule
        switch target {
        case .weekday(let day, let week):
            let shift: WorkSchedule.Shift?
            switch choice {
            case .work(let worked): shift = worked
            case .off, .usual:      shift = nil
            }
            for weekday in alsoOn.union([day]) {
                updated.weekly[WorkSchedule.key(week: week, weekday: weekday.calendarWeekdayValue)] = shift
            }
        case .day(let date):
            let key = DayKey.dashed(date, calendar: .current)
            updated.extraShifts[key] = nil
            updated.daysOff.remove(key)
            let usual = updated.shift(on: date, calendar: .current)
            switch choice {
            case .work(let shift) where shift != usual:
                updated.extraShifts[key] = shift
            case .off where usual != nil:
                updated.daysOff.insert(key)
            case .work, .off, .usual:
                break
            }
        }
        return updated
    }

    // MARK: - Words

    private static func otherDays(for target: Editing.Target) -> [Weekday] {
        guard case .weekday(let day, _) = target else { return [] }
        return Weekday.allCases.filter { $0 != day }
    }

    private static func rotationLabel(_ weeks: Int) -> LocalizedStringKey {
        "\(weeks) weeks"
    }

    static func minutesOrNone(_ minutes: Int) -> LocalizedStringKey {
        if minutes == 0 { return "None" }
        return "\(minutes) min"
    }

    static func minutes(_ minutes: Int) -> LocalizedStringKey {
        "\(minutes) min"
    }

    static func clockLabel(_ minute: Int) -> LocalizedStringKey {
        "\(WorkScheduleEngine.clock(minute))"
    }

    static func hours(_ minutes: Int) -> LocalizedStringKey {
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    static func upcomingDays(from now: Date = Date(), calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return (0..<daysAhead).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    static func dayName(_ day: Date) -> String {
        day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

/// An icon, a title, a line on what it does, and the picked value as a
/// menu at the end of the row: one line per setting instead of a wall of
/// chips.
private struct ChoiceRow: View {
    let icon: String
    let title: LocalizedStringKey
    let caption: LocalizedStringKey
    let choices: [Int]
    let selected: Int
    let label: (Int) -> LocalizedStringKey
    let onPick: (Int) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            Image(systemName: icon)
                .font(AppFont.scaled(13))
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: settingsIconColumnWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textPrimary)
                Text(caption)
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Spacing.sm)
            Menu {
                Picker(selection: Binding(get: { selected }, set: { value in
                    Haptics.selection()
                    onPick(value)
                })) {
                    ForEach(choices, id: \.self) { value in
                        Text(label(value)).tag(value)
                    }
                } label: {
                    Text(title)
                }
            } label: {
                HStack(spacing: Spacing.xs) {
                    Text(label(selected))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.up.chevron.down")
                        .font(AppFont.scaled(11, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .font(AppFont.subheadline.weight(.semibold))
                .foregroundStyle(AppColor.textPrimary)
                .padding(.horizontal, Spacing.md)
                .frame(minHeight: Spacing.minimumHitTarget)
                .glassControl(.capsule)
            }
            .appAnimation(AppAnimation.springSnappy, value: selected)
        }
        .frame(minHeight: Spacing.minimumHitTarget)
    }
}

/// A learned time far from the user's own, with a chip to take it and
/// one to keep theirs.
private struct SuggestionRow: View {
    let suggestion: LearnedTimeEngine.Suggestion
    let onAnswer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                Image(systemName: suggestion.kind.systemImage)
                    .font(AppFont.scaled(13))
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(width: settingsIconColumnWidth)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    headline
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("You set \(planned).")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Spacing.chipSpacing) {
                GlassChip("Use \(learned)", style: .prominent, isSelected: true) { onAnswer(true) }
                GlassChip("Keep \(planned)", isSelected: false) { onAnswer(false) }
            }
            .padding(.leading, settingsIconColumnWidth + Spacing.md)
        }
    }

    private var learned: String { WorkScheduleEngine.clock(suggestion.learned) }
    private var planned: String { WorkScheduleEngine.clock(suggestion.planned) }

    private var headline: Text {
        let name = suggestion.kind.learnedName
        return suggestion.workday
            ? Text("\(name) usually around \(learned) on workdays")
            : Text("\(name) usually around \(learned) on days off")
    }
}

/// What Atlas learned, line by line, and how far it has come with what
/// it hasn't yet.
private struct LearnedFacts: View {
    let learned: WorkSchedule.Learned?
    /// Times already offered as a suggestion above; saying them twice
    /// reads as noise.
    let asked: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let learned, hasFindings(learned) {
                if let sleep = learned.sleepMinutes {
                    fact("bed.double.fill", Text("You sleep about \(Text(WorkScheduleView.hours(sleep))) when nothing wakes you."))
                }
                if let morning = learned.morningMinutes {
                    fact("sunrise.fill", Text("You leave about \(morning) min after waking on workdays."))
                }
                if let bedtime = learned.workBedtime {
                    fact("moon.fill", Text("You fall asleep around \(WorkScheduleEngine.clock(bedtime)) before workdays."))
                }
                if let bedtime = learned.offBedtime {
                    fact("moon.fill", Text("You fall asleep around \(WorkScheduleEngine.clock(bedtime)) before days off."))
                }
                ForEach(DailyReminderKind.allCases) { kind in
                    if let minute = learned.workdayTimes[kind.rawValue], !asked.contains(LearnedTimeEngine.key(kind, workday: true)) {
                        fact(kind.systemImage, line(kind, clock: WorkScheduleEngine.clock(minute)))
                    }
                    if let minute = learned.dayOffTimes[kind.rawValue], !asked.contains(LearnedTimeEngine.key(kind, workday: false)) {
                        fact(kind.systemImage, dayOffLine(kind, clock: WorkScheduleEngine.clock(minute)))
                    }
                }
                Text("Reminders move to these times when they are free.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Spacing.xxs)
            } else if stillLearning.isEmpty {
                Text("Nothing yet. Winday needs a few nights of sleep from Apple Health, and a few days of meals, weigh-ins or workouts.")
                    .font(AppFont.footnote)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !stillLearning.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Still learning")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                    ForEach(stillLearning) { item in
                        item.text
                            .font(AppFont.footnote)
                            .monospacedDigit()
                            .foregroundStyle(AppColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, Spacing.xxs)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("work-learned")
    }

    private struct Counting: Identifiable {
        let id: String
        let text: Text
    }

    /// Each finding still missing that Atlas has seen something of, as
    /// "Lunch on workdays: 2 of 4 days", in the order the facts read.
    private var stillLearning: [Counting] {
        guard let progress = learned?.progress, !progress.isEmpty else { return [] }
        typealias Key = WorkLearningEngine.ProgressKey
        func item(_ key: String, _ line: (Int, Int) -> Text) -> Counting? {
            guard let count = progress[key] else { return nil }
            let needed = WorkLearningEngine.needed(for: key)
            return Counting(id: key, text: line(min(count, needed), needed))
        }
        let sleep = [
            item(Key.sleep) { Text("Sleep: \($0) of \($1) nights") },
            item(Key.morning) { Text("Waking to leaving: \($0) of \($1) mornings") },
            item(Key.workBedtime) { Text("Bedtime before workdays: \($0) of \($1) nights") },
            item(Key.offBedtime) { Text("Bedtime before days off: \($0) of \($1) nights") },
        ]
        let times = DailyReminderKind.allCases.flatMap { kind in
            [true, false].map { workday in
                item(Key.time(kind, workday: workday)) { timeLine(kind, workday: workday, count: $0, needed: $1) }
            }
        }
        return (sleep + times).compactMap { $0 }
    }

    private func timeLine(_ kind: DailyReminderKind, workday: Bool, count: Int, needed: Int) -> Text {
        if kind == .workout {
            return workday
                ? Text("Training on workdays: \(count) of \(needed) workouts")
                : Text("Training on days off: \(count) of \(needed) workouts")
        }
        let name = kind.learnedName
        return workday
            ? Text("\(name) on workdays: \(count) of \(needed) days")
            : Text("\(name) on days off: \(count) of \(needed) days")
    }

    private func hasFindings(_ learned: WorkSchedule.Learned) -> Bool {
        learned.sleepMinutes != nil || learned.morningMinutes != nil || learned.hasTimes
            || learned.workBedtime != nil || learned.offBedtime != nil
    }

    private func line(_ kind: DailyReminderKind, clock: String) -> Text {
        switch kind {
        case .weighIn:   Text("You weigh in around \(clock) on workdays.")
        case .breakfast: Text("Breakfast around \(clock) on workdays.")
        case .lunch:     Text("Lunch around \(clock) on workdays.")
        case .dinner:    Text("Dinner around \(clock) on workdays.")
        case .workout:   Text("You train around \(clock) on workdays.")
        }
    }

    private func dayOffLine(_ kind: DailyReminderKind, clock: String) -> Text {
        switch kind {
        case .weighIn:   Text("You weigh in around \(clock) on days off.")
        case .breakfast: Text("Breakfast around \(clock) on days off.")
        case .lunch:     Text("Lunch around \(clock) on days off.")
        case .dinner:    Text("Dinner around \(clock) on days off.")
        case .workout:   Text("You train around \(clock) on days off.")
        }
    }

    private func fact(_ icon: String, _ text: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Image(systemName: icon)
                .font(AppFont.scaled(11))
                .foregroundStyle(AppColor.textTertiary)
                .accessibilityHidden(true)
            text
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension DailyReminderKind {
    /// What the user does rather than what the reminder is called.
    var learnedName: String {
        switch self {
        case .weighIn: String(localized: "Weigh-in")
        case .workout: String(localized: "Training")
        case .breakfast, .lunch, .dinner: displayName
        }
    }
}

#Preview {
    NavigationStack {
        WorkScheduleView()
    }
    .environment(DataStore(seedSampleData: true))
    .preferredColorScheme(.dark)
}
