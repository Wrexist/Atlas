import SwiftUI

/// Settings → Work hours. The usual week (or a rotation of up to four
/// weeks), the next two weeks' single days that differ, how the user's
/// day around work runs, what Atlas plans around it, and what it learned
/// from the user's sleep, meals and workouts. Every change saves at once,
/// like the other settings.
struct WorkScheduleView: View {
    @Environment(DataStore.self) private var dataStore
    @State private var editing: Editing?
    /// The rotation week shown in the usual week, from 0.
    @State private var shownWeek: Int?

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
                    section("Your day") { yourDay }
                    section("What Atlas plans around work") { adapts }
                    section("Learned from you") {
                        if !suggestions.isEmpty { suggestionCard }
                        learning
                    }
                }
            }
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.bottom, Spacing.xxxxl)
            .readableContentWidth()
            .appAnimation(AppAnimation.quick, value: schedule.isEnabled)
            .appAnimation(AppAnimation.quick, value: schedule.rotationWeeks)
        }
        .pageBackground()
        .navigationTitle("Work hours")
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
    }

    private var schedule: WorkSchedule { dataStore.workSchedule }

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
                ForEach(Weekday.allCases) { day in
                    Divider().overlay(AppColor.glassBorder)
                    let shift = schedule.patternShift(week: week, weekday: day.calendarWeekdayValue)
                    ShiftRow(title: Self.weekdayName(day), shift: shift, isException: false) {
                        editing = Editing(target: .weekday(day, week: week), title: Self.weekdayName(day), shift: shift, isException: false)
                    }
                    .accessibilityIdentifier("work-weekday-\(day.rawValue)")
                }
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
                    let changed = schedule.hasSingleDayChange(day, calendar: .current)
                    ShiftRow(title: Self.dayName(day), shift: shift, isException: changed) {
                        editing = Editing(target: .day(day), title: Self.dayName(day), shift: shift, isException: changed)
                    }
                }
            }
        }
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
                learnableRow(.morning)
                Divider().overlay(AppColor.glassBorder)
                learnableRow(.sleep)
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
                    Label("Let Atlas learn this", systemImage: "sparkles")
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

    private var learning: some View {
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
                    LearnedFacts(learned: schedule.learned)
                        .padding(.leading, settingsIconColumnWidth + Spacing.md)
                }
            }
        }
    }

    // MARK: - Suggested times

    private var suggestions: [LearnedTimeEngine.Suggestion] {
        LearnedTimeEngine.suggestions(
            schedule: schedule,
            reminders: DailyReminderSettings.load(training: dataStore.profile.trainingPreferences)
        )
    }

    private var suggestionCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Spacing.md) {
                ForEach(suggestions) { suggestion in
                    if suggestion.id != suggestions.first?.id {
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
        save { updated in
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
        }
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

    static func hours(_ minutes: Int) -> LocalizedStringKey {
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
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

/// A day and its shift, or "Day off", with a chevron into the editor. A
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

/// An icon, a title, a line on what it does, and a row of chips.
private struct ChoiceRow: View {
    let icon: String
    let title: LocalizedStringKey
    let caption: LocalizedStringKey
    let choices: [Int]
    let selected: Int
    let label: (Int) -> LocalizedStringKey
    let onPick: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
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
            }
            FlowLayout(spacing: Spacing.chipSpacing) {
                ForEach(choices, id: \.self) { value in
                    GlassChip(label(value), isSelected: selected == value) {
                        Haptics.selection()
                        onPick(value)
                    }
                }
            }
            .padding(.leading, settingsIconColumnWidth + Spacing.md)
        }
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
                    if let minute = learned.workdayTimes[kind.rawValue] {
                        fact(kind.systemImage, line(kind, clock: WorkScheduleEngine.clock(minute)))
                    }
                    if let minute = learned.dayOffTimes[kind.rawValue] {
                        fact(kind.systemImage, dayOffLine(kind, clock: WorkScheduleEngine.clock(minute)))
                    }
                }
                Text("Reminders move to these times when they are free.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Spacing.xxs)
            } else if stillLearning.isEmpty {
                Text("Nothing yet. Atlas needs a few nights of sleep from Apple Health, and a few days of meals, weigh-ins or workouts.")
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
