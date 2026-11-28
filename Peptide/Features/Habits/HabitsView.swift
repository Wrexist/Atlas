import SwiftUI

/// Full-screen habits list — one HabitRowCard per active habit, with
/// an "Add habit" toolbar action and a per-row context menu to
/// edit/delete. Hosted as the Habits tab root.
struct HabitsView: View {
    @Environment(DataStore.self) private var dataStore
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
    /// Day key of the day the freeze prompt was waved off, so "Not now"
    /// holds until tomorrow instead of the prompt riding the top all day.
    @AppStorage("habitFreezeBannerDismissedDay") private var dismissedFreezeBannerDay = ""

    /// One state for both the "add" sheet and the "edit existing" sheet.
    /// Single source of truth so the same sheet binding works for both.
    enum HabitEditTarget: Identifiable {
        case new
        case existing(Habit)
        var id: String {
            switch self {
            case .new: return "new"
            case .existing(let h): return h.id.uuidString
            }
        }
    }

    private struct Row: Identifiable {
        let habit: Habit
        let summary: HabitsService.Summary
        let weekly: (count: Int, target: Int)?
        let columns: [[HabitsService.HeatmapStatus?]]
        let heatmapStart: Date?
        var id: UUID { habit.id }
    }

    private var habits: [Habit] { dataStore.activeHabits }

    private var showsFreezeBanner: Bool {
        !dataStore.habitsWithStreakAtRisk.isEmpty && dismissedFreezeBannerDay != StreakFreezeService.dayKey(for: day)
    }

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
        let day: Date
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: Spacing.md) {
                    if habits.isEmpty {
                        // Empty state — driven by `habits`, not `rows`, so
                        // the first-frame-before-task gap doesn't flash a
                        // false "no habits" message.
                        emptyState
                            .padding(.top, Spacing.lg)
                    } else {
                        if showsFreezeBanner {
                            streakAtRiskBanner(dataStore.habitsWithStreakAtRisk)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                        // Held until the rows land: built from the empty
                        // first frame, the ring would go 0 to 1 and replay
                        // the completion pulse for a day finished hours ago.
                        if !visibleRows.isEmpty {
                            habitsSummaryHeader(rows: visibleRows)
                        }
                        ForEach(Array(visibleRows.enumerated()), id: \.element.id) { index, row in
                            HabitRowCard(
                                habit: row.habit,
                                summary: row.summary,
                                weekly: row.weekly,
                                onToggleToday: {
                                    dataStore.toggleHabitEntry(habitId: row.habit.id)
                                },
                                onRemoveOne: {
                                    dataStore.removeOneHabitCount(habitId: row.habit.id)
                                },
                                onTap: {
                                    editing = .existing(row.habit)
                                }
                            )
                            .contextMenu {
                                if row.habit.isCountable && row.summary.todayValue > 0 {
                                    Button {
                                        dataStore.removeOneHabitCount(habitId: row.habit.id)
                                    } label: {
                                        Label("Remove one", systemImage: "minus.circle")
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
                        // Below the rows: checking a habit off is what this
                        // tab is opened for, so nothing sits between the
                        // summary and the first check button.
                        progressLink
                    }
                }
                .appAnimation(AppAnimation.springSnappy, value: visibleRows.map(\.id))
                // The freeze banner and the first-habit swap from the
                // empty state slide in rather than popping.
                .appAnimation(AppAnimation.toast, value: showsFreezeBanner)
                .appAnimation(AppAnimation.springSmooth, value: habits.isEmpty)
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.bottom, Spacing.xxxl)
                .readableContentWidth()
            }
            .task(id: ChangeToken(
                habits: habits,
                entries: dataStore.profile.habitEntries,
                frozenDayKeys: dataStore.profile.streakFreezeDays,
                day: day
            )) {
                rebuildRows()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { day = Calendar.current.startOfDay(for: .now) }
            }
            // The notification doesn't promise main-thread delivery.
            .onReceive(
                NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                    .receive(on: DispatchQueue.main)
            ) { _ in
                day = Calendar.current.startOfDay(for: .now)
            }
            .pageBackground()
            .navigationTitle("Habits")
            .navigationBarTitleDisplayMode(.large)
            .solidTopScrollEdge()
            .toolbar {
                // The empty state carries its own create button; a second
                // "+" above it would be two doors to one room.
                if !habits.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            editing = .new
                        } label: {
                            // Weight and cap match the profile glyph beside it:
                            // the toolbar doesn't grow past xxxLarge, so neither
                            // does the plus; the large content viewer covers the rest.
                            Image(systemName: "plus")
                                .font(AppFont.scaled(16, weight: .semibold, in: min(dynamicTypeSize, .xxxLarge)))
                                .foregroundStyle(AppColor.textPrimary)
                        }
                        .accessibilityLabel("Add habit")
                        .accessibilityShowsLargeContentViewer()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { ProfileToolbarButton() }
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
            .sheet(item: $editing) { target in
                Group {
                    switch target {
                    case .new:
                        HabitEditSheet(editing: nil) { habit in
                            dataStore.addHabit(habit)
                        } onDelete: { _ in }
                    case .existing(let habit):
                        HabitEditSheet(editing: habit, history: history(for: habit)) { updated in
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
            let summary = HabitsService.summary(for: habit, entries: entries, frozenDayKeys: dataStore.profile.streakFreezeDays)
            let weekly = HabitsService.weeklyProgress(for: habit, entries: entries)
            let days = HabitsService.heatmap(for: habit, entries: entries, dayCount: 182)
            let columns = HabitsService.heatmapColumns(from: days)
            return Row(habit: habit, summary: summary, weekly: weekly, columns: columns, heatmapStart: days.first?.date)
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
        // Weekly habits count weeks; the header's figure is days.
        let best = rows.filter { !$0.habit.schedule.countsStreakInWeeks }.map(\.summary.currentStreak).max() ?? 0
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
                        Text("today")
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
        .accessibilityLabel(summaryAccessibilityLabel(done: done, due: due, best: best))
    }

    private func summaryAccessibilityLabel(done: Int, due: Int, best: Int) -> Text {
        let today = due > 0
            ? Text("\(done) of ^[\(due) habit](inflect: true) done today")
            : Text("No habits due today")
        let streak = best > 0 ? Text(", ^[\(best) day](inflect: true) streak") : Text(verbatim: "")
        return today + streak
    }

    /// Shown when a streak is at risk and a monthly freeze is available.
    /// It names each habit left unticked yesterday and leads with logging
    /// it: "did it, forgot to tick" is the usual miss, and a freeze spent
    /// on a day that was actually done is gone for the month.
    private func streakAtRiskBanner(_ habits: [Habit]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .top, spacing: Spacing.md) {
                Image(systemName: "snowflake")
                    .font(AppFont.scaled(16, weight: .semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("Streak at risk")
                        .font(AppFont.subheadline.weight(.semibold))
                        .foregroundStyle(AppColor.textPrimary)
                    Text("Not ticked yesterday. Did it anyway? Log it. If not, your monthly freeze keeps the streak alive.")
                        .font(AppFont.caption2)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)

            ForEach(habits) { habit in
                HStack(spacing: Spacing.md) {
                    Text(habit.name)
                        .font(AppFont.subheadline)
                        .foregroundStyle(AppColor.textPrimary)
                        .lineLimit(2)
                    Spacer(minLength: Spacing.sm)
                    Button {
                        logYesterday(habit)
                    } label: {
                        Text("I did it")
                            .font(AppFont.subheadline.weight(.bold))
                            .foregroundStyle(AppColor.onAccent)
                            .padding(.horizontal, Spacing.md)
                            .padding(.vertical, Spacing.sm)
                            .background(Capsule().fill(AppColor.accentFill))
                            .minimumHitArea()
                    }
                    .buttonStyle(ScalePressStyle(pressedScale: 0.95))
                    .fixedSize()
                    .accessibilityLabel(Text("I did \(habit.name) yesterday"))
                }
            }

            HStack(spacing: Spacing.lg) {
                Button {
                    Haptics.success()
                    AppAnimation.with(AppAnimation.springSmooth) {
                        dataStore.applyStreakFreeze()
                    }
                } label: {
                    Label("Use monthly freeze", systemImage: "snowflake")
                        .font(AppFont.chipText)
                        .foregroundStyle(AppColor.accentLight)
                        .minimumHitArea()
                }
                .buttonStyle(ScalePressStyle())
                Button {
                    Haptics.impact(.soft)
                    AppAnimation.with(AppAnimation.springSmooth) {
                        dismissedFreezeBannerDay = StreakFreezeService.dayKey(for: day)
                    }
                } label: {
                    Text("Not now")
                        .font(AppFont.chipText)
                        .foregroundStyle(AppColor.textSecondary)
                        .minimumHitArea()
                }
                .buttonStyle(ScalePressStyle())
            }
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    /// Records yesterday as done at the habit's full target, the same
    /// state a tick on the day would have left.
    private func logYesterday(_ habit: Habit) {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) else { return }
        Haptics.success()
        AppAnimation.with(AppAnimation.springSmooth) {
            dataStore.setHabitEntry(habitId: habit.id, date: yesterday, value: habit.targetValue ?? 1)
        }
    }

    private var progressLink: some View {
        GlassEntryRow(
            icon: "chart.line.uptrend.xyaxis",
            title: "Progress",
            subtitle: Text("Streaks, consistency and your Atlas Score"),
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
                }
            )

            StarterHabitList(onPick: addStarter)
        }
    }

    private func addStarter(_ template: HabitTemplate) {
        Haptics.success()
        dataStore.addHabit(template.makeHabit())
    }
}
