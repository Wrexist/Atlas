import SwiftUI

/// Create / edit a single Habit.
///
/// The shape of the screen is the claim that a habit is cheap to make:
/// medallion, name, how often, and a reminder — four decisions, all
/// visible at once, none of them required beyond the name. Everything
/// else the model exposes (category, icon, colour, a numeric target, an
/// exact reminder time) lives one push away behind Customize, so the
/// common path stays type-and-add.
struct HabitEditSheet: View {
    let editing: Habit?
    let onSave: (Habit) -> Void
    let onDelete: ((UUID) -> Void)?
    /// An existing habit's record, shown above its settings: the list
    /// rows only carry today's check, so this is where the streaks and
    /// the half-year heatmap live.
    let history: History?

    struct History {
        let summary: HabitsService.Summary
        let columns: [[HabitsService.HeatmapStatus?]]
        let start: Date?
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var name: String
    @State private var iconSymbol: String
    @State private var tintHex: UInt32
    @State private var scheduleKind: ScheduleKind
    @State private var weekdays: Set<HabitWeekday>
    @State private var timesPerWeek: Int
    @State private var enableTarget: Bool
    @State private var targetValue: Int
    @State private var enableReminder: Bool
    @State private var reminderTime: Date
    @State private var category: HabitCategory
    @State private var showingDeleteConfirm: Bool = false
    @State private var notificationsDenied: Bool = false

    @FocusState private var nameFocused: Bool

    enum ScheduleKind: String, CaseIterable, Identifiable {
        case daily, weekdays, timesPerWeek
        var id: String { rawValue }
        var displayName: LocalizedStringKey {
            switch self {
            case .daily:         return "Daily"
            case .weekdays:      return "Specific days"
            case .timesPerWeek:  return "Times per week"
            }
        }
    }

    init(
        editing: Habit?,
        history: History? = nil,
        onSave: @escaping (Habit) -> Void,
        onDelete: ((UUID) -> Void)? = nil
    ) {
        self.editing = editing
        self.history = history
        self.onSave = onSave
        self.onDelete = onDelete

        let base = editing ?? Habit(
            name: "",
            iconSymbol: HabitIconCatalog.all.first ?? "checkmark.circle.fill",
            tintHex: HabitTintCatalog.all.first ?? 0x6B8AFF
        )
        let scheduleKind: ScheduleKind
        var weekdays = Set(HabitWeekday.allCases)
        var timesPerWeek = 3
        switch base.schedule {
        case .daily:
            scheduleKind = .daily
        case .weekdays(let days):
            scheduleKind = .weekdays
            weekdays = days
        case .timesPerWeek(let n):
            scheduleKind = .timesPerWeek
            timesPerWeek = n
        }
        // Targets saved before the 1...50 cap would leave the stepper out
        // of range, so its first tap would jump to the bound.
        let range = HabitCustomizeView.targetRange
        let savedReminder = base.reminderClock().flatMap {
            Calendar.current.date(bySettingHour: $0.hour, minute: $0.minute, second: 0, of: Date())
        }
        let form = FormState(
            name: base.name,
            iconSymbol: base.iconSymbol,
            tintHex: base.tintHex,
            category: base.category,
            scheduleKind: scheduleKind,
            weekdays: weekdays,
            timesPerWeek: timesPerWeek,
            enableTarget: base.targetValue != nil,
            targetValue: min(max(base.targetValue ?? 8, range.lowerBound), range.upperBound),
            enableReminder: base.reminderTime != nil,
            reminderTime: savedReminder ?? HabitReminderSlot.morning.time()
        )
        _initialForm = State(initialValue: form)
        _name = State(initialValue: form.name)
        _iconSymbol = State(initialValue: form.iconSymbol)
        _tintHex = State(initialValue: form.tintHex)
        _category = State(initialValue: form.category)
        _scheduleKind = State(initialValue: form.scheduleKind)
        _weekdays = State(initialValue: form.weekdays)
        _timesPerWeek = State(initialValue: form.timesPerWeek)
        _enableTarget = State(initialValue: form.enableTarget)
        _targetValue = State(initialValue: form.targetValue)
        _enableReminder = State(initialValue: form.enableReminder)
        _reminderTime = State(initialValue: form.reminderTime)
    }

    /// Everything the form edits, so Cancel and a swipe-down can tell
    /// whether there is anything to lose.
    private struct FormState {
        var name: String
        var iconSymbol: String
        var tintHex: UInt32
        var category: HabitCategory
        var scheduleKind: ScheduleKind
        var weekdays: Set<HabitWeekday>
        var timesPerWeek: Int
        var enableTarget: Bool
        var targetValue: Int
        var enableReminder: Bool
        var reminderTime: Date

        /// What the habit would save as: the other schedule's values and a
        /// target or reminder that's switched off don't count, and the
        /// reminder compares by clock time only.
        var savedShape: [AnyHashable] {
            let schedule: AnyHashable = switch scheduleKind {
            case .daily: AnyHashable(0)
            case .weekdays: AnyHashable(weekdays)
            case .timesPerWeek: AnyHashable(timesPerWeek)
            }
            let clock = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
            return [
                name, iconSymbol, tintHex, category, scheduleKind, schedule,
                enableTarget ? targetValue : -1,
                enableReminder ? (clock.hour ?? 0) * 60 + (clock.minute ?? 0) : -1,
            ]
        }
    }

    /// In @State so a parent re-render (e.g. at midnight, which moves
    /// the default reminder Date to a new day) can't rebuild the baseline.
    @State private var initialForm: FormState

    private var hasChanges: Bool {
        FormState(
            name: name,
            iconSymbol: iconSymbol,
            tintHex: tintHex,
            category: category,
            scheduleKind: scheduleKind,
            weekdays: weekdays,
            timesPerWeek: timesPerWeek,
            enableTarget: enableTarget,
            targetValue: targetValue,
            enableReminder: enableReminder,
            reminderTime: reminderTime
        ).savedShape != initialForm.savedShape
    }

    private func historyCard(_ history: History) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.lg) {
                // A times-per-week habit's streaks count weeks, as its
                // row says; the summary was built from the saved schedule.
                let inWeeks = editing?.schedule.countsStreakInWeeks == true
                // A broken streak is left out, not shown as an empty stat.
                if history.summary.currentStreak > 0 {
                    stat(value: history.summary.currentStreak, label: inWeeks ? "Week streak" : "Streak")
                }
                stat(value: history.summary.bestStreak, label: inWeeks ? "Best weeks" : "Best")
                stat(value: history.summary.totalCompletedDays, label: "Days done")
                Spacer(minLength: 0)
            }
            HabitHeatmap(
                columns: history.columns,
                tint: HabitTintCatalog.color(for: tintHex),
                firstColumnStart: history.start
            )
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    private func stat(value: Int, label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(value > 0 ? "\(value)" : "—")
                .font(AppFont.headline)
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
            Text(label)
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    medallion
                    if let history {
                        historyCard(history)
                    }
                    nameField
                    scheduleSection
                    customizeRow
                    reminderSection
                    if editing != nil, onDelete != nil {
                        deleteButton
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .readableContentWidth()
            }
            .background(AppColor.background.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .pinnedFooter {
                PrimaryCTAButton(title: ctaTitle, icon: editing == nil ? "plus" : nil) {
                    commit()
                }
                .disabled(!canSave)
            }
            .navigationTitle(editing == nil ? "New habit" : "Edit habit")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: CustomizeRoute.self) { _ in
                HabitCustomizeView(
                    category: $category,
                    iconSymbol: $iconSymbol,
                    tintHex: $tintHex,
                    enableTarget: $enableTarget,
                    targetValue: $targetValue,
                    enableReminder: $enableReminder,
                    reminderTime: $reminderTime
                )
            }
            .toolbar {
                // Saving lives on the pinned CTA alone, so there's one
                // obvious place to commit.
                ToolbarItem(placement: .cancellationAction) {
                    DiscardChangesCancelButton(hasChanges: hasChanges) { dismiss() }
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .onAppear {
                if editing == nil { nameFocused = true }
            }
            .task {
                if enableReminder {
                    notificationsDenied = await NotificationService.shared.checkAuthorization() == .denied
                }
            }
            // Covers both the chips and the Customize toggle, which share
            // this state. Asking here is what lets a habit reminder fire
            // for someone who skipped notifications in onboarding.
            .onChange(of: enableReminder) { _, enabled in
                guard enabled else { return }
                Task {
                    notificationsDenied = !(await NotificationService.shared.requestAuthorization())
                }
            }
        }
    }

    /// `navigationDestination` needs a value type to key on, and Customize
    /// is the only push this screen has.
    private struct CustomizeRoute: Hashable {}

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var ctaTitle: LocalizedStringKey {
        editing == nil ? "Add habit" : "Save changes"
    }

    private var tint: Color { HabitTintCatalog.color(for: tintHex) }

    // MARK: - Identity

    /// The habit's icon and colour, at the size that makes them feel like
    /// a choice worth making. Tapping it goes to the same place Customize
    /// does — it's the picker, not decoration.
    private var medallion: some View {
        NavigationLink(value: CustomizeRoute()) {
            Image(systemName: iconSymbol)
                .font(AppFont.scaled(32, weight: .semibold, relativeTo: .title1, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 88, height: 88)
                .background {
                    Circle()
                        .fill(tint.opacity(0.12))
                        .overlay { Circle().strokeBorder(tint.opacity(0.5), lineWidth: 1.5) }
                }
                .appAnimation(AppAnimation.springSnappy, value: tintHex)
                .appAnimation(AppAnimation.springSnappy, value: iconSymbol)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Icon and color")
        .accessibilityHint("Opens the icon and color pickers")
    }

    private var nameField: some View {
        GlassTextField(placeholder: "Habit name", text: $name, icon: nil, focus: $nameFocused)
            .submitLabel(.done)
    }

    // MARK: - Schedule

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            sectionHeader("Schedule")

            settingCard {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        frequencyLabel
                        Spacer(minLength: Spacing.sm)
                        frequencyMenu
                    }
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        frequencyLabel
                        frequencyMenu
                    }
                }
            }

            switch scheduleKind {
            case .daily:
                EmptyView()
            case .weekdays:
                settingCard { weekdayPicker }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            case .timesPerWeek:
                settingCard {
                    Stepper(value: $timesPerWeek, in: 1...7) {
                        Text("^[\(timesPerWeek) time](inflect: true) per week")
                            .font(AppFont.body)
                            .foregroundStyle(AppColor.textPrimary)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: scheduleKind)
    }

    private var frequencyLabel: some View {
        Text("Frequency")
            .font(AppFont.body)
            .foregroundStyle(AppColor.textPrimary)
    }

    private var frequencyMenu: some View {
        Menu {
            Picker("Frequency", selection: $scheduleKind) {
                ForEach(ScheduleKind.allCases) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(scheduleKind.displayName)
                    .font(AppFont.body)
                    .fontWeight(.semibold)
                Image(systemName: "chevron.down")
                    .font(AppFont.scaled(11, weight: .bold))
            }
            .foregroundStyle(AppColor.accentLight)
            .minimumHitArea()
        }
    }

    private var weekdayPicker: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(HabitWeekday.allCases.sorted(by: { $0.calendarOrder < $1.calendarOrder }), id: \.self) { day in
                let isSelected = weekdays.contains(day)
                // Deselecting the LAST remaining day is disabled so the
                // user can't end up with an empty set that commit()
                // silently rewrites to "all days" — they think they
                // picked nothing and got daily (audit Habits H6).
                let isLastSelected = isSelected && weekdays.count == 1
                Button {
                    Haptics.selection()
                    if isSelected { weekdays.remove(day) } else { weekdays.insert(day) }
                } label: {
                    // Capped to fit its seventh of the row at accessibility sizes.
                    Text(day.shortName)
                        .font(AppFont.scaled(13, weight: .bold, in: min(dynamicTypeSize, .xxxLarge)))
                        .foregroundStyle(isSelected ? AppColor.background : AppColor.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: Spacing.minimumHitTarget)
                        .background {
                            Circle().fill(isSelected ? tint : AppColor.surfaceElevated)
                        }
                }
                .buttonStyle(.plain)
                .disabled(isLastSelected)
                .accessibilityShowsLargeContentViewer()
                .accessibilityLabel(day.fullName)
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
        }
    }

    // MARK: - Customize

    private var customizeRow: some View {
        NavigationLink(value: CustomizeRoute()) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "slider.horizontal.3")
                    .font(AppFont.scaled(20, weight: .medium))
                    .foregroundStyle(AppColor.accentPrimary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Customize")
                        .font(AppFont.body)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("Icon, color, target, reminder")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(13, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: Spacing.controlCornerRadius, style: .continuous)
                    .fill(AppColor.surfaceSecondary)
                    .overlay {
                        RoundedRectangle(cornerRadius: Spacing.controlCornerRadius, style: .continuous)
                            .strokeBorder(AppColor.glassBorder, lineWidth: 1)
                    }
            }
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.98))
        .accessibilityElement(children: .combine)
    }

    // MARK: - Reminder

    /// Three times of day rather than a clock. Most habits belong to a
    /// part of the day, not a minute of it, and the exact time is still
    /// there under Customize for the ones that do. Tapping the selected
    /// slot again turns the reminder off.
    private var reminderSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            sectionHeader("Reminder")
            // Side by side, "Eftermiddag" no longer fits at accessibility sizes.
            let chipLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: Spacing.sm))
                : AnyLayout(HStackLayout(spacing: Spacing.sm))
            chipLayout {
                ForEach(HabitReminderSlot.allCases) { slot in
                    reminderChip(slot)
                }
            }
            if enableReminder && notificationsDenied {
                notificationsDeniedRow
            }
        }
    }

    private var notificationsDeniedRow: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        } label: {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(AppFont.scaled(11))
                    .foregroundStyle(AppColor.warning)
                    .accessibilityHidden(true)
                Text("Notifications are off for Atlas. Turn them on in Settings.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textSecondary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Spacing.minimumHitTarget)
        }
        .buttonStyle(.plain)
    }

    private func reminderChip(_ slot: HabitReminderSlot) -> some View {
        let isSelected = enableReminder && HabitReminderSlot(matching: reminderTime) == slot
        return Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.springSnappy) {
                if isSelected {
                    enableReminder = false
                } else {
                    enableReminder = true
                    reminderTime = slot.time()
                }
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: slot.icon)
                    .font(AppFont.scaled(16, weight: .medium))
                    .accessibilityHidden(true)
                Text(slot.title)
                    .font(AppFont.scaled(13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(isSelected ? AppColor.accentInkOnWash : AppColor.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.md)
            .frame(minHeight: Spacing.minimumHitTarget)
            .background {
                if !isSelected {
                    RoundedRectangle(cornerRadius: Spacing.controlCornerRadius, style: .continuous)
                        .strokeBorder(AppColor.glassBorder, lineWidth: 1)
                }
            }
            .modifier(SelectedChipGlass(isSelected: isSelected))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(slot.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    // MARK: - Delete

    private var deleteButton: some View {
        GlassButton(title: "Delete habit",
                    icon: "trash",
                    style: .destructive,
                    isFullWidth: true) {
            showingDeleteConfirm = true
        }
        .confirmationDialog(
            "Delete this habit?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let editing { onDelete?(editing.id) }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes the habit and its streak from your list. This can't be undone.")
        }
    }

    // MARK: - Shared chrome

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(AppFont.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(AppColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func settingCard<Content: View>(
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        content()
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: Spacing.controlCornerRadius, style: .continuous)
                    .fill(AppColor.surfaceSecondary)
                    .overlay {
                        RoundedRectangle(cornerRadius: Spacing.controlCornerRadius, style: .continuous)
                            .strokeBorder(AppColor.glassBorder, lineWidth: 1)
                    }
            }
    }

    // MARK: - Commit

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let schedule: HabitSchedule
        switch scheduleKind {
        case .daily:
            schedule = .daily
        case .weekdays:
            schedule = .weekdays(weekdays.isEmpty ? Set(HabitWeekday.allCases) : weekdays)
        case .timesPerWeek:
            schedule = .timesPerWeek(timesPerWeek)
        }

        // Store the picked hour + minute as a wall-clock time, so the
        // reminder stays at it after the user changes time zone.
        let normalizedReminder: Date? = {
            guard enableReminder else { return nil }
            let timeOnly = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
            return Habit.reminderTime(hour: timeOnly.hour ?? 0, minute: timeOnly.minute ?? 0)
        }()

        let habit = Habit(
            id: editing?.id ?? UUID(),
            name: trimmed,
            iconSymbol: iconSymbol,
            tintHex: tintHex,
            schedule: schedule,
            targetValue: enableTarget ? targetValue : nil,
            reminderTime: normalizedReminder,
            category: category,
            createdAt: editing?.createdAt ?? Date(),
            sortIndex: editing?.sortIndex ?? 0,
            archived: editing?.archived ?? false
        )
        Haptics.success()
        onSave(habit)
        dismiss()
    }
}

/// A selected reminder slot reads as a tinted glass control, not just a
/// brighter outline.
private struct SelectedChipGlass: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        if isSelected {
            content.glassControl(
                .rect(cornerRadius: Spacing.controlCornerRadius),
                tint: AppColor.accentPrimary.opacity(0.18),
                border: AppColor.glassBorderActive
            )
        } else {
            content
        }
    }
}

/// The three parts of a day a habit can be pinned to. Backed by
/// `Habit.reminderTime` — there is no separate stored field, so a habit
/// whose exact time was set under Customize still lands in whichever slot
/// contains it.
enum HabitReminderSlot: String, CaseIterable, Identifiable {
    case morning, afternoon, evening

    var id: String { rawValue }

    var hour: Int {
        switch self {
        case .morning:   return 8
        case .afternoon: return 13
        case .evening:   return 20
        }
    }

    var icon: String {
        switch self {
        case .morning:   return "sun.max"
        case .afternoon: return "sun.horizon"
        case .evening:   return "moon"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .morning:   return "Morning"
        case .afternoon: return "Afternoon"
        case .evening:   return "Evening"
        }
    }

    var accessibilityLabel: LocalizedStringKey {
        switch self {
        case .morning:   return "Remind me in the morning"
        case .afternoon: return "Remind me in the afternoon"
        case .evening:   return "Remind me in the evening"
        }
    }

    /// Today at this slot's hour. Dated rather than date-less so the
    /// stored value stays a real timestamp (audit M9).
    func time(calendar: Calendar = .current) -> Date {
        var components = calendar.dateComponents([.year, .month, .day], from: Date())
        components.hour = hour
        components.minute = 0
        return calendar.date(from: components) ?? Date()
    }

    /// Which slot a stored reminder falls in. Boundaries sit between the
    /// slot hours, so 11:00 is still morning and 17:00 is afternoon.
    init(matching date: Date, calendar: Calendar = .current) {
        switch calendar.component(.hour, from: date) {
        case ..<11:  self = .morning
        case ..<17:  self = .afternoon
        default:     self = .evening
        }
    }
}
