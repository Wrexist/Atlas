import SwiftUI

/// Immutable snapshot powering the Today habits hero. Built in HomeView's
/// `refreshDerived()` (not in `body`) so HomeView never re-walks every habit's
/// streak summary on a scroll frame (audit A6).
struct HabitsHeroSnapshot: Equatable {
    struct Item: Equatable, Identifiable {
        let habit: Habit
        let isCompleted: Bool
        let isDueToday: Bool
        let currentStreak: Int
        let todayValue: Int
        /// Set only for countable habits.
        let target: Int?
        let weeklyCount: Int?
        let weeklyTarget: Int?
        var id: UUID { habit.id }
    }

    let items: [Item]
    let dueCount: Int
    let doneCount: Int
    let bestCurrentStreak: Int
    /// The best running week streak among times-per-week habits, shown
    /// when no habit has a day streak.
    let bestWeekStreak: Int

    static let empty = HabitsHeroSnapshot(items: [], dueCount: 0, doneCount: 0, bestCurrentStreak: 0, bestWeekStreak: 0)

    /// 0…1 of the day's due habits completed.
    var progress: Double {
        guard dueCount > 0 else { return 0 }
        return min(1, Double(doneCount) / Double(dueCount))
    }

    /// `day` scopes completion, due-ness, streaks and the weekly count, so
    /// Today can show how a past day stood when the user browses back.
    /// Only `now`'s day may still be missing without breaking a streak.
    static func build(
        activeHabits: [Habit],
        entries: [HabitEntry],
        frozenDayKeys: Set<String> = [],
        pausedDayKeys: Set<String> = [],
        on day: Date = Date(),
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> HabitsHeroSnapshot {
        let isLiveDay = calendar.isDate(day, inSameDayAs: now)
        var items: [Item] = []
        var due = 0
        var done = 0
        var best = 0
        var bestWeeks = 0
        for habit in activeHabits {
            let summary = HabitsService.summary(
                for: habit,
                entries: entries,
                frozenDayKeys: frozenDayKeys,
                pausedDayKeys: pausedDayKeys,
                on: day,
                allowsMissingDay: isLiveDay,
                calendar: calendar
            )
            let weekly = HabitsService.weeklyProgress(for: habit, entries: entries, on: day, calendar: calendar)
            items.append(
                Item(
                    habit: habit,
                    isCompleted: summary.isCompletedToday,
                    isDueToday: summary.isDueToday,
                    currentStreak: summary.currentStreak,
                    todayValue: summary.todayValue,
                    target: habit.isCountable ? summary.todayTarget : nil,
                    weeklyCount: weekly?.count,
                    weeklyTarget: weekly?.target
                )
            )
            if summary.isDueToday {
                due += 1
                if summary.isCompletedToday { done += 1 }
            }
            // Weekly habits count weeks, so they keep a figure of their own.
            if habit.schedule.countsStreakInWeeks {
                bestWeeks = max(bestWeeks, summary.currentStreak)
            } else {
                best = max(best, summary.currentStreak)
            }
        }
        return HabitsHeroSnapshot(
            items: items, dueCount: due, doneCount: done, bestCurrentStreak: best, bestWeekStreak: bestWeeks
        )
    }
}

/// Habit-first hero at the top of Today: a daily completion ring, the best
/// active streak, the Atlas Score, and tap-to-complete chips. The app's
/// "what do I do today, and how am I doing?" surface — the first thing the
/// user sees and acts on.
///
/// Given a past `day` it shows how that day stood: the streak line
/// describes the day instead of inviting a tap, the ring doesn't
/// celebrate, and the chips log onto that day while it's within
/// `HabitsService.backfillDays`, so a tick forgotten before midnight can
/// still be made. Habits created after the day stay read-only.
struct TodayHabitsHero: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(AppState.self) private var appState
    /// Built by HomeView once per store revision, day rollover and
    /// browsed day.
    let snapshot: HabitsHeroSnapshot
    /// The day shown. Nil follows the live clock — today.
    var day: Date?
    @State private var addingNew = false
    /// The last countable tap, for the Undo toast HomeView shows at the
    /// top of the screen, where it can't scroll away with this card.
    @Binding var lastHabitTap: HabitTapUndo?
    @ScaledMetric(relativeTo: .headline) private var emptyIconSize: CGFloat = 40

    var body: some View {
        Group {
            if dataStore.activeHabits.isEmpty {
                emptyCard
                    .transition(.opacity.combined(with: .scale(0.97)))
            } else {
                populatedCard
                    .transition(.opacity.combined(with: .scale(0.97)))
            }
        }
        .appAnimation(AppAnimation.springSmooth, value: dataStore.activeHabits.isEmpty)
        .sheet(isPresented: $addingNew) {
            HabitEditSheet(editing: nil, work: dataStore.profile.workSchedule) { habit in
                dataStore.addHabit(habit)
            } onDelete: { _ in }
                .liquidGlassPresentation()
        }
        .closesSheetForRouting($addingNew)
    }

    private var isPastDay: Bool { day != nil }

    /// A habit can't have been done on a day before it existed.
    private func existed(_ habit: Habit, on day: Date?) -> Bool {
        guard let day else { return true }
        let calendar = Calendar.current
        return calendar.startOfDay(for: habit.createdAt) <= calendar.startOfDay(for: day)
    }

    private var logDay: Date { day ?? Date() }

    private var canLog: Bool {
        day.map { HabitsService.canLog(on: $0) } ?? true
    }

    // MARK: - Populated

    private var populatedCard: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            summaryRow
            chipsRow
            viewAllButton
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    private var summaryRow: some View {
        HStack(spacing: Spacing.md) {
            ring
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                (isPastDay ? Text("Habits") : Text("Today's habits"))
                    .font(AppFont.headline)
                    .foregroundStyle(AppColor.textPrimary)
                streakLine
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(summaryAccessibilityLabel)
    }

    private var ring: some View {
        MetricRing(
            progress: snapshot.progress,
            diameter: 64,
            strokeWidth: 7,
            gradient: [AppColor.accentDark, AppColor.accentPrimary, AppColor.accentLight],
            appearAnimated: true,
            celebrateAtCompletion: !isPastDay,
            raised: true
        ) {
            if snapshot.dueCount > 0 {
                VStack(spacing: 0) {
                    Text("\(snapshot.doneCount)/\(snapshot.dueCount)")
                        .font(AppFont.scaled(16, weight: .semibold))
                        .foregroundStyle(AppColor.textPrimary)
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
    }

    @ViewBuilder
    private var streakLine: some View {
        if snapshot.bestCurrentStreak > 0 {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "flame.fill")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.streak)
                    .symbolEffect(.bounce, value: snapshot.bestCurrentStreak)
                Text("\(snapshot.bestCurrentStreak) day streak")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
            }
        } else if snapshot.bestWeekStreak > 0 {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "flame.fill")
                    .font(AppFont.scaled(11, weight: .semibold))
                    .foregroundStyle(AppColor.accentPrimary)
                    .symbolEffect(.bounce, value: snapshot.bestWeekStreak)
                Text("\(snapshot.bestWeekStreak) week streak")
                    .font(AppFont.subheadline)
                    .foregroundStyle(AppColor.textSecondary)
            }
        } else if isPastDay {
            (snapshot.dueCount > 0 ? Text("No streak running") : Text("Nothing was due"))
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
        } else if snapshot.dueCount > 0 {
            Text("Tap one to start your streak")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
        } else {
            Text("Nothing due today — rest up")
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)
        }
    }

    private var chipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.chipSpacing) {
                ForEach(snapshot.items) { item in
                    HabitCompletionChip(
                        habit: item.habit,
                        isCompleted: item.isCompleted,
                        currentStreak: item.currentStreak,
                        todayValue: item.todayValue,
                        target: item.target,
                        weeklyCount: item.weeklyCount,
                        weeklyTarget: item.weeklyTarget,
                        onTap: {
                            lastHabitTap = HabitTapUndo.record(item.habit, on: logDay, in: dataStore) {
                                dataStore.toggleHabitEntry(habitId: item.habit.id, on: logDay)
                            }
                        },
                        onRemoveOne: {
                            lastHabitTap = HabitTapUndo.record(item.habit, on: logDay, in: dataStore) {
                                dataStore.removeOneHabitCount(habitId: item.habit.id, on: logDay)
                            }
                        },
                        // Reset wipes a whole day's count in one tap, so it
                        // gets the same Undo toast as a tap.
                        onReset: {
                            lastHabitTap = HabitTapUndo.record(item.habit, on: logDay, in: dataStore) {
                                dataStore.setHabitEntry(habitId: item.habit.id, date: logDay, value: 0)
                            }
                        }
                    )
                    .disabled(!canLog || !existed(item.habit, on: day))
                }
            }
        }
        // Bleed the scroller to the card's edges and inset its content by
        // the card padding, so the first and last chips sit at the same
        // inset and the rest scroll under both edges alike.
        .contentMargins(.horizontal, Spacing.cardPadding, for: .scrollContent)
        .padding(.horizontal, -Spacing.cardPadding)
    }

    private var viewAllButton: some View {
        Button {
            Haptics.impact(.soft)
            appState.selectedTab = .habits
        } label: {
            HStack(spacing: Spacing.xs) {
                Text("View all habits")
                Image(systemName: "chevron.right")
                    .font(AppFont.scaled(11, weight: .bold))
            }
            .font(AppFont.chipText)
            .foregroundStyle(AppColor.accentLight)
            .minimumHitArea()
        }
        .buttonStyle(ScalePressStyle())
    }

    private var summaryAccessibilityLabel: String {
        let progress = snapshot.dueCount > 0
            ? (isPastDay
                ? String(localized: "\(snapshot.doneCount) of \(snapshot.dueCount) habits done that day")
                : String(localized: "\(snapshot.doneCount) of \(snapshot.dueCount) habits done today"))
            : (isPastDay ? String(localized: "No habits due that day") : String(localized: "No habits due today"))
        let streak = snapshot.bestCurrentStreak > 0
            ? String(localized: ", \(snapshot.bestCurrentStreak) day streak")
            : snapshot.bestWeekStreak > 0 ? String(localized: ", \(snapshot.bestWeekStreak) week streak") : ""
        return progress + streak
    }

    // MARK: - Empty

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Button {
                Haptics.impact(.soft)
                addingNew = true
            } label: {
                HStack(spacing: Spacing.md) {
                    ZStack {
                        Circle()
                            .fill(AppColor.accentPrimary.opacity(0.15))
                            .frame(width: emptyIconSize, height: emptyIconSize)
                        Image(systemName: "checkmark.seal.fill")
                            .font(AppFont.scaled(16, weight: .semibold))
                            .foregroundStyle(AppColor.accentPrimary)
                    }
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Start a daily habit")
                            .font(AppFont.headline)
                            .foregroundStyle(AppColor.textPrimary)
                        Text("Small wins, every day. Watch your streak — and your Winday Score — climb.")
                            .font(AppFont.caption2)
                            .foregroundStyle(AppColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Image(systemName: "plus.circle.fill")
                        .font(AppFont.scaled(24))
                        .foregroundStyle(AppColor.accentPrimary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.98))

            StarterHabitSuggestions(onPick: addStarter)
        }
        .padding(Spacing.cardPadding)
        .glassSurface(cornerRadius: Spacing.cardCornerRadius)
    }

    private func addStarter(_ template: HabitTemplate) {
        Haptics.success()
        dataStore.addHabit(template.makeHabit())
    }
}
