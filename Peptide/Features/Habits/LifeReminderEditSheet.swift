import SwiftUI

/// Create / edit a `LifeReminder` on one page: what, when, and whether it
/// comes back. Built for the fewest taps: a new reminder opens with the
/// title focused and "In 1 hour" already chosen, so typing a few words
/// and tapping Add is a whole reminder. The line under When reads the
/// date back as each choice changes.
struct LifeReminderEditSheet: View {
    let editing: LifeReminder?
    let onSave: (LifeReminder) -> Void
    let onDelete: ((UUID) -> Void)?
    /// Half an hour before tonight's bedtime, offered as "Before bed"
    /// while Work & sleep knows it and it is still ahead.
    let beforeBed: Date?
    /// A new reminder filled in from a template, so its title is already
    /// there and the keyboard stays down.
    let isPrefilled: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var title: String
    @State private var iconSymbol: String
    @State private var dueAt: Date
    /// The chip that set `dueAt`; nil once an existing reminder's own
    /// date is kept.
    @State private var when: WhenChoice?
    @State private var repeatKind: RepeatKind
    @State private var everyDays: Int
    @State private var weekday: HabitWeekday
    @State private var monthDay: Int
    @State private var showingIcons = false
    @State private var showingDeleteConfirm = false
    @State private var notificationsDenied = false
    /// In @State so a parent re-render can't rebuild the baseline.
    @State private var initialForm: FormState

    @FocusState private var titleFocused: Bool

    /// Intervals offered for "every N days", short to long.
    static let dayChoices = [2, 3, 5, 7, 14, 30]

    enum WhenChoice: Hashable {
        case quick(LifeReminderEngine.QuickPick)
        case beforeBed
        case pick
    }

    enum RepeatKind: String, CaseIterable, Identifiable {
        case never, everyDays, weekly, monthly
        var id: String { rawValue }
        var label: LocalizedStringKey {
            switch self {
            case .never:     return "Never"
            case .everyDays: return "Interval"
            case .weekly:    return "Weekly"
            case .monthly:   return "Monthly"
            }
        }
    }

    /// Everything the form edits, so Cancel and a swipe-down can tell
    /// whether there is anything to lose.
    private struct FormState: Equatable {
        var title: String
        var iconSymbol: String
        var dueAt: Date
        var rule: LifeReminderRepeat?
    }

    /// `draft` fills in a new reminder, from a template; it is saved as a
    /// new one with its own id.
    init(
        editing: LifeReminder?,
        draft: LifeReminder? = nil,
        beforeBed: Date? = nil,
        onSave: @escaping (LifeReminder) -> Void,
        onDelete: ((UUID) -> Void)? = nil
    ) {
        self.editing = editing
        self.beforeBed = beforeBed
        self.isPrefilled = editing == nil && draft != nil
        self.onSave = onSave
        self.onDelete = onDelete

        let calendar = Calendar.current
        let source = editing ?? draft
        let due = source?.dueAt ?? LifeReminderEngine.date(for: .inAnHour, now: Date(), calendar: calendar)
        let dueDay = calendar.component(.day, from: due)
        var kind = RepeatKind.never
        var everyDays = 7
        var weekday = HabitWeekday.from(date: due, calendar: calendar) ?? .monday
        var monthDay = dueDay > 28 ? LifeReminderRepeat.lastDayOfMonth : dueDay
        switch source?.repeatRule {
        case nil:
            break
        case .everyDays(let days):
            kind = .everyDays
            everyDays = days
        case .weekly(let day):
            kind = .weekly
            weekday = day
        case .monthly(let day):
            kind = .monthly
            monthDay = day
        }
        let form = FormState(
            title: source?.title ?? "",
            iconSymbol: source?.iconSymbol ?? LifeReminder.defaultIcon,
            dueAt: due,
            rule: source?.repeatRule
        )
        _initialForm = State(initialValue: form)
        _title = State(initialValue: form.title)
        _iconSymbol = State(initialValue: form.iconSymbol)
        _dueAt = State(initialValue: due)
        _when = State(initialValue: source == nil ? .quick(.inAnHour) : nil)
        _repeatKind = State(initialValue: kind)
        _everyDays = State(initialValue: everyDays)
        _weekday = State(initialValue: weekday)
        _monthDay = State(initialValue: monthDay)
    }

    private var draftRule: LifeReminderRepeat? {
        switch repeatKind {
        case .never:     return nil
        case .everyDays: return .everyDays(everyDays)
        case .weekly:    return .weekly(weekday)
        case .monthly:   return .monthly(day: monthDay)
        }
    }

    /// The date it will save with: moved to the chosen weekday or day of
    /// the month when the picked date isn't one.
    private var effectiveDue: Date {
        LifeReminderEngine.aligned(dueAt, to: draftRule, calendar: .current)
    }

    private var hasChanges: Bool {
        FormState(title: title, iconSymbol: iconSymbol, dueAt: dueAt, rule: draftRule) != initialForm
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    titleSection
                        .staggeredAppear(index: 0)
                    whenSection
                        .staggeredAppear(index: 1)
                    repeatSection
                        .staggeredAppear(index: 2)
                    if editing != nil, onDelete != nil {
                        deleteButton
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.xl)
                .readableContentWidth()
            }
            .background(AppColor.background.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .pinnedFooter {
                PrimaryCTAButton(title: editing == nil ? "Add reminder" : "Save changes", icon: editing == nil ? "plus" : nil) {
                    commit()
                }
                .disabled(!canSave)
            }
            .navigationTitle(editing == nil ? "New reminder" : "Edit reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    DiscardChangesCancelButton(hasChanges: hasChanges) { dismiss() }
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .onAppear {
                if editing == nil, !isPrefilled { titleFocused = true }
            }
            // Only reads the answer: the question itself waits for Save,
            // so opening the sheet never puts a system alert over it.
            .task {
                notificationsDenied = await NotificationService.shared.checkAuthorization() == .denied
            }
        }
    }

    // MARK: - Title and icon

    private var titleSection: some View {
        VStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                iconButton
                GlassTextField(placeholder: "What to remember", text: $title, icon: nil, focus: $titleFocused)
                    .submitLabel(.done)
            }
            if showingIcons {
                settingCard { iconGrid }
                    .transition(Self.reveal)
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: showingIcons)
    }

    /// The reminder's icon, which opens the icon choices under the field.
    private var iconButton: some View {
        Button {
            Haptics.selection()
            titleFocused = false
            AppAnimation.with(AppAnimation.springSnappy) { showingIcons.toggle() }
        } label: {
            Image(systemName: iconSymbol)
                .font(AppFont.scaled(20, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .foregroundStyle(AppColor.accentInkOnWash)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Spacing.minimumHitTarget + Spacing.xs, height: Spacing.minimumHitTarget + Spacing.xs)
                .background {
                    Circle()
                        .fill(AppColor.accentPrimary.opacity(0.14))
                        .overlay {
                            Circle().strokeBorder(
                                showingIcons ? AnyShapeStyle(AppColor.glassBorderActive) : AnyShapeStyle(AppColor.glassBorder),
                                lineWidth: 1
                            )
                        }
                }
        }
        .buttonStyle(ScalePressStyle(pressedScale: 0.94))
        .accessibilityLabel("Icon")
        .accessibilityValue(Text(HabitIconCatalog.accessibilityName(for: iconSymbol)))
        .accessibilityHint("Shows the icon choices")
    }

    private var iconGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40, maximum: 48), spacing: Spacing.sm)],
                  spacing: Spacing.sm) {
            ForEach(HabitIconCatalog.all, id: \.self) { symbol in
                let isSelected = iconSymbol == symbol
                Button {
                    Haptics.selection()
                    AppAnimation.with(AppAnimation.springSnappy) { iconSymbol = symbol }
                } label: {
                    Image(systemName: symbol)
                        .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                        .foregroundStyle(isSelected ? AppColor.accentInkOnWash : AppColor.textSecondary)
                        .frame(width: 38, height: 38)
                        .background {
                            Circle()
                                .fill(isSelected ? AppColor.accentPrimary.opacity(0.18) : AppColor.surfaceElevated)
                                .overlay {
                                    Circle().strokeBorder(
                                        isSelected ? AnyShapeStyle(AppColor.glassBorderActive) : AnyShapeStyle(LinearGradient(colors: [AppColor.cardRim, .clear], startPoint: .top, endPoint: .center)),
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

    // MARK: - When

    private var whenSection: some View {
        section("When") {
            Text(LifeReminderFormat.when(effectiveDue, now: Date()))
                .font(AppFont.title3)
                .foregroundStyle(AppColor.textPrimary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .appAnimation(AppAnimation.settle, value: effectiveDue)
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: Spacing.sm) {
                ForEach(whenRows.indices, id: \.self) { row in
                    HStack(spacing: Spacing.xs) {
                        ForEach(whenRows[row], id: \.self) { choice in
                            whenChip(for: choice)
                        }
                    }
                }
            }
            if when == .pick {
                settingCard {
                    DatePicker("Date and time", selection: $dueAt, displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .tint(AppColor.accentPrimary)
                }
                .transition(Self.reveal)
            }
            if notificationsDenied {
                notificationsDeniedRow
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: when)
    }

    /// Five side by side, or two rows of three once "Before bed" joins
    /// them; one a row at accessibility sizes.
    private var whenRows: [[WhenChoice]] {
        var choices = LifeReminderEngine.QuickPick.allCases.map(WhenChoice.quick)
        if beforeBed != nil { choices.append(.beforeBed) }
        choices.append(.pick)
        if dynamicTypeSize.isAccessibilitySize { return choices.map { [$0] } }
        guard choices.count > 5 else { return [choices] }
        return [Array(choices.prefix(3)), Array(choices.dropFirst(3))]
    }

    @ViewBuilder
    private func whenChip(for choice: WhenChoice) -> some View {
        switch choice {
        case .quick(let pick):
            whenChip(icon: pick.icon, title: pick.title, isSelected: when == choice) {
                when = choice
                dueAt = LifeReminderEngine.date(for: pick, now: Date(), calendar: .current)
            }
        case .beforeBed:
            whenChip(icon: "moon.zzz", title: "Before bed", isSelected: when == choice) {
                when = choice
                if let beforeBed { dueAt = beforeBed }
            }
        case .pick:
            whenChip(icon: "calendar", title: "Pick", isSelected: when == choice) {
                when = when == .pick ? nil : .pick
            }
        }
    }

    private func whenChip(
        icon: String,
        title: LocalizedStringKey,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            titleFocused = false
            AppAnimation.with(AppAnimation.springSnappy, action)
        } label: {
            let content = Group {
                Image(systemName: icon)
                    .font(AppFont.scaled(16, weight: .medium))
                    .symbolVariant(isSelected ? .fill : .none)
                    .accessibilityHidden(true)
                Text(title)
                    .font(AppFont.scaled(13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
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
        .accessibilityLabel(Text(title))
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

    // MARK: - Repeat

    private var repeatSection: some View {
        section("Repeat") {
            GlassSegmentedControl(
                options: RepeatKind.allCases,
                selected: $repeatKind,
                label: { $0.label }
            )
            // Four segments overflow their pills at accessibility sizes.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            switch repeatKind {
            case .never:
                EmptyView()
            case .everyDays:
                settingCard { everyDaysPicker }
                    .transition(Self.reveal)
            case .weekly:
                settingCard { weekdayPicker }
                    .transition(Self.reveal)
            case .monthly:
                settingCard { monthDayPicker }
                    .transition(Self.reveal)
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: repeatKind)
    }

    /// The usual intervals, plus a template's own longer one (a new
    /// toothbrush head every 90 days) so it shows as chosen.
    private var offeredDayChoices: [Int] {
        guard case .everyDays(let days)? = initialForm.rule, !Self.dayChoices.contains(days) else {
            return Self.dayChoices
        }
        return (Self.dayChoices + [days]).sorted()
    }

    private var everyDaysPicker: some View {
        VStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.xs) {
                ForEach(offeredDayChoices, id: \.self) { days in
                    pill(
                        "\(days)",
                        accessibilityLabel: Text("Every \(days) days"),
                        isSelected: everyDays == days
                    ) {
                        everyDays = days
                    }
                }
            }
            ruleCaption(Text("Every \(everyDays) days, counted from the day you tick it off."))
        }
    }

    private var weekdayPicker: some View {
        VStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.xs) {
                ForEach(HabitWeekday.allCases.sorted(by: { $0.calendarOrder < $1.calendarOrder }), id: \.self) { day in
                    pill(day.shortName, accessibilityLabel: Text(day.fullName), isSelected: weekday == day) {
                        weekday = day
                    }
                }
            }
            ruleCaption(Text(LifeReminderRepeat.weekly(weekday).displayName))
        }
    }

    /// Days 1 to 28 fit every month; Last follows the month's length.
    private var monthDayPicker: some View {
        VStack(spacing: Spacing.sm) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.xs), count: 7), spacing: Spacing.xs) {
                ForEach(1...28, id: \.self) { day in
                    pill("\(day)", accessibilityLabel: Text(LifeReminderRepeat.monthly(day: day).displayName), isSelected: monthDay == day) {
                        monthDay = day
                    }
                }
                pill(
                    String(localized: "Last"),
                    accessibilityLabel: Text("Monthly on the last day"),
                    isSelected: monthDay == LifeReminderRepeat.lastDayOfMonth
                ) {
                    monthDay = LifeReminderRepeat.lastDayOfMonth
                }
            }
            ruleCaption(Text(LifeReminderRepeat.monthly(day: monthDay).displayName))
        }
    }

    private func ruleCaption(_ text: Text) -> some View {
        text
            .font(AppFont.footnote)
            .foregroundStyle(AppColor.textSecondary)
            .multilineTextAlignment(.center)
            .contentTransition(.numericText())
            .appAnimation(AppAnimation.springSnappy, value: draftRule)
            .accessibilityHidden(true)
    }

    /// A round key in a row: the accent when chosen.
    private func pill(
        _ label: String,
        accessibilityLabel: Text,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.springSnappy, action)
        } label: {
            Text(verbatim: label)
                .font(AppFont.scaled(13, weight: .bold, in: min(dynamicTypeSize, .xxxLarge)))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isSelected ? AppColor.onAccent : AppColor.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: Spacing.minimumHitTarget)
                .background {
                    Circle()
                        .fill(isSelected ? AppColor.accentFill : AppColor.surfaceElevated)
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
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    // MARK: - Delete

    private var deleteButton: some View {
        GlassButton(title: "Delete reminder",
                    icon: "trash",
                    style: .destructive,
                    isFullWidth: true) {
            showingDeleteConfirm = true
        }
        .confirmationDialog(
            "Delete this reminder?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let editing { onDelete?(editing.id) }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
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
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var reminder = editing ?? LifeReminder(title: trimmed, dueAt: effectiveDue)
        reminder.title = trimmed
        reminder.iconSymbol = iconSymbol
        reminder.dueAt = effectiveDue
        reminder.repeatRule = draftRule
        let clock = Calendar.current.dateComponents([.hour, .minute], from: effectiveDue)
        reminder.timeOfDay = (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
        Haptics.success()
        onSave(reminder)
        if !ScreenshotMode.shared.isEnabled {
            Task { _ = await NotificationService.shared.requestAuthorization() }
        }
        dismiss()
    }
}

private extension LifeReminderEngine.QuickPick {
    var title: LocalizedStringKey {
        switch self {
        case .in15Minutes:     return "In 15 min"
        case .inAnHour:        return "In 1 hour"
        case .tonight:         return "Tonight"
        case .tomorrowMorning: return "Tomorrow"
        }
    }

    var icon: String {
        switch self {
        case .in15Minutes:     return "timer"
        case .inAnHour:        return "clock"
        case .tonight:         return "moon"
        case .tomorrowMorning: return "sunrise"
        }
    }
}
