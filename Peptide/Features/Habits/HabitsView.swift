import SwiftUI

/// Full-screen habits list — one HabitRowCard per active habit, with
/// an "Add habit" toolbar action and a per-row context menu to
/// edit/delete. Hosted as the Habits tab root.
struct HabitsView: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(AppState.self) private var appState: AppState?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The day the rows were built for; rolling it over rebuilds them so
    /// "done today" and the heatmap follow midnight.
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var editing: HabitEditTarget?
    /// Memoized per-row payload. Rebuilt only when the habit list or
    /// entry list changes — without this, every body invalidation
    /// (scroll, color-scheme flicker, environment change) re-walks
    /// summary + heatmap + columns for every habit (audit Habits P2).
    @State private var rows: [Row] = []
    @State private var showProgress = false
    @State private var pendingDelete: Habit?
    @State private var lastHabitTap: HabitTapUndo?
    @State private var editingReminder: ReminderEditTarget?
    @State private var pendingReminderDelete: LifeReminder?
    /// The reminder as it was before its last tick, for the Undo toast.
    @State private var lastCompletedReminder: LifeReminder?
    @State private var showingReminderUndo = false
    @State private var reminderUndoID = 0
    /// The one reminder suggestion shown above the rows, if any.
    @State private var suggestion: HabitSuggestion?
    /// The habit as it was before a suggestion was taken, for its Undo toast.
    @State private var habitBeforeSuggestion: Habit?
    @State private var takenSuggestionID: String?
    @State private var showingSuggestionUndo = false
    @State private var suggestionUndoID = 0
    @State private var showingTemplates = false
    /// Habits or Goals, the two pages of this tab.
    @State private var page: Page = .habits
    @State private var editingGoal: GoalEditTarget?
    /// Read when the Goals page opens, not on every redraw: it looks at
    /// today's training and recovery.
    @State private var goalConditions = GoalEngine.Conditions()
    @State private var pendingGoalDelete: PersonalGoal?
    /// The last quick log toward a goal, for its Undo toast.
    @State private var lastGoalLog: PersonalGoalLog?
    @State private var goalLogSummary = ""
    @State private var showingGoalUndo = false
    @State private var goalUndoID = 0

    enum Page: Hashable {
        case habits, goals

        var label: LocalizedStringKey {
            switch self {
            case .habits: return "Habits"
            case .goals:  return "Goals"
            }
        }
    }

    enum GoalEditTarget: Identifiable {
        case new
        /// A new goal filled in from a template.
        case template(PersonalGoal)
        case existing(PersonalGoal)
        var id: String {
            switch self {
            case .new: return "new"
            case .template(let goal): return "template-\(goal.id.uuidString)"
            case .existing(let goal): return goal.id.uuidString
            }
        }
    }

    /// One state for both the "add" sheet and the "edit existing" sheet.
    /// Single source of truth so the same sheet binding works for both.
    enum HabitEditTarget: Identifiable {
        case new
        case existing(Habit)
        /// An existing habit opened at its reminder, from a suggestion.
        case reminder(Habit)
        /// A new habit filled in from a template.
        case template(Habit)
        var id: String {
            switch self {
            case .new: return "new"
            case .existing(let h): return h.id.uuidString
            case .reminder(let h): return "reminder-\(h.id.uuidString)"
            case .template(let h): return "template-\(h.id.uuidString)"
            }
        }
    }

    enum ReminderEditTarget: Identifiable {
        case new
        case existing(LifeReminder)
        var id: String {
            switch self {
            case .new: return "new"
            case .existing(let reminder): return reminder.id.uuidString
            }
        }
    }

    private var reminders: [LifeReminder] { dataStore.openLifeReminders }

    private struct Row: Identifiable {
        let habit: Habit
        let summary: HabitsService.Summary
        let weekly: (count: Int, target: Int)?
        let columns: [[HabitsService.HeatmapStatus?]]
        let heatmapStart: Date?
        /// "Not today" is on offer: due, open, and no skip this week.
        let canSkip: Bool
        /// A skip earlier in the rolling week holds "Not today" back.
        let skipUsed: Bool
        var id: UUID { habit.id }
    }

    private var habits: [Habit] { dataStore.activeHabits }

    /// `rows` filtered to habits that still exist. `rows` is rebuilt
    /// asynchronously via `.task(id:)`, so for one frame after a
    /// delete it can still carry the removed habit's card — rendering
    /// (and accepting taps on) a row whose habit is already gone.
    private var visibleRows: [Row] {
        let liveIDs = Set(habits.map(\.id))
        return rows.filter { liveIDs.contains($0.habit.id) }
    }

    /// Cheap-enough equality token. SwiftUI's `.task(id:)` re-runs the
    /// rebuild only when this tuple changes; comparing two Habit /
    /// HabitEntry arrays is the same cost as one rebuild, so we don't
    /// lose anything by skipping a manual digest.
    private struct ChangeToken: Equatable {
        let habits: [Habit]
        let entries: [HabitEntry]
        let frozenDayKeys: Set<String>
        let pausedDayKeys: Set<String>
        let work: WorkSchedule?
        let pause: RoutinePause?
        let day: Date
    }

    /// The habits list, or its empty state before the first habit.
    @ViewBuilder
    private var habitsPage: some View {
        if habits.isEmpty {
            // Empty state — driven by `habits`, not `rows`, so
            // the first-frame-before-task gap doesn't flash a
            // false "no habits" message.
            emptyState
                .padding(.top, Spacing.lg)
            remindersSection
        } else {
            // Held until the rows land: built from the empty
            // first frame, the ring would go 0 to 1 and replay
            // the completion pulse for a day finished hours ago.
            if !visibleRows.isEmpty {
                habitsSummaryHeader(rows: visibleRows)
            }
            if let suggestion, showsSuggestions {
                HabitSuggestionCard(
                    suggestion: suggestion,
                    onAccept: { accept(suggestion) },
                    onNotNow: { setAside(suggestion, days: HabitSuggestionEngine.notNowDays) },
                    onNever: { setAside(suggestion, days: HabitSuggestionEngine.neverDays) }
                )
                .id(suggestion.id)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .move(edge: .top)),
                    removal: .opacity.combined(with: .scale(scale: 0.96))
                ))
            }
            ForEach(Array(visibleRows.enumerated()), id: \.element.id) { index, row in
                HabitRowCard(
                    habit: row.habit,
                    summary: row.summary,
                    weekly: row.weekly,
                    onToggleToday: {
                        let today = Date()
                        lastHabitTap = HabitTapUndo.record(row.habit, on: today, in: dataStore) {
                            dataStore.toggleHabitEntry(habitId: row.habit.id, on: today)
                        }
                    },
                    onRemoveOne: { removeOne(row.habit) },
                    onTap: {
                        editing = .existing(row.habit)
                    }
                )
                .contextMenu {
                    forgivingActions(row)
                    if row.habit.isCountable && row.summary.todayValue > 0 {
                        Button {
                            removeOne(row.habit)
                        } label: {
                            Label("Remove one", systemImage: "minus.circle")
                        }
                        Button(role: .destructive) {
                            resetCount(row.habit)
                        } label: {
                            Label("Reset count", systemImage: "arrow.counterclockwise")
                        }
                    }
                    Button {
                        editing = .existing(row.habit)
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        pendingDelete = row.habit
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                .staggeredAppear(index: index)
            }
            remindersSection
            // Below the rows: checking a habit off is what this
            // tab is opened for, so nothing sits between the
            // summary and the first check button.
            progressLink
        }
    }

    /// The scrolling page and what reacts to the day and the data; the
    /// chrome (title, toolbar, sheets) is added in `body`, so neither
    /// chain gets too long for the type checker.
    private var pageContent: some View {
        ScrollView {
            LazyVStack(spacing: Spacing.md) {
                pagePicker
                if page == .goals {
                    goalsPage
                } else {
                    habitsPage
                }
            }
            .appAnimation(AppAnimation.springSnappy, value: visibleRows.map(\.id))
            .appAnimation(AppAnimation.springSnappy, value: reminders.map(\.id))
            .appAnimation(AppAnimation.springSmooth, value: suggestion?.id)
            // The first-habit swap from the empty state slides in
            // rather than popping.
            .appAnimation(AppAnimation.springSmooth, value: habits.isEmpty)
            .appAnimation(AppAnimation.springSmooth, value: page)
            .appAnimation(AppAnimation.springSnappy, value: goals.map(\.id))
            .padding(.horizontal, Spacing.screenPadding)
            .padding(.bottom, Spacing.xxxl)
            .readableContentWidth()
        }
            .task(id: ChangeToken(
                habits: habits,
                entries: dataStore.profile.habitEntries,
                frozenDayKeys: dataStore.profile.streakFreezeDays,
                pausedDayKeys: dataStore.pausedDayKeys,
                work: dataStore.profile.workSchedule,
                pause: dataStore.profile.routinePause,
                day: day
            )) {
                rebuildRows()
                refreshSuggestion()
            }
            .task(id: GoalConditionsKey(page: page, day: day, phase: scenePhase, workouts: dataStore.finishedWorkoutHistory().count)) {
                if page == .goals { goalConditions = NowInputReader.goalConditions(dataStore: dataStore) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { day = Calendar.current.startOfDay(for: .now) }
            }
            // Today's goal row and a goal nudge open the Goals page; on
            // appear too, since the tab may mount only now.
            .onChange(of: appState?.pendingGoalsPage ?? false, initial: true) { _, pending in
                guard pending else { return }
                appState?.pendingGoalsPage = false
                page = .goals
            }
            // The notification doesn't promise main-thread delivery.
            .onReceive(
                NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                    .receive(on: DispatchQueue.main)
            ) { _ in
                day = Calendar.current.startOfDay(for: .now)
            }
            .habitTapUndoToast($lastHabitTap)
            .overlay(alignment: .top) { reminderUndoToast }
            .overlay(alignment: .top) { suggestionUndoToast }
            .overlay(alignment: .top) { goalUndoToast }
    }

    /// When the Goals page re-reads today's load and workout: on opening,
    /// a new day, coming back to the app, and a finished workout.
    private struct GoalConditionsKey: Equatable {
        let page: Page
        let day: Date
        let phase: ScenePhase
        let workouts: Int
    }

    var body: some View {
        NavigationStack {
            pageContent
            .pageBackground()
            .navigationTitle("Habits")
            .navigationBarTitleDisplayMode(.large)
            .solidTopScrollEdge()
            .toolbar {
                // Shown with the empty state too: its button only makes
                // habits, and this is the way to a reminder.
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showingTemplates = true
                        } label: {
                            Label("From templates", systemImage: "square.grid.2x2")
                        }
                        Button {
                            editing = .new
                        } label: {
                            Label("New habit", systemImage: "checkmark.circle")
                        }
                        Button {
                            editingReminder = .new
                        } label: {
                            Label("New reminder", systemImage: "bell")
                        }
                        Button {
                            editingGoal = .new
                        } label: {
                            Label("New goal", systemImage: "target")
                        }
                    } label: {
                        // Weight and cap match the profile glyph beside it:
                        // the toolbar doesn't grow past xxxLarge, so neither
                        // does the plus; the large content viewer covers the rest.
                        Image(systemName: "plus")
                            .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                            .foregroundStyle(AppColor.textPrimary)
                    }
                    .accessibilityLabel("Add")
                    .accessibilityShowsLargeContentViewer()
                }
                ToolbarItem(placement: .topBarTrailing) { ProfileToolbarButton() }
            }
            .sheet(isPresented: $showingTemplates) {
                TemplateGallerySheet(work: dataStore.profile.workSchedule, beforeBed: beforeBedTonight)
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .sheet(isPresented: $showProgress) {
                AtlasProgressView()
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .confirmationDialog(
                "Delete this habit?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { habit in
                Button("Delete", role: .destructive) {
                    Haptics.warning()
                    AppAnimation.with(AppAnimation.springSnappy) {
                        dataStore.deleteHabit(id: habit.id)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Removes the habit and its streak from your list. This can't be undone.")
            }
            .confirmationDialog(
                "Delete this reminder?",
                isPresented: Binding(
                    get: { pendingReminderDelete != nil },
                    set: { if !$0 { pendingReminderDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingReminderDelete
            ) { reminder in
                Button("Delete", role: .destructive) {
                    Haptics.warning()
                    AppAnimation.with(AppAnimation.springSnappy) {
                        dataStore.deleteLifeReminder(id: reminder.id)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(
                "Delete this goal?",
                isPresented: Binding(
                    get: { pendingGoalDelete != nil },
                    set: { if !$0 { pendingGoalDelete = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingGoalDelete
            ) { goal in
                Button("Delete", role: .destructive) {
                    Haptics.warning()
                    AppAnimation.with(AppAnimation.springSnappy) {
                        dataStore.deletePersonalGoal(id: goal.id)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Removes the goal and everything you logged toward it. This can't be undone.")
            }
            .sheet(item: $editingGoal) { target in
                Group {
                    switch target {
                    case .new:
                        GoalEditSheet(editing: nil, hasWork: hasWork) { goal in
                            dataStore.addPersonalGoal(goal)
                        }
                    case .template(let template):
                        GoalEditSheet(editing: nil, template: template, hasWork: hasWork) { goal in
                            dataStore.addPersonalGoal(goal)
                        }
                    case .existing(let goal):
                        GoalEditSheet(editing: goal, hasWork: hasWork) { updated in
                            dataStore.updatePersonalGoal(updated)
                        } onDelete: { id in
                            dataStore.deletePersonalGoal(id: id)
                        }
                    }
                }
                .liquidGlassPresentation()
            }
            .sheet(item: $editingReminder) { target in
                Group {
                    switch target {
                    case .new:
                        LifeReminderEditSheet(editing: nil, beforeBed: beforeBedTonight) { reminder in
                            dataStore.addLifeReminder(reminder)
                        }
                    case .existing(let reminder):
                        LifeReminderEditSheet(editing: reminder, beforeBed: beforeBedTonight) { updated in
                            dataStore.updateLifeReminder(updated)
                        } onDelete: { id in
                            dataStore.deleteLifeReminder(id: id)
                        }
                    }
                }
                .liquidGlassPresentation()
            }
            .sheet(item: $editing) { target in
                Group {
                    switch target {
                    case .new:
                        HabitEditSheet(editing: nil, work: dataStore.profile.workSchedule) { habit in
                            dataStore.addHabit(habit)
                        } onDelete: { _ in }
                    case .existing(let habit):
                        HabitEditSheet(editing: habit, history: history(for: habit), work: dataStore.profile.workSchedule) { updated in
                            dataStore.updateHabit(updated)
                        } onDelete: { id in
                            dataStore.deleteHabit(id: id)
                        }
                    case .template(let habit):
                        HabitEditSheet(editing: nil, draft: habit, work: dataStore.profile.workSchedule) { saved in
                            dataStore.addHabit(saved)
                            askForAlerts()
                        }
                    case .reminder(let habit):
                        HabitEditSheet(
                            editing: habit, history: history(for: habit), work: dataStore.profile.workSchedule,
                            focusesReminder: true
                        ) { updated in
                            dataStore.updateHabit(updated)
                        } onDelete: { id in
                            dataStore.deleteHabit(id: id)
                        }
                    }
                }
                .liquidGlassPresentation()
            }
        }
    }

    // MARK: - Goals

    private var goals: [PersonalGoal] { dataStore.personalGoals }

    private var hasWork: Bool { dataStore.profile.workSchedule?.isEnabled == true }

    private var pagePicker: some View {
        GlassSegmentedControl(options: [Page.habits, Page.goals], selected: $page, label: { $0.label })
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var goalsPage: some View {
        GoalsSection(
            goals: goals,
            logs: dataStore.profile.personalGoalLogs,
            work: dataStore.profile.workSchedule,
            conditions: goalConditions,
            onNew: { editingGoal = .new },
            onTemplate: { editingGoal = .template($0.makeGoal()) },
            onEdit: { editingGoal = .existing($0) },
            onLog: { logGoal($0) },
            onTogglePause: { goal in
                var updated = goal
                updated.isPaused.toggle()
                Haptics.selection()
                AppAnimation.with(AppAnimation.springSnappy) { dataStore.updatePersonalGoal(updated) }
            },
            onDelete: { pendingGoalDelete = $0 }
        )
    }

    /// Adds one step of work and offers to take it back.
    private func logGoal(_ goal: PersonalGoal) {
        guard let log = dataStore.logPersonalGoal(id: goal.id, amount: goal.step) else { return }
        Haptics.success()
        lastGoalLog = log
        goalLogSummary = "\(GoalFormat.amount(goal, goal.step)) · \(goal.title)"
        goalUndoID += 1
        showingGoalUndo = true
    }

    /// "Logged: 15 min · Spanish · Undo", which removes that entry.
    private var goalUndoToast: some View {
        SyncToast(
            isShowing: $showingGoalUndo,
            message: LocalizedStringResource("Logged: \(goalLogSummary)"),
            autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
            action: .init(label: "Undo") {
                guard let log = lastGoalLog else { return }
                Haptics.impact(.light)
                AppAnimation.with(AppAnimation.springSnappy) {
                    dataStore.removePersonalGoalLog(id: log.id)
                }
                lastGoalLog = nil
            },
            presentationID: goalUndoID
        )
        .padding(.top, Spacing.sm)
    }

    /// Tonight's "Before bed" for a reminder, when Work & sleep knows the bedtime.
    private var beforeBedTonight: Date? {
        let calendar = Calendar.current
        return HabitAnchorEngine.beforeBedTonight(
            work: dataStore.profile.workSchedule, now: Date(), calendar: calendar,
            close: { EveningClose.closed(on: $0, calendar: calendar) }
        )
    }

    /// The 2-minute version and "Not today" for a habit still open today,
    /// or the way back from a day let go.
    @ViewBuilder
    private func forgivingActions(_ row: Row) -> some View {
        if row.summary.isSkippedToday {
            Button {
                Haptics.impact(.light)
                AppAnimation.with(AppAnimation.springSnappy) {
                    dataStore.setHabitEntry(habitId: row.habit.id, date: Date(), value: 0)
                }
            } label: {
                Label("Undo Not today", systemImage: "arrow.uturn.backward")
            }
        } else if !row.summary.isCompletedToday && row.summary.isDueToday {
            // The completion haptic comes from DataStore's celebration.
            Button {
                AppAnimation.with(AppAnimation.springSnappy) {
                    dataStore.completeHabit(habitId: row.habit.id, on: Date(), short: true)
                }
            } label: {
                Label("2-minute version", systemImage: "timer")
            }
            if row.canSkip {
                Button {
                    skipToday(row.habit)
                } label: {
                    Label("Not today", systemImage: "moon.zzz")
                }
            } else if row.skipUsed {
                Button {} label: {
                    Label("Already used this week", systemImage: "moon.zzz")
                }
                .disabled(true)
            }
        }
    }

    /// Lets the habit go for today without breaking its streak, with an
    /// Undo toast.
    private func skipToday(_ habit: Habit) {
        Haptics.selection()
        AppAnimation.with(AppAnimation.springSnappy) {
            lastHabitTap = HabitTapUndo.recordSkip(habit, on: Date(), in: dataStore)
        }
    }

    /// Takes one off today's count, with the same Undo toast as a tap.
    private func removeOne(_ habit: Habit) {
        let today = Date()
        lastHabitTap = HabitTapUndo.record(habit, on: today, in: dataStore) {
            dataStore.removeOneHabitCount(habitId: habit.id, on: today)
        }
    }

    /// Clears today's count in one step, as the same habit's chip on
    /// Today does, with the same Undo toast.
    private func resetCount(_ habit: Habit) {
        let today = Date()
        lastHabitTap = HabitTapUndo.record(habit, on: today, in: dataStore) {
            dataStore.setHabitEntry(habitId: habit.id, date: today, value: 0)
        }
    }

    /// The editor shows the habit's half-year heatmap and stats; the
    /// list rows stay a checklist.
    private func history(for habit: Habit) -> HabitEditSheet.History? {
        rows.first { $0.id == habit.id }.map {
            HabitEditSheet.History(summary: $0.summary, columns: $0.columns, start: $0.heatmapStart)
        }
    }

    private func rebuildRows() {
        let entries = dataStore.profile.habitEntries
        let next = habits.map { habit in
            let summary = HabitsService.summary(
                for: habit, entries: entries, frozenDayKeys: dataStore.profile.streakFreezeDays,
                pausedDayKeys: dataStore.pausedDayKeys
            )
            let weekly = HabitsService.weeklyProgress(for: habit, entries: entries)
            let days = HabitsService.heatmap(
                for: habit, entries: entries, frozenDayKeys: dataStore.profile.streakFreezeDays,
                pausedDayKeys: dataStore.pausedDayKeys, dayCount: 182
            )
            let columns = HabitsService.heatmapColumns(from: days)
            return Row(
                habit: habit, summary: summary, weekly: weekly, columns: columns, heatmapStart: days.first?.date,
                canSkip: HabitSkipEngine.canSkip(habit, entries: entries, on: day),
                skipUsed: HabitSkipEngine.skippedInWindow(habit, entries: entries, endingOn: day)
            )
        }
        // Rows land a transaction after the toggle that changed them, so the
        // stats only roll and the heatmap only fades if this one animates.
        AppAnimation.with(AppAnimation.springSnappy) { rows = next }
    }

    /// At-a-glance header for the tab root: today's completion ring, best
    /// active streak. Reuses the per-habit summaries already built into
    /// `rows` (no extra walk). The Atlas Score level lives in Progress —
    /// on a checklist it was one more number to read.
    private func habitsSummaryHeader(rows: [Row]) -> some View {
        let due = rows.filter { $0.summary.isDueToday }.count
        let done = rows.filter { $0.summary.isDueToday && $0.summary.isCompletedToday }.count
        // Weekly habits count weeks; the header's figure is days, with the
        // best week streak standing in when no day streak runs.
        let best = rows.filter { !$0.habit.schedule.countsStreakInWeeks }.map(\.summary.currentStreak).max() ?? 0
        let bestWeeks = rows.filter { $0.habit.schedule.countsStreakInWeeks }.map(\.summary.currentStreak).max() ?? 0
        let progress = due > 0 ? min(1, Double(done) / Double(due)) : 0

        return HStack(spacing: Spacing.lg) {
            MetricRing(
                progress: progress,
                diameter: 64,
                strokeWidth: 7,
                gradient: [AppColor.accentDark, AppColor.accentPrimary, AppColor.accentLight],
                appearAnimated: true,
                celebrateAtCompletion: true,
                raised: true
            ) {
                if due > 0 {
                    VStack(spacing: 0) {
                        Text("\(done)/\(due)")
                            .font(AppFont.scaled(16, weight: .semibold))
                            .foregroundStyle(AppColor.textPrimary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text("done")
                            .font(AppFont.badgeSmall)
                            .foregroundStyle(AppColor.textTertiary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                } else {
                    Image(systemName: "leaf.fill")
                        .font(AppFont.scaled(16, weight: .semibold))
                        .foregroundStyle(AppColor.accentLight)
                }
            }

            VStack(alignment: .leading, spacing: Spacing.xs) {
                if best > 0 {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: "flame.fill")
                            .font(AppFont.scaled(13, weight: .semibold))
                            .foregroundStyle(AppColor.streak)
                        Text("\(best) day streak")
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                    }
                } else if bestWeeks > 0 {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: "flame.fill")
                            .font(AppFont.scaled(13, weight: .semibold))
                            .foregroundStyle(AppColor.streak)
                        Text("\(bestWeeks) week streak")
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                    }
                } else {
                    Text("Build your streak")
                        .font(AppFont.headline)
                        .foregroundStyle(AppColor.textPrimary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(summaryAccessibilityLabel(done: done, due: due, best: best, bestWeeks: bestWeeks))
    }

    private func summaryAccessibilityLabel(done: Int, due: Int, best: Int, bestWeeks: Int) -> Text {
        let today = due > 0
            ? Text("\(done) of ^[\(due) habit](inflect: true) done today")
            : Text("No habits due today")
        let streak = best > 0
            ? Text(", ^[\(best) day](inflect: true) streak")
            : bestWeeks > 0 ? Text(", ^[\(bestWeeks) week](inflect: true) streak") : Text(verbatim: "")
        return today + streak
    }

    // MARK: - Suggestions

    /// Screenshot runs show a suggestion only with the habits fixture, so
    /// the other captures keep their usual Habits tab.
    private var showsSuggestions: Bool {
        guard ScreenshotMode.shared.isEnabled else { return true }
        #if DEBUG
        return HabitsFixture.isRequested
        #else
        return false
        #endif
    }

    private func refreshSuggestion() {
        let calendar = Calendar.current
        let next = HabitSuggestionEngine.suggestions(
            habits: habits,
            entries: dataStore.profile.habitEntries,
            now: Date(),
            calendar: calendar,
            work: dataStore.profile.workSchedule,
            pause: dataStore.profile.routinePause,
            dismissed: HabitSuggestionDismissals.load(),
            close: { EveningClose.closed(on: $0, calendar: calendar) }
        ).first
        guard next != suggestion else { return }
        AppAnimation.with(AppAnimation.springSmooth) { suggestion = next }
    }

    /// Yes: the reminder is set, or, for a habit with no time to read,
    /// the editor opens at its reminder so the user picks one. The system
    /// asks about notifications only now, after the user said yes.
    private func accept(_ taken: HabitSuggestion) {
        guard let updated = taken.applied(now: Date()) else {
            Haptics.selection()
            editing = .reminder(taken.habit)
            return
        }
        Haptics.success()
        habitBeforeSuggestion = taken.habit
        takenSuggestionID = taken.id
        AppAnimation.with(AppAnimation.springSmooth) {
            suggestion = nil
            dataStore.updateHabit(updated)
        }
        suggestionUndoID += 1
        showingSuggestionUndo = true
        // The first Yes may be what grants notifications; plan again once
        // it does, or the new reminder waits for the next launch.
        if !ScreenshotMode.shared.isEnabled {
            Task {
                if await NotificationService.shared.requestAuthorization() {
                    await dataStore.rescheduleHabitReminders()
                }
            }
        }
    }

    /// Not now or Don't ask again: hidden for `days`, and the next
    /// suggestion, if any, takes its place.
    private func setAside(_ dismissed: HabitSuggestion, days: Int) {
        Haptics.selection()
        HabitSuggestionDismissals.dismiss(dismissed.id, days: days)
        refreshSuggestion()
    }

    /// "Reminder on: Stretch · Undo", which puts the habit back as it was.
    private var suggestionUndoToast: some View {
        SyncToast(
            isShowing: $showingSuggestionUndo,
            message: LocalizedStringResource("Reminder on: \(habitBeforeSuggestion?.name ?? "")"),
            autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
            action: .init(label: "Undo") {
                guard let previous = habitBeforeSuggestion else { return }
                // Undone, the same offer would come straight back.
                if let takenSuggestionID {
                    HabitSuggestionDismissals.dismiss(takenSuggestionID, days: HabitSuggestionEngine.notNowDays)
                }
                Haptics.impact(.light)
                AppAnimation.with(AppAnimation.springSnappy) {
                    dataStore.updateHabit(previous)
                }
                habitBeforeSuggestion = nil
            },
            presentationID: suggestionUndoID
        )
        .padding(.top, Spacing.sm)
    }

    // MARK: - Reminders

    /// The user's own reminders under their habits, soonest first. Hidden
    /// until there is one, so the tab stays a habit list for everyone else.
    @ViewBuilder
    private var remindersSection: some View {
        if !reminders.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text("Reminders")
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, Spacing.sm)
                // Re-read each minute so "Today" turns "Overdue" without a tap.
                TimelineView(.everyMinute) { context in
                    VStack(spacing: Spacing.md) {
                        ForEach(reminders) { reminder in
                            reminderRow(reminder, now: context.date)
                        }
                    }
                }
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private func reminderRow(_ reminder: LifeReminder, now: Date) -> some View {
        LifeReminderRow(
            reminder: reminder,
            now: now,
            onComplete: { complete(reminder) },
            onTap: { editingReminder = .existing(reminder) }
        )
        .contextMenu {
            Button {
                editingReminder = .existing(reminder)
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            Button(role: .destructive) {
                pendingReminderDelete = reminder
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .transition(.asymmetric(
            insertion: .opacity.combined(with: .move(edge: .top)),
            removal: .opacity.combined(with: .scale(scale: 0.96))
        ))
    }

    private func complete(_ reminder: LifeReminder) {
        Haptics.success()
        guard let previous = dataStore.completeLifeReminder(id: reminder.id) else { return }
        lastCompletedReminder = previous
        reminderUndoID += 1
        showingReminderUndo = true
    }

    /// "Done: Pay bills · Undo", which puts the reminder back as it was.
    private var reminderUndoToast: some View {
        SyncToast(
            isShowing: $showingReminderUndo,
            message: LocalizedStringResource("Done: \(lastCompletedReminder?.title ?? "")"),
            autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
            action: .init(label: "Undo") {
                guard let previous = lastCompletedReminder else { return }
                Haptics.impact(.light)
                AppAnimation.with(AppAnimation.springSnappy) {
                    dataStore.updateLifeReminder(previous)
                }
                lastCompletedReminder = nil
            },
            presentationID: reminderUndoID
        )
        .padding(.top, Spacing.sm)
    }

    private var progressLink: some View {
        GlassEntryRow(
            icon: "chart.line.uptrend.xyaxis",
            title: "Progress",
            subtitle: Text("Streaks, consistency and your Winday Score"),
            action: { showProgress = true }
        )
        .accessibilityHint("Opens your progress")
    }

    private var emptyState: some View {
        VStack(spacing: Spacing.xl) {
            EmptyStateView(
                icon: "checkmark.seal.fill",
                title: "No habits yet",
                message: "Start small — pick one below or make your own.",
                action: .init(title: "Create your first habit", icon: "plus") {
                    editing = .new
                },
                // Short enough to wrap cleanly at AX5 in English and Swedish.
                capsTextSize: false
            )

            HabitTemplateList(onPick: addTemplate) {
                showingTemplates = true
            }
        }
    }

    /// One without a reminder is added at once; one with a reminder opens
    /// the editor so the user sees it before it is on.
    private func addTemplate(_ template: HabitCatalogTemplate) {
        guard let habit = template.makeHabit() else { return }
        if template.opensEditor {
            Haptics.selection()
            editing = .template(habit)
        } else {
            Haptics.success()
            dataStore.addHabit(habit)
        }
    }

    /// A template's reminder is saved by the user, so the system may ask
    /// now, and the plan is made again once it is allowed.
    private func askForAlerts() {
        guard !ScreenshotMode.shared.isEnabled else { return }
        Task {
            if await NotificationService.shared.requestAuthorization() {
                await dataStore.rescheduleHabitReminders()
            }
        }
    }
}
