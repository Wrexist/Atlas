import SwiftUI

/// Create / edit a `PersonalGoal` on one page: what, how much, how it is
/// done, when it fits, and how often Winday may nudge. A new goal opens
/// with the title focused and sensible numbers already chosen, so a few
/// words and one tap on Add is a whole goal; everything below is for the
/// user who wants to tune it.
struct GoalEditSheet: View {
    let editing: PersonalGoal?
    /// Whether a work schedule is on, which is what "Not on workdays" needs.
    let hasWork: Bool
    let onSave: (PersonalGoal) -> Void
    let onDelete: ((UUID) -> Void)?
    /// A new goal filled in from a template: its title is already there
    /// and the keyboard stays down.
    let isPrefilled: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var draft: PersonalGoal
    /// In @State so a parent re-render can't rebuild the baseline.
    @State private var initial: PersonalGoal
    @State private var showingIcons = false
    @State private var showingDeleteConfirm = false

    @FocusState private var titleFocused: Bool

    static let sessionChoices = [10, 15, 20, 30, 45, 60, 90]
    static let amountSteps = [1, 5, 10, 25, 50, 100]
    private static let minuteStep = 15

    /// `template` fills in a new goal; it is saved as a new one with its own id.
    init(
        editing: PersonalGoal?,
        template: PersonalGoal? = nil,
        hasWork: Bool,
        onSave: @escaping (PersonalGoal) -> Void,
        onDelete: ((UUID) -> Void)? = nil
    ) {
        self.editing = editing
        self.hasWork = hasWork
        self.isPrefilled = editing == nil && template != nil
        self.onSave = onSave
        self.onDelete = onDelete
        let start = editing ?? template ?? PersonalGoal(title: "")
        _draft = State(initialValue: start)
        _initial = State(initialValue: start)
    }

    private var hasChanges: Bool { draft != initial }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    titleSection
                        .staggeredAppear(index: 0)
                    targetSection
                        .staggeredAppear(index: 1)
                    sittingSection
                        .staggeredAppear(index: 2)
                    whenSection
                        .staggeredAppear(index: 3)
                    nudgeSection
                        .staggeredAppear(index: 4)
                    if editing != nil {
                        pauseSection
                    }
                    if editing != nil, onDelete != nil {
                        deleteButton
                    }
                }
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.xl)
                .readableContentWidth()
            }
            // The segmented controls and chips stop scaling at xxxLarge, so the
            // text around them does too, or the hierarchy flips.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .background(AppColor.background.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .pinnedFooter {
                PrimaryCTAButton(title: editing == nil ? "Add goal" : "Save changes", icon: editing == nil ? "plus" : nil) {
                    commit()
                }
                .disabled(!canSave)
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.top, Spacing.xl)
                .padding(.bottom, Spacing.sm)
            }
            .navigationTitle(editing == nil ? "New goal" : "Edit goal")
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
            .onChange(of: draft.measure) { _, measure in
                applyDefaults(for: measure)
            }
        }
    }

    // MARK: - Title and icon

    private var titleSection: some View {
        VStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                iconButton
                GlassTextField(placeholder: "What do you want to work on?", text: $draft.title, icon: nil, focus: $titleFocused)
                    .submitLabel(.done)
            }
            if showingIcons {
                settingCard { iconGrid }
                    .transition(Self.reveal)
            }
            GlassTextField(
                placeholder: "Why it matters (optional)",
                text: $draft.why,
                icon: nil,
                characterLimit: 120,
                countShownAfter: 90
            )
            .submitLabel(.done)
        }
        .appAnimation(AppAnimation.springSnappy, value: showingIcons)
    }

    private var iconButton: some View {
        Button {
            Haptics.selection()
            titleFocused = false
            AppAnimation.with(AppAnimation.springSnappy) { showingIcons.toggle() }
        } label: {
            Image(systemName: draft.iconSymbol)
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
        .accessibilityValue(Text(HabitIconCatalog.accessibilityName(for: draft.iconSymbol)))
        .accessibilityHint("Shows the icon choices")
    }

    private var iconGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40, maximum: 48), spacing: Spacing.sm)], spacing: Spacing.sm) {
            ForEach(HabitIconCatalog.all, id: \.self) { symbol in
                let isSelected = draft.iconSymbol == symbol
                Button {
                    Haptics.selection()
                    AppAnimation.with(AppAnimation.springSnappy) { draft.iconSymbol = symbol }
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

    // MARK: - Target

    private var targetSection: some View {
        section("Target") {
            GlassSegmentedControl(options: GoalMeasure.allCases, selected: $draft.measure, label: { $0.label })
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            if draft.measure == .amount {
                GlassTextField(placeholder: "Unit, like pages or km", text: $draft.unit, icon: nil, characterLimit: 16)
                    .submitLabel(.done)
                    .transition(Self.reveal)
            }
            settingCard {
                VStack(spacing: Spacing.md) {
                    counter
                    Text(verbatim: targetCaption)
                        .font(AppFont.footnote)
                        .foregroundStyle(AppColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .contentTransition(.numericText())
                        .appAnimation(AppAnimation.springSnappy, value: draft.target)
                }
            }
            GlassSegmentedControl(options: GoalCadence.allCases, selected: $draft.cadence, label: { $0.label })
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            if draft.cadence == .total {
                settingCard { deadlineRow }
                    .transition(Self.reveal)
            }
        }
        .appAnimation(AppAnimation.springSnappy, value: draft.measure)
        .appAnimation(AppAnimation.springSnappy, value: draft.cadence)
    }

    private var counter: some View {
        HStack(spacing: Spacing.lg) {
            GlassIconButton(icon: "minus", accessibilityLabel: "Decrease") { stepTarget(-1) }
                .disabled(draft.target <= PersonalGoal.minimumTarget)
            Text(verbatim: "\(draft.target)")
                .font(AppFont.scaled(34, weight: .bold, design: .rounded, relativeTo: .largeTitle))
                .foregroundStyle(AppColor.accentInkOnWash)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(draft.target)))
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Target")
                .accessibilityValue(Text(verbatim: GoalFormat.amount(draft, draft.target)))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: stepTarget(1)
                    case .decrement: stepTarget(-1)
                    @unknown default: break
                    }
                }
            GlassIconButton(icon: "plus", accessibilityLabel: "Increase") { stepTarget(1) }
                .disabled(draft.target >= PersonalGoal.maximumTarget)
        }
    }

    private var targetCaption: String {
        let amount = GoalFormat.amount(draft, draft.target)
        switch draft.cadence {
        case .daily:   return String(localized: "\(amount) a day")
        case .weekly:  return String(localized: "\(amount) a week")
        case .monthly: return String(localized: "\(amount) a month")
        case .total:   return String(localized: "\(amount) in total")
        }
    }

    private var deadlineRow: some View {
        VStack(spacing: Spacing.md) {
            Toggle(isOn: deadlineOn) {
                Text("Deadline")
                    .font(AppFont.body)
                    .foregroundStyle(AppColor.textPrimary)
            }
            .tint(AppColor.accentPrimary)
            if draft.deadline != nil {
                DatePicker("Deadline", selection: deadlineDate, in: Date()..., displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .tint(AppColor.accentPrimary)
                    .transition(Self.reveal)
            }
        }
    }

    private var deadlineOn: Binding<Bool> {
        Binding(
            get: { draft.deadline != nil },
            set: { on in
                AppAnimation.with(AppAnimation.springSnappy) {
                    draft.deadline = on ? Calendar.current.date(byAdding: .month, value: 1, to: Date()) : nil
                }
            }
        )
    }

    private var deadlineDate: Binding<Date> {
        Binding(get: { draft.deadline ?? Date() }, set: { draft.deadline = $0 })
    }

    // MARK: - Each sitting

    private var sittingSection: some View {
        section("Each time") {
            if draft.measure == .amount {
                chipGrid(
                    Self.amountSteps, selected: draft.step,
                    label: { "+\(GoalFormat.amount(draft, $0))" }
                ) { draft.step = $0 }
            }
            Text("How long a sitting takes")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            chipGrid(
                Self.sessionChoices, selected: draft.sessionMinutes,
                label: { GoalFormat.minutes($0) }
            ) { minutes in
                draft.sessionMinutes = minutes
                if draft.measure == .minutes { draft.step = minutes }
            }
        }
    }

    // MARK: - When

    private var whenSection: some View {
        section("When it fits") {
            chipGrid(
                GoalTimeOfDay.allCases, selected: draft.timeOfDay,
                label: { $0.title }
            ) { draft.timeOfDay = $0 }
            settingCard { weekdayPicker }
            if hasWork {
                settingCard {
                    Toggle(isOn: $draft.skipsWorkdays) {
                        Text("Not on workdays")
                            .font(AppFont.body)
                            .foregroundStyle(AppColor.textPrimary)
                    }
                    .tint(AppColor.accentPrimary)
                }
            }
        }
    }

    private var weekdayPicker: some View {
        VStack(spacing: Spacing.sm) {
            HStack(spacing: Spacing.xs) {
                ForEach(HabitWeekday.allCases.sorted(by: { $0.calendarOrder < $1.calendarOrder }), id: \.self) { day in
                    dayPill(day)
                }
            }
            Group {
                if draft.days.isEmpty {
                    Text("Any day")
                } else {
                    Text("Only on the days you picked")
                }
            }
            .font(AppFont.footnote)
            .foregroundStyle(AppColor.textSecondary)
            .multilineTextAlignment(.center)
        }
    }

    private func dayPill(_ day: HabitWeekday) -> some View {
        let isSelected = draft.days.contains(day)
        return Button {
            Haptics.selection()
            AppAnimation.with(AppAnimation.springSnappy) {
                if isSelected {
                    draft.days.removeAll { $0 == day }
                } else {
                    draft.days.append(day)
                }
            }
        } label: {
            Text(verbatim: day.shortName)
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
        .accessibilityLabel(day.fullName)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    // MARK: - Nudges

    private var nudgeSection: some View {
        section("Nudges") {
            GlassSegmentedControl(options: GoalNudgeLevel.allCases, selected: $draft.nudges, label: { $0.label })
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            Text(draft.nudges.caption)
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
                .appAnimation(AppAnimation.springSnappy, value: draft.nudges)
            Text("Priority")
                .font(AppFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Spacing.sm)
                .accessibilityAddTraits(.isHeader)
            GlassSegmentedControl(options: GoalPriority.allCases, selected: $draft.priority, label: { $0.label })
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            Text("Goals with higher priority are offered first when you have time.")
                .font(AppFont.footnote)
                .foregroundStyle(AppColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Pause and delete

    private var pauseSection: some View {
        settingCard {
            Toggle(isOn: $draft.isPaused) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Pause this goal")
                        .font(AppFont.body)
                        .foregroundStyle(AppColor.textPrimary)
                    Text("No nudges while it is paused. Your progress stays.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textTertiary)
                }
            }
            .tint(AppColor.accentPrimary)
        }
    }

    private var deleteButton: some View {
        GlassButton(title: "Delete goal", icon: "trash", style: .destructive, isFullWidth: true) {
            showingDeleteConfirm = true
        }
        .confirmationDialog(
            "Delete this goal?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let editing { onDelete?(editing.id) }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes the goal and everything you logged toward it. This can't be undone.")
        }
    }

    // MARK: - Choices

    /// A row of choices, three or four across, one a row at accessibility
    /// sizes.
    private func chipGrid<Value: Hashable>(
        _ values: [Value],
        selected: Value,
        label: @escaping (Value) -> String,
        pick: @escaping (Value) -> Void
    ) -> some View {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : (values.count == 4 ? 4 : 3)
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.xs), count: count),
            spacing: Spacing.xs
        ) {
            ForEach(values, id: \.self) { value in
                chip(label(value), isSelected: value == selected) { pick(value) }
            }
        }
    }

    private func chip(_ label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            titleFocused = false
            AppAnimation.with(AppAnimation.springSnappy, action)
        } label: {
            Text(verbatim: label)
                .font(AppFont.scaled(13, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isSelected ? AppColor.accentInkOnWash : AppColor.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Spacing.sm)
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
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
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

    // MARK: - Editing

    private var targetStep: Int {
        switch draft.measure {
        case .minutes:  return Self.minuteStep
        case .sessions: return 1
        case .amount:   return max(1, draft.step)
        }
    }

    private func stepTarget(_ direction: Int) {
        Haptics.selection()
        let next = draft.target + direction * targetStep
        AppAnimation.with(AppAnimation.springSnappy) {
            draft.target = min(PersonalGoal.maximumTarget, max(PersonalGoal.minimumTarget, next))
        }
    }

    /// Switching what is counted changes what the numbers mean, so they
    /// start over at ordinary values for it.
    private func applyDefaults(for measure: GoalMeasure) {
        switch measure {
        case .minutes:
            draft.target = 90
            draft.step = draft.sessionMinutes
        case .sessions:
            draft.target = 3
            draft.step = 1
        case .amount:
            draft.target = 100
            draft.step = 10
        }
    }

    private func commit() {
        var goal = draft
        goal.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.title.isEmpty else { return }
        goal.why = draft.why.trimmingCharacters(in: .whitespacesAndNewlines)
        goal.unit = draft.unit.trimmingCharacters(in: .whitespacesAndNewlines)
        if goal.cadence != .total { goal.deadline = nil }
        Haptics.success()
        onSave(goal)
        if goal.nudges != .off, !ScreenshotMode.shared.isEnabled {
            Task { _ = await NotificationService.shared.requestAuthorization() }
        }
        dismiss()
    }
}

// MARK: - Labels

private extension GoalMeasure {
    var label: LocalizedStringKey {
        switch self {
        case .minutes:  return "Time"
        case .sessions: return "Sessions"
        case .amount:   return "Amount"
        }
    }
}

private extension GoalCadence {
    var label: LocalizedStringKey {
        switch self {
        case .daily:   return "Daily"
        case .weekly:  return "Weekly"
        case .monthly: return "Monthly"
        case .total:   return "In total"
        }
    }
}

private extension GoalTimeOfDay {
    var title: String {
        switch self {
        case .any:       return String(localized: "Any time")
        case .morning:   return String(localized: "Morning")
        case .afternoon: return String(localized: "Afternoon")
        case .evening:   return String(localized: "Evening")
        }
    }
}

private extension GoalNudgeLevel {
    var label: LocalizedStringKey {
        switch self {
        case .off:    return "Off"
        case .rarely: return "Rarely"
        case .normal: return "Normal"
        case .often:  return "Often"
        }
    }

    var caption: LocalizedStringKey {
        switch self {
        case .off:    return "No nudges. You log progress yourself."
        case .rarely: return "Now and then, when the goal is behind."
        case .normal: return "Once a day when you have free time."
        case .often:  return "Up to twice a day when you have free time."
        }
    }
}

private extension GoalPriority {
    var label: LocalizedStringKey {
        switch self {
        case .low:    return "Low"
        case .normal: return "Normal"
        case .high:   return "High"
        }
    }
}
