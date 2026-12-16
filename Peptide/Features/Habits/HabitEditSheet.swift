import SwiftUI

/// Create / edit a single Habit, on one page.
///
/// The habit's medallion sits on top and answers every choice below it
/// live: a new icon settles into it, a new colour washes through it, and
/// the line under it reads the schedule and reminder back in words. The
/// sections run in the order a habit is decided — name, how often, when
/// to be reminded, whether it counts toward a number, how it looks — and
/// none of them hides behind a push, so changing a habit is scrolling to
/// the part and tapping it.
struct HabitEditSheet: View {
    let editing: Habit?
    let onSave: (Habit) -> Void
    let onDelete: ((UUID) -> Void)?
    /// An existing habit's record, shown above its settings: the list
    /// rows only carry today's check, so this is where the streaks and
    /// the half-year heatmap live.
    let history: History?
    /// Work & sleep, which places a before-bed, after-waking or after-work
    /// reminder. After work is offered only while work hours are on.
    let work: WorkSchedule?
    /// Opens scrolled to Remind me, for a suggestion that asks the user
    /// to pick a time.
    let focusesReminder: Bool
    /// A new habit filled in from a template, so its name is already
    /// there and the keyboard stays down.
    let isPrefilled: Bool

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
    /// The reminder was set to a minute of its own rather than one of the
    /// three parts of the day, so the Exact chip holds it and its wheel shows.
    @State private var isExactReminder: Bool
    /// Set when the reminder follows the day (bed, waking, work) rather
    /// than the clock; `reminderTime` then holds the time for a day the
    /// anchor can't place.
    @State private var anchorKind: HabitReminderAnchor.Kind?
    @State private var anchorMinutes: Int
    /// When the chosen anchor next rings, worked out as it changes.
    @State private var anchorPreview: HabitAnchorPreview? = nil
    @State private var category: HabitCategory
    @State private var showingDeleteConfirm: Bool = false
    @State private var notificationsDenied: Bool = false
    /// Bumped on every icon or colour pick so the medallion settles.
    @State private var medallionBeat = 0

    @FocusState private var nameFocused: Bool

    /// Each tap on a countable habit adds one, so a target has to be
    /// reachable by tapping.
    static let targetRange = 1...50

    enum ScheduleKind: String, CaseIterable, Identifiable {
        case daily, weekdays, timesPerWeek
        var id: String { rawValue }
        var displayName: LocalizedStringKey {
            switch self {
            case .daily:         return "Every day"
            case .weekdays:      return "Some days"
            case .timesPerWeek:  return "Per week"
            }
        }
    }

    /// `draft` fills in a new habit, from a template; it is saved as a
    /// new one with its own id.
    init(
        editing: Habit?,
        draft: Habit? = nil,
        history: History? = nil,
        work: WorkSchedule? = nil,
        focusesReminder: Bool = false,
        onSave: @escaping (Habit) -> Void,
        onDelete: ((UUID) -> Void)? = nil
    ) {
        self.editing = editing
        self.history = history
        self.work = work
        self.focusesReminder = focusesReminder
        self.isPrefilled = editing == nil && draft != nil
        self.onSave = onSave
        self.onDelete = onDelete

        let base = editing ?? draft ?? Habit(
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
        let range = Self.targetRange
        let clock = base.reminderClock()
        let savedReminder = clock.flatMap {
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
            reminderTime: savedReminder ?? HabitReminderSlot.morning.time(),
            anchor: base.reminderTime == nil ? nil : base.reminderAnchor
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
        _isExactReminder = State(initialValue: form.anchor == nil && clock.map { !HabitReminderSlot.isSlotTime(hour: $0.hour, minute: $0.minute) } ?? false)
        _anchorKind = State(initialValue: form.anchor?.kind)
        _anchorMinutes = State(initialValue: form.anchor?.minutes ?? 30)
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
        var anchor: HabitReminderAnchor?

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
                AnyHashable(enableReminder ? anchor : nil),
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
            reminderTime: reminderTime,
            anchor: draftAnchor
        ).savedShape != initialForm.savedShape
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: Spacing.xl) {
                        hero { scrollToLook(proxy) }
                            .staggeredAppear(index: 0)
                        if let history {
                            historyCard(history)
                                .staggeredAppear(index: 1)
                        }
                        nameField
                            .staggeredAppear(index: 1)
                        scheduleSection
                            .staggeredAppear(index: 2)
                        reminderSection
                            .id(Self.reminderAnchor)
                            .staggeredAppear(index: 3)
                        goalSection
                            .staggeredAppear(index: 4)
                        lookSection
                            .id(Self.lookAnchor)
                            .staggeredAppear(index: 5)
                        if editing != nil, onDelete != nil {
                            deleteButton
                        }
                    }
                    .padding(.horizontal, Spacing.screenPadding)
                    .padding(.top, Spacing.lg)
                    .padding(.bottom, Spacing.xl)
                    .readableContentWidth()
                }
                .task {
                    guard focusesReminder else { return }
                    // After the sheet has risen, so the scroll is seen.
                    try? await Task.sleep(for: .milliseconds(450))
                    AppAnimation.with(AppAnimation.springSmooth) {
                        proxy.scrollTo(Self.reminderAnchor, anchor: .top)
                    }
                }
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
            .toolbar {
                // Saving lives on the pinned CTA alone, so there's one
                // obvious place to commit.
                ToolbarItem(placement: .cancellationAction) {
                    DiscardChangesCancelButton(hasChanges: hasChanges) { dismiss() }
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .onAppear {
                if editing == nil, !isPrefilled { nameFocused = true }
            }
            .task {
                if enableReminder {
                    notificationsDenied = await NotificationService.shared.checkAuthorization() == .denied
                }
            }
            // Asking here is what lets a habit reminder fire for someone
            // who skipped notifications in onboarding.
            .onChange(of: enableReminder) { _, enabled in
                guard enabled else { return }
                Task {
                    notificationsDenied = !(await NotificationService.shared.requestAuthorization())
                }
            }
            .onChange(of: iconSymbol) { medallionBeat &+= 1 }
            .onChange(of: tintHex) { medallionBeat &+= 1 }
        }
    }

    private static let lookAnchor = "habit-look"
    private static let reminderAnchor = "habit-reminder"

    private func scrollToLook(_ proxy: ScrollViewProxy) {
        nameFocused = false
        AppAnimation.with(AppAnimation.springSmooth) {
            proxy.scrollTo(Self.lookAnchor, anchor: .top)
        }
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var ctaTitle: LocalizedStringKey {
        editing == nil ? "Add habit" : "Save changes"
    }

    private var tint: Color { HabitTintCatalog.color(for: tintHex) }

    /// The anchor the form would save, while a reminder is on.
    private var draftAnchor: HabitReminderAnchor? {
        guard enableReminder, let anchorKind else { return nil }
        return HabitReminderAnchor(anchorKind, minutes: anchorMinutes)
    }

    /// The schedule the form would save, for the read-back line and commit.
    private var draftSchedule: HabitSchedule {
        switch scheduleKind {
        case .daily:        return .daily
        case .weekdays:     return .weekdays(weekdays.isEmpty ? Set(HabitWeekday.allCases) : weekdays)
        case .timesPerWeek: return .timesPerWeek(timesPerWeek)
        }
    }

    // MARK: - Hero

    /// The medallion and a line that reads the habit back in words. The
    /// medallion is also the way to its looks: tapping it scrolls there.
    private func hero(onTap: @escaping () -> Void) -> some View {
        VStack(spacing: Spacing.md) {
            Button(action: onTap) { medallion }
                .buttonStyle(ScalePressStyle(pressedScale: 0.96))
                .accessibilityLabel("Icon and color")
                .accessibilityHint("Shows the icon and color choices")
            Text(readBack)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
                .appAnimation(AppAnimation.settle, value: readBack)
        }
        .frame(maxWidth: .infinity)
    }

    /// A raised disc in the habit's colour, lit along its top rim, with
    /// the icon floating a few points over it as the phone tips.
    private var medallion: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.14))
            Circle()
                .strokeBorder(
                    LinearGradient(colors: [AppColor.cardRim, tint.opacity(0.4)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1.5
                )
            MilestoneArtwork(
                symbol: iconSymbol,
                tint: tint,
                size: 60,
                style: .symbol,
                trigger: medallionBeat,
                playsOnArrival: false
            )
            .id(iconSymbol)
            .transition(.scale(scale: 0.6).combined(with: .opacity))
            .tiltParallax(depth: 5)
        }
        .frame(width: 104, height: 104)
        .appShadow(AppShadow.glassSubtle)
        .appAnimation(AppAnimation.springSnappy, value: iconSymbol)
        .appAnimation(AppAnimation.settle, value: tintHex)
    }

    /// "Every day · Reminder 20:00 · Goal 8", or "Every day · 30 min
    /// before bed": what the habit will do, updated as each choice changes.
    private var readBack: String {
        var parts = [draftSchedule.displayName]
        if enableReminder, let draftAnchor {
            parts.append(draftAnchor.phrase)
        } else if enableReminder {
            let time = reminderTime.formatted(date: .omitted, time: .shortened)
            parts.append(String(localized: "Reminder \(time)"))
        } else {
            parts.append(String(localized: "No reminder"))
        }
        if enableTarget {
            parts.append(String(localized: "Goal \(targetValue)"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - History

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
            // Three stats side by side break mid-word past XXXL.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            HabitHeatmap(
                columns: history.columns,
                tint: tint,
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

    private var nameField: some View {
        GlassTextField(placeholder: "Habit name", text: $name, icon: nil, focus: $nameFocused)
            .submitLabel(.done)
    }

    // MARK: - How often

    private var scheduleSection: some View {
        section("How often") {
            GlassSegmentedControl(
                options: ScheduleKind.allCases,
                selected: $scheduleKind,
                label: { $0.displayName }
            )
            // Three segments overflow their pills at accessibility sizes.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            switch scheduleKind {
            case .daily:
                EmptyView()
            case .weekdays:
                settingCard { weekdayPicker }
                    .transition(Self.reveal)
            case .timesPerWeek:
                settingCard { perWeekPicker }
                    .transition(Self.reveal)
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: scheduleKind)
    }

    private var weekdayPicker: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(HabitWeekday.allCases.sorted(by: { $0.calendarOrder < $1.calendarOrder }), id: \.self) { day in
                let isSelected = weekdays.contains(day)
                // Deselecting the LAST remaining day is disabled so the
                // user can't end up with an empty set that commit()
                // silently rewrites to "all days" (audit Habits H6).
                pill(
                    day.shortName,
                    accessibilityLabel: Text(day.fullName),
                    isSelected: isSelected,
                    isDisabled: isSelected && weekdays.count == 1
                ) {
                    if isSelected { weekdays.remove(day) } else { weekdays.insert(day) }
                }
            }
        }
    }

    /// One tap per count instead of a stepper: the seven numbers are the
    /// whole range, so the choice is visible before it's made.
    private var perWeekPicker: some View {
        VStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.xs) {
                ForEach(1...7, id: \.self) { count in
                    pill(
                        "\(count)",
                        accessibilityLabel: Text("^[\(count) time](inflect: true) per week"),
                        isSelected: timesPerWeek == count,
                        isDisabled: false
                    ) {
                        timesPerWeek = count
                    }
                }
            }
            Text("^[\(timesPerWeek) time](inflect: true) per week")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .contentTransition(.numericText(value: Double(timesPerWeek)))
                .appAnimation(AppAnimation.springSnappy, value: timesPerWeek)
                .accessibilityHidden(true)
        }
    }

    /// A round key in a row of seven: the habit's colour when chosen.
    private func pill(
        _ label: String,
        accessibilityLabel: Text,
        isSelected: Bool,
        isDisabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.springSnappy, action)
        } label: {
            // Capped to fit its seventh of the row at accessibility sizes.
            Text(verbatim: label)
                .font(AppFont.scaled(13, weight: .bold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(isSelected ? AppColor.background : AppColor.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: Spacing.minimumHitTarget)
                .background {
                    Circle()
                        .fill(isSelected ? tint : AppColor.surfaceElevated)
                        .overlay {
                            Circle().strokeBorder(
                                LinearGradient(colors: [AppColor.cardRim, .clear], startPoint: .top, endPoint: .center),
                                lineWidth: 1
                            )
                        }
                        .appShadow(isSelected ? AppShadow.tileDrop : AppShadow.tileContact)
                }
                .scaleEffect(isSelected ? 1 : 0.94)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    // MARK: - Reminder

    /// Three parts of the day and an exact minute on the first row; on the
    /// second, moments of the user's own day: before bed, after waking and
    /// after work. Tapping the chosen chip again turns the reminder off.
    private var reminderSection: some View {
        section("Remind me") {
            // Four side by side no longer fit at accessibility sizes.
            let chipLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: Spacing.sm))
                : AnyLayout(HStackLayout(spacing: Spacing.sm))
            chipLayout {
                ForEach(HabitReminderSlot.allCases) { slot in
                    reminderChip(
                        icon: slot.icon,
                        title: Text(slot.title),
                        accessibilityLabel: Text(slot.accessibilityLabel),
                        isSelected: enableReminder && !isExactReminder && anchorKind == nil
                            && HabitReminderSlot(matching: reminderTime) == slot
                    ) { selected in
                        enableReminder = !selected
                        isExactReminder = false
                        anchorKind = nil
                        if !selected { reminderTime = slot.time() }
                    }
                }
                let exactSelected = enableReminder && isExactReminder && anchorKind == nil
                reminderChip(
                    icon: "clock",
                    title: exactSelected
                        ? Text(reminderTime, format: .dateTime.hour().minute())
                        : Text("Exact"),
                    accessibilityLabel: Text("Remind me at an exact time"),
                    isSelected: exactSelected
                ) { selected in
                    enableReminder = !selected
                    isExactReminder = !selected
                    anchorKind = nil
                }
            }
            chipLayout {
                ForEach(anchorKinds) { kind in
                    reminderChip(
                        icon: kind.icon,
                        title: Text(kind.chipTitle),
                        accessibilityLabel: Text(kind.accessibilityLabel),
                        isSelected: enableReminder && anchorKind == kind
                    ) { selected in
                        pickAnchor(selected ? nil : kind)
                    }
                }
            }
            if let draftAnchor {
                settingCard { anchorOffsetPicker(draftAnchor) }
                    .transition(Self.reveal)
            }
            if enableReminder && isExactReminder && anchorKind == nil {
                settingCard {
                    DatePicker("Time", selection: $reminderTime, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                }
                .transition(Self.reveal)
            }
            if enableReminder {
                Text("Tap the chosen time again to turn the reminder off.")
                    .font(AppFont.caption2)
                    .foregroundStyle(AppColor.textTertiary)
                    .transition(.opacity)
            }
            if enableReminder && notificationsDenied {
                notificationsDeniedRow
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: enableReminder)
        .appAnimation(AppAnimation.springSnappy, value: isExactReminder)
        .appAnimation(AppAnimation.springSnappy, value: anchorKind)
        .onChange(of: draftAnchor, initial: true) { _, anchor in
            anchorPreview = anchor.map { HabitAnchorPreview.make(for: $0, work: work, now: Date()) }
        }
    }

    /// After work only while work hours are on, or when the habit already
    /// uses it, so it can still be switched off.
    private var anchorKinds: [HabitReminderAnchor.Kind] {
        HabitReminderAnchor.Kind.allCases.filter { kind in
            kind != .afterWork || work?.isEnabled == true || anchorKind == .afterWork
        }
    }

    /// Picks an anchor, or with nil turns the reminder off. The time kept
    /// for a day the anchor can't place is the part of the day it sits in.
    private func pickAnchor(_ kind: HabitReminderAnchor.Kind?) {
        guard let kind else {
            enableReminder = false
            anchorKind = nil
            return
        }
        enableReminder = true
        isExactReminder = false
        anchorKind = kind
        anchorMinutes = HabitReminderAnchor.standard(kind).minutes
        reminderTime = kind.fallbackSlot.time()
    }

    /// How long before bed or after waking or work, one tap each, and
    /// when that next lands.
    private func anchorOffsetPicker(_ anchor: HabitReminderAnchor) -> some View {
        VStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.xs) {
                ForEach(HabitReminderAnchor.offsetChoices, id: \.self) { minutes in
                    pill(
                        "\(minutes)",
                        accessibilityLabel: Text(HabitReminderAnchor(anchor.kind, minutes: minutes).phrase),
                        isSelected: anchorMinutes == minutes,
                        isDisabled: false
                    ) {
                        anchorMinutes = minutes
                    }
                }
            }
            Text(anchor.phrase)
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .contentTransition(.numericText(value: Double(anchorMinutes)))
                .appAnimation(AppAnimation.springSnappy, value: anchorMinutes)
                .accessibilityHidden(true)
            if let anchorPreview {
                anchorPreviewRow(anchorPreview)
                    .transition(.opacity)
            }
        }
    }

    /// "Tonight about 22:15", or why the anchor can't be placed yet and
    /// the time it rings at until it can.
    private func anchorPreviewRow(_ preview: HabitAnchorPreview) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Image(systemName: preview.isPlaced ? "clock" : "info.circle")
                .font(AppFont.scaled(11, weight: .semibold))
                .foregroundStyle(preview.isPlaced ? tint : AppColor.textTertiary)
                .accessibilityHidden(true)
            Text(preview.text(fallback: reminderTime))
                .font(AppFont.footnote)
                .foregroundStyle(preview.isPlaced ? AppColor.textPrimary : AppColor.textSecondary)
                .monospacedDigit()
                .multilineTextAlignment(.leading)
                .contentTransition(.numericText())
                .appAnimation(AppAnimation.settle, value: preview)
            Spacer(minLength: 0)
        }
        .padding(.top, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private func reminderChip(
        icon: String,
        title: Text,
        accessibilityLabel: Text,
        isSelected: Bool,
        onTap: @escaping (_ wasSelected: Bool) -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.springSnappy) { onTap(isSelected) }
        } label: {
            let content = Group {
                Image(systemName: icon)
                    .font(AppFont.scaled(16, weight: .medium))
                    .symbolVariant(isSelected ? .fill : .none)
                    .accessibilityHidden(true)
                title
                    .font(AppFont.scaled(13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .monospacedDigit()
            }
            // Stacked inside a quarter of the row; side by side once the
            // chips get a row each at accessibility sizes.
            let chipContent = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(HStackLayout(spacing: Spacing.xs))
                : AnyLayout(VStackLayout(spacing: Spacing.xs))
            chipContent { content }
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
        .buttonStyle(ScalePressStyle(pressedScale: 0.96))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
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
                Text("Notifications are off for Winday. Turn them on in Settings.")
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

    // MARK: - Goal

    private var goalSection: some View {
        section("Goal") {
            settingCard {
                VStack(spacing: Spacing.lg) {
                    Toggle(isOn: Binding(
                        get: { enableTarget },
                        set: { on in AppAnimation.with(AppAnimation.springSnappy) { enableTarget = on } }
                    )) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Count toward a number")
                                .font(AppFont.body)
                                .foregroundStyle(AppColor.textPrimary)
                            Text(enableTarget ? targetHint : "Off: one tap marks it done.")
                                .font(AppFont.caption2)
                                .foregroundStyle(AppColor.textTertiary)
                        }
                    }
                    if enableTarget {
                        counter
                            .transition(Self.reveal)
                    }
                }
            }
        }
    }

    private var counter: some View {
        HStack(spacing: Spacing.lg) {
            GlassIconButton(icon: "minus", accessibilityLabel: "Decrease") { stepTarget(-1) }
                .disabled(targetValue <= Self.targetRange.lowerBound)
            Text(verbatim: "\(targetValue)")
                .font(AppFont.scaled(34, weight: .bold, design: .rounded, relativeTo: .largeTitle))
                .foregroundStyle(tint)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(targetValue)))
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Target")
                .accessibilityValue(Text(verbatim: "\(targetValue)"))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: stepTarget(1)
                    case .decrement: stepTarget(-1)
                    @unknown default: break
                    }
                }
            GlassIconButton(icon: "plus", accessibilityLabel: "Increase") { stepTarget(1) }
                .disabled(targetValue >= Self.targetRange.upperBound)
        }
    }

    private func stepTarget(_ delta: Int) {
        let next = min(max(targetValue + delta, Self.targetRange.lowerBound), Self.targetRange.upperBound)
        guard next != targetValue else { return }
        Haptics.selection()
        AppAnimation.with(AppAnimation.springSnappy) { targetValue = next }
    }

    private var targetHint: LocalizedStringKey {
        switch category {
        case .health:        return "e.g. 8 (glasses of water)"
        case .fitness:       return "e.g. 3 (sets), 5 (stretch breaks)"
        case .learning:      return "e.g. 20 (pages), 1 (lesson)"
        case .mindfulness:   return "e.g. 10 (minutes meditating)"
        case .productivity:  return "e.g. 3 (deep-work blocks)"
        case .custom:        return "Set whatever number reads naturally."
        }
    }

    // MARK: - Look

    private var lookSection: some View {
        section("Look") {
            settingCard {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    lookLabel("Color")
                    colorRow
                    lookLabel("Icon")
                    iconGrid
                    lookLabel("Category")
                    categoryRow
                }
            }
        }
    }

    private func lookLabel(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(AppFont.footnote)
            .fontWeight(.semibold)
            .foregroundStyle(AppColor.textTertiary)
            .accessibilityAddTraits(.isHeader)
    }

    private var colorRow: some View {
        // A grid like the icons below, so every swatch is in view and the
        // row sits evenly in its card instead of scrolling off one edge.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40, maximum: 48), spacing: Spacing.sm)],
                  spacing: Spacing.sm) {
            ForEach(HabitTintCatalog.all, id: \.self) { hex in
                let isSelected = tintHex == hex
                Button {
                    Haptics.selection()
                    AppAnimation.with(AppAnimation.springSnappy) { tintHex = hex }
                } label: {
                    ZStack {
                        Circle()
                            .fill(HabitTintCatalog.color(for: hex))
                            .overlay {
                                Circle().strokeBorder(
                                    LinearGradient(colors: [AppColor.cardRim, .clear], startPoint: .top, endPoint: .center),
                                    lineWidth: 1
                                )
                            }
                            .frame(width: 32, height: 32)
                            .appShadow(AppShadow.tileDrop)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(AppFont.scaled(13, weight: .bold, in: min(dynamicTypeSize, .xxxLarge)))
                                .foregroundStyle(AppColor.background)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .padding(Spacing.xxs)
                    .overlay {
                        Circle().strokeBorder(isSelected ? AppColor.textPrimary : .clear, lineWidth: 1.5)
                    }
                    .scaleEffect(isSelected ? 1.06 : 1)
                    .minimumHitArea()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(HabitTintCatalog.name(for: hex))
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(.vertical, Spacing.xxs)
    }

    private var iconGrid: some View {
        // `.adaptive` so the grid reflows to fit the available width —
        // a hard-coded column count breaks on the narrowest iPhone.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40, maximum: 48), spacing: Spacing.sm)],
                  spacing: Spacing.sm) {
            ForEach(HabitIconCatalog.all, id: \.self) { symbol in
                let isSelected = iconSymbol == symbol
                Button {
                    Haptics.selection()
                    AppAnimation.with(AppAnimation.springSnappy) { iconSymbol = symbol }
                } label: {
                    // Capped: the circle is a fixed 38pt, and an uncapped
                    // glyph spills over its neighbours at accessibility sizes.
                    Image(systemName: symbol)
                        .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                        .foregroundStyle(isSelected ? tint : AppColor.textSecondary)
                        .frame(width: 38, height: 38)
                        .background {
                            Circle()
                                .fill(isSelected ? tint.opacity(0.18) : AppColor.surfaceElevated)
                                .overlay {
                                    Circle().strokeBorder(
                                        isSelected ? AnyShapeStyle(tint) : AnyShapeStyle(LinearGradient(colors: [AppColor.cardRim, .clear], startPoint: .top, endPoint: .center)),
                                        lineWidth: 1
                                    )
                                }
                        }
                        .scaleEffect(isSelected ? 1.08 : 1)
                        .minimumHitArea()
                }
                .buttonStyle(.plain)
                .accessibilityShowsLargeContentViewer()
                .accessibilityLabel(HabitIconCatalog.accessibilityName(for: symbol))
                .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(.vertical, Spacing.xxs)
    }

    /// Which ring the habit fills on Today and the watch: Fitness goes to
    /// training, everything else to health.
    private var categoryRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(HabitCategory.allCases) { option in
                    let isSelected = category == option
                    Button {
                        Haptics.selection()
                        AppAnimation.with(AppAnimation.springSnappy) { category = option }
                    } label: {
                        Label(option.displayName, systemImage: option.icon)
                            .font(AppFont.scaled(13, weight: .semibold))
                            .foregroundStyle(isSelected ? AppColor.accentInkOnWash : AppColor.textSecondary)
                            .padding(.horizontal, Spacing.md)
                            .frame(minHeight: Spacing.minimumHitTarget)
                            .background {
                                if !isSelected {
                                    Capsule().strokeBorder(AppColor.glassBorder, lineWidth: 1)
                                }
                            }
                            .modifier(SelectedChipGlass(isSelected: isSelected, shape: .capsule))
                    }
                    .buttonStyle(ScalePressStyle(pressedScale: 0.96))
                    .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
                }
            }
        }
        .scrollClipDisabled()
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

    private static var reveal: AnyTransition {
        .opacity.combined(with: .move(edge: .top))
    }

    private func section<Content: View>(
        _ title: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(title)
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            content()
        }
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
            schedule: draftSchedule,
            targetValue: enableTarget ? targetValue : nil,
            reminderTime: normalizedReminder,
            reminderAnchor: draftAnchor,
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

/// A selected chip reads as a tinted glass control, not just a brighter
/// outline.
struct SelectedChipGlass: ViewModifier {
    enum Silhouette { case rounded, capsule }

    let isSelected: Bool
    var shape: Silhouette = .rounded

    func body(content: Content) -> some View {
        if isSelected {
            switch shape {
            case .rounded:
                content.glassControl(
                    .rect(cornerRadius: Spacing.controlCornerRadius),
                    tint: AppColor.accentPrimary.opacity(0.18),
                    border: AppColor.glassBorderActive
                )
            case .capsule:
                content.glassControl(
                    .capsule,
                    tint: AppColor.accentPrimary.opacity(0.18),
                    border: AppColor.glassBorderActive
                )
            }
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

    /// True when a stored time is exactly one of the slots' hours, so the
    /// editor shows it as that part of the day rather than an exact time.
    static func isSlotTime(hour: Int, minute: Int) -> Bool {
        minute == 0 && allCases.contains { $0.hour == hour }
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

/// When a chosen anchor next rings, for the line under its offsets.
struct HabitAnchorPreview: Equatable {
    enum When: Equatable { case today, tonight, tomorrow }

    /// Nil when neither today nor tomorrow can place it.
    let when: When?
    let date: Date?
    let kind: HabitReminderAnchor.Kind

    var isPlaced: Bool { date != nil }

    /// Today's ring while it is still ahead, else tomorrow's.
    static func make(for anchor: HabitReminderAnchor, work: WorkSchedule?, now: Date, calendar: Calendar = .current) -> HabitAnchorPreview {
        let today = calendar.startOfDay(for: now)
        let close: (Date) -> EveningClose? = { EveningClose.closed(on: $0, calendar: calendar) }
        if let date = HabitAnchorEngine.fireDate(for: anchor, on: today, work: work, calendar: calendar, close: close), date > now {
            return HabitAnchorPreview(when: anchor.kind == .beforeBed ? .tonight : .today, date: date, kind: anchor.kind)
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
           let date = HabitAnchorEngine.fireDate(for: anchor, on: tomorrow, work: work, calendar: calendar, close: close) {
            return HabitAnchorPreview(when: .tomorrow, date: date, kind: anchor.kind)
        }
        return HabitAnchorPreview(when: nil, date: nil, kind: anchor.kind)
    }

    func text(fallback: Date) -> String {
        guard let date, let when else {
            let time = fallback.formatted(date: .omitted, time: .shortened)
            switch kind {
            case .beforeBed, .afterWake:
                return String(localized: "Needs a bedtime in Work & sleep. Until then it rings at \(time).", comment: "Habit editor: a before-bed or after-waking reminder can't be placed yet; the value is the time it rings at meanwhile, e.g. 20:00")
            case .afterWork:
                return String(localized: "No shift today or tomorrow. On days off it rings at \(time).", comment: "Habit editor: an after-work reminder has no shift to follow; the value is the time it rings at on days off, e.g. 20:00")
            }
        }
        let time = date.formatted(date: .omitted, time: .shortened)
        switch when {
        case .today:    return String(localized: "Today about \(time)", comment: "Habit editor: when an after-waking or after-work reminder rings today, e.g. Today about 17:45")
        case .tonight:  return String(localized: "Tonight about \(time)", comment: "Habit editor: when a before-bed reminder rings tonight, e.g. Tonight about 22:15")
        case .tomorrow: return String(localized: "Tomorrow about \(time)", comment: "Habit editor: when an anchored reminder next rings, tomorrow, e.g. Tomorrow about 07:00")
        }
    }
}

private extension HabitReminderAnchor.Kind {
    var icon: String {
        switch self {
        case .beforeBed: return "moon.zzz"
        case .afterWake: return "sunrise"
        case .afterWork: return "briefcase"
        }
    }

    var chipTitle: LocalizedStringKey {
        switch self {
        case .beforeBed: return "Before bed"
        case .afterWake: return "After waking"
        case .afterWork: return "After work"
        }
    }

    var accessibilityLabel: LocalizedStringKey {
        switch self {
        case .beforeBed: return "Remind me before bed"
        case .afterWake: return "Remind me after waking"
        case .afterWork: return "Remind me after work"
        }
    }

    /// The part of the day a reminder rings in when the anchor can't be
    /// placed that day.
    var fallbackSlot: HabitReminderSlot {
        switch self {
        case .afterWake: return .morning
        case .beforeBed, .afterWork: return .evening
        }
    }
}
