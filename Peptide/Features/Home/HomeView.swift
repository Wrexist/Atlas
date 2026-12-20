import SwiftUI

struct HomeView: View {
    @Environment(DataStore.self) private var dataStore
    @Environment(AppState.self) private var appState
    @State private var selectedEntry: ProtocolEntry?
    @State private var achievementService = AchievementService.shared
    @State private var showProgress = false
    /// Observed directly so the notification banner reacts to a fresh
    /// schedule report. DataStore exposes `notificationReport` as a passthrough,
    /// but a computed read from a non-observed singleton wouldn't re-render
    /// the View on its own.
    @State private var notificationService = NotificationService.shared
    /// Observed so the Now card swaps to "Resume your workout" and back.
    @State private var sessionService = WorkoutSessionService.shared
    /// The meal a Now card tap came to log; the scanner opens on it.
    @State private var nowMealCategory: MealCategory?
    /// The evening close, opened from the Now card. Built once on the
    /// tap, so the rotation and boxes aren't re-read on every render.
    @State private var closeDayPrompt: CloseDayPrompt?
    @State private var showProgramStart = false
    @State private var milestoneReview: MilestoneReviewSheet.Prompt?
    @State private var showsBreathing = false
    @State private var showWorkHours = false
    /// Drives the calorie/macro targets editor presented from the
    /// Today overview card's "Set a calorie target" nudge — previously
    /// the nudge was tappable but wired to nothing.
    @State private var showTargetsEditor = false
    @State private var showGoalDateEditor = false
    @State private var showMinimumDay = false
    @State private var showResearchAssistant = false
    @State private var showEditToday = false
    /// 0…1 fade progress for the inline navigation title. Driven
    /// by `.onScrollGeometryChange` so the bar materialises in lock-
    /// step with the user's finger. Handed down as a binding and never
    /// read here, so scroll frames re-render only the header.
    @State private var stickyProgress: Double = 0
    /// State of the Sunday-recap card on Today. Loads on the first
    /// appear of each weekend; cached entries pre-fill the .ready
    /// branch so re-appears don't refire the network call.
    @State private var weeklySummaryState: WeeklySummaryHeroCard.State?
    /// Set when the user taps the Today recap card; drives the
    /// navigation push into the detail view.
    @State private var detailWeekStart: String?
    /// Rule-based weekly check-in, shown under the recap on Sundays and
    /// Mondays and inside the current week's recap. Rebuilt with the
    /// derived models; `checkInSleep` is the Health part, fetched apart.
    @State private var weeklyCheckIn: WeeklyCheckIn?
    @State private var checkInSleep: [(date: Date, value: Double)] = []
    /// The last week's nights from Health, so closing the day can move
    /// bedtime earlier after a short week without waiting on a read.
    @State private var recentNights: [SleepScoreEngine.Night] = []
    /// Drives the cycle-completion sheet (Plan A). Set when a user's
    /// active protocol has passed its cycle end and they haven't
    /// already dismissed past the threshold. Cleared via the four
    /// onResolve callbacks (mark / extend / new / dismiss).
    @State private var completionPrompt: CompletionPromptItem?
    /// Set by the three resolving actions so the sheet's disappear
    /// handler can count every other exit — "Decide later" or a
    /// swipe-down — as a dismissal toward auto-completion.
    @State private var completionPromptResolved = false
    /// Routes the greeting's "+" log button. The sheet flag controls
    /// the picker; the action enum drives which sheet actually mounts.
    @State private var showQuickLogSheet = false
    @State private var quickLogAction: QuickLogAction?
    @State private var showWeightSheet = false
    @State private var showSupplements = false
    /// The check-in sheet, for a tap whose Wellness section is hidden.
    @State private var showCheckIn = false
    /// Today's plan the Now card's row opened, with why.
    @State private var dayPlanSheet: DayPlanItem?
    /// The muscle the plan sheet's "Build the session" picked, opened in
    /// Train once the sheet is gone.
    @State private var dayPlanBuildFocus: SessionBuilderEngine.Target?
    /// The short version's minutes, for the builder opened once the Why
    /// sheet is gone.
    @State private var dayPlanBuildMinutes: Int?
    /// "Not today" toast, with Undo.
    @State private var showSkipToast = false
    @State private var skipToastID = 0
    @AppStorage(WelcomeBackEngine.enabledKey) private var welcomeBackEnabled = true
    @AppStorage(WelcomeBackEngine.dismissedKey) private var welcomeBackDismissedAt: Double = 0
    /// Bevel-style hero metric trio snapshot. Loaded async on first
    /// appear + on each .active scene transition so the rings reflect
    /// the freshest HealthKit reads without blocking the view body.
    @State private var heroSnapshot: HeroMetricSnapshot = .empty
    /// Last night's sleep and the energy the body woke up with, shown once
    /// on the first open after each night.
    @State private var morningSummary: MorningSleepEngine.Summary?
    /// The morning sheet's check-in button opens the check-in only once
    /// the sheet is gone; two sheets racing on one tick drop the second.
    @State private var checkInAfterMorning = false
    /// True until the first `refreshHeroSnapshot()` lands, so the trio
    /// shows a skeleton instead of flashing "—" rings before real values.
    @State private var isHeroLoading = true
    /// Session-only dismissal of the reminder-limit banner. Cleared when
    /// a reschedule drops a different set of protocols, so a new problem
    /// isn't hidden behind the old dismissal.
    @State private var notificationBannerDismissed = false
    /// Health Monitor grid snapshot — HRV / RHR / Sleep with their
    /// personal-range envelopes. Same refresh cadence as the hero
    /// trio so a freshly-synced HealthKit write updates both at once.
    @State private var healthRange: HealthRangeService.Snapshot = .init(hrv: nil, rhr: nil, sleep: nil)
    /// Drives the Bevel-style "Sync complete" toast. Set true after
    /// each successful refresh of the hero + health-range snapshots
    /// so the user gets visible confirmation the dashboard is fresh.
    @State private var showSyncToast = false
    /// The Now card's one-tap prep box, until its toast's Undo goes.
    @State private var prepBoxMealID: UUID?
    @State private var showPrepBoxToast = false
    @State private var prepBoxToastMessage: LocalizedStringResource = ""
    @State private var prepBoxToastID = 0
    @State private var lastHabitTap: HabitTapUndo?
    /// The Now card's supplement, habit or note tick, until its toast's Undo goes.
    @State private var routineTick: RoutineTick?
    @State private var showRoutineTickToast = false
    @State private var routineTickToastID = 0
    /// The first successful range build of a HomeView only fills an
    /// empty snapshot — that's a launch, not a sync worth announcing.
    @State private var hasLoadedHealthRange = false
    /// Health's daily step buckets, wide enough to cover the shown day.
    /// Steps move without any store mutation, so they're fetched here
    /// and folded into the checklist rather than read from `DataStore`.
    @State private var stepBuckets: [(date: Date, value: Double)] = []
    /// The one-tap water glasses logged here, so the toast's Undo can
    /// take several mistaken taps back, newest first.
    @State private var waterUndo = WaterUndoStack()
    @State private var showWaterToast = false
    @State private var waterToastMessage: LocalizedStringResource = ""
    /// Today's share of the water goal before the change the toast shows.
    @State private var waterToastStartProgress: Double = 0
    @State private var waterToastID = 0
    /// Identifies which hero-trio ring the user tapped so the
    /// detail sheet can route. Non-optional Identifiable wrapper so
    /// `.sheet(item:)` does the right thing.
    @State private var heroDetailKind: HeroDetailItem?
    /// Everything Today derives from the store. These four used to be
    /// computed properties read straight from `body`, which meant a SwiftData
    /// fetch (the timeline), a `NumberFormatter` allocation plus a cold
    /// insight recompute (the overview), and two engine passes ran on *every*
    /// render — including every frame of a scroll, since `body` re-evaluates
    /// on any `DataStore` mutation. `refreshDerived()` computes them once per
    /// `dataStore.revision` change instead.
    @State private var derived = DerivedToday()
    /// Finished sections the user opened again today.
    @State private var doneExpansion = TodayDoneEngine.Expansion()
    /// Day Today is showing, as an offset from today (0 = today) — the
    /// model `MealDaySwitcher` speaks, so the screen still means "today"
    /// after midnight and never reaches into the future.
    @State private var dayOffset = 0
    @State private var summaryService = OnDeviceSummaryService.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    /// When the app last left the foreground, so a past day browsed
    /// before then gives way to today on a later return.
    @State private var backgroundedAt: Date?

    /// What `refreshDerived()` reruns on: any store mutation, or a
    /// different day picked in the switcher.
    private struct DerivedKey: Equatable {
        let revision: Int
        let dayOffset: Int
    }

    private struct StepsKey: Equatable {
        let dayOffset: Int
        let healthConnected: Bool
    }

    /// Everything here describes the shown day, except `primaryReason`
    /// and `workoutsThisWeek`, which are about now and only render today.
    private struct DerivedToday {
        var overview: TodayOverviewSnapshot?
        var plan: DailyScheduleEngine.DailyPlan?
        var timeline: [TodayTimelineEvent] = []
        /// The single top-of-Today reason to act, reconciled by
        /// `PrimaryReasonEngine` from coaching, today's dose plan, habits
        /// due, and a freshly-changed weekly review. Replaces the old
        /// `coaching` field — every one of its call sites just wanted the
        /// message that would be shown, so `CoachingCard` now renders
        /// `primaryReason?.message` instead.
        var primaryReason: PrimaryReasonEngine.Reason?
        /// Habit progress for the habits hero, built once per revision and
        /// shared with `primaryReason` so habits are walked a single time.
        var habits: HabitsHeroSnapshot = .empty
        /// Facts the on-device model may rephrase `primaryReason`'s body from.
        var coachingFacts: OnDeviceSummaryEngine.Facts?
        /// Distinct trained days this calendar week (`TrainingWeekEngine`)
        /// — the trio's first ring for a user with no active protocol.
        var workoutsThisWeek = 0
        /// The day's session count and minutes — feeds the Movement card
        /// and the checklist's training row without a fetch from `body`.
        var workoutSummary: (count: Int, minutes: Int) = (0, 0)
        /// The logging checklist. Filters the full meal and weight
        /// histories, so it's built here rather than in `body`.
        var checklist: TodayChecklistEngine.State?
        /// The shown day's supplements with their checks, under the checklist.
        var supplements: [SupplementEngine.Row] = []
        /// What the Now card picks from. Nil on a past day.
        var now: NowActionEngine.Input?
        /// Tomorrow's likely training, once nothing is left today.
        var tomorrow: TrainingWhyEngine.Tomorrow?
        /// Days missed before today, for the welcome-back line.
        var missedDays: [Date] = []
        /// Today's facts for the wins card and the close.
        var wins = WinsEngine.Context()
        /// This week's plan from the check-in, counted so far. Nil on a
        /// past day or a week without a plan.
        var weekPlan: WeeklyIntentionEngine.Progress?
        /// Today's day-score facts, before the close's questions. Nil on a
        /// past day. The live result and the evening nudge both read it.
        var dayInput: DayScoreEngine.Input?
    }

    private struct HeroDetailItem: Identifiable {
        let kind: HeroMetricKind
        var id: HeroMetricKind { kind }
    }

    private enum QuickLogAction: Identifiable {
        case meal
        /// The next dose as it was when the menu row was tapped. Read
        /// live, a store change while the sheet is open could swap the
        /// sheet's entry and log the user's input against another dose.
        case dose(ProtocolEntry?)
        var id: Int {
            switch self { case .meal: 0; case .dose: 1 }
        }
    }

    private var todayStats: (entries: [ProtocolEntry], score: Double, completed: Int, total: Int) {
        let entries = dataStore.todayEntries
        let completed = entries.filter(\.completed).count
        let total = entries.count
        let score = total > 0 ? Double(completed) / Double(total) : 0
        return (entries, score, completed, total)
    }

    /// The hero card's goals: the day's food, movement and water, then
    /// habits. Doses stay out: protocols are an optional extra with their
    /// own section at the bottom of Today. Calories show with a target,
    /// steps with Health data, water once the user set a goal or logged
    /// water this week, habits when any are due — so the ring never waits
    /// on a goal the user doesn't track. Calories past the target drain
    /// their bar rather than counting as met.
    private var heroParts: [TodayHeroCard.Part] {
        var parts: [TodayHeroCard.Part] = []
        if let overview = derived.overview, let target = overview.calorieTarget, target > 0 {
            parts.append(.calories(amount: Double(overview.caloriesToday), goal: Double(target)))
        }
        if let checklist = derived.checklist {
            if let steps = checklist.steps {
                parts.append(.init(kind: .steps, amount: steps, goal: Double(checklist.stepGoal)))
            }
            if checklist.tracksWater {
                parts.append(.init(kind: .water, fraction: checklist.waterProgress, value: checklist.waterProgress.formatted(.percent.precision(.fractionLength(0)))))
            }
        }
        if derived.habits.dueCount > 0 {
            parts.append(.init(kind: .habits, done: derived.habits.doneCount, total: derived.habits.dueCount))
        }
        return parts
    }

    private var selectedDay: Date { TodayDayEngine.day(offset: dayOffset) }
    private var isViewingToday: Bool { TodayDayEngine.isToday(offset: dayOffset) }

    private func shows(_ section: TodayDayEngine.Section) -> Bool {
        TodayDayEngine.isVisible(section, isToday: isViewingToday)
    }

    /// "Yesterday" or "Mon, Oct 19" while browsing back; nil on today.
    private var pastDayTitle: String? {
        isViewingToday ? nil : MealDaySwitcher.title(for: selectedDay)
    }

    /// Today keeps the store's cached active-protocol read; a past day
    /// filters the full history for that day.
    private func doseEntries(on day: Date) -> [ProtocolEntry] {
        guard !isViewingToday else { return dataStore.todayEntries }
        return TodayDayEngine.doseEntries(
            dataStore.entries,
            on: day,
            protocolIds: Set(dataStore.protocols.map(\.id))
        )
    }

    /// Recomputes the derived Today models for the shown day. Cheap
    /// enough to run synchronously on the main actor — it's a handful of
    /// in-memory passes plus one or two workout-session fetches — but it
    /// must not run from `body`.
    private func refreshDerived() {
        let day = selectedDay
        // Today reads at the current time, so time-of-day copy (the next
        // meal) stays right; a past day reads at its start.
        let reference = isViewingToday ? Date() : day
        let dayEntries = doseEntries(on: day)
        let plan = DailyScheduleEngine.plan(for: dayEntries)
        let habits = HabitsHeroSnapshot.build(
            activeHabits: dataStore.activeHabits,
            entries: dataStore.profile.habitEntries,
            frozenDayKeys: dataStore.profile.streakFreezeDays,
            pausedDayKeys: dataStore.pausedDayKeys,
            on: day
        )
        let weekSessions = finishedWorkoutSessionsThisWeek()
        let shownDay = finishedSessions(on: day, thisWeek: weekSessions)
        let daySessions = shownDay.day
        let workoutSummary = (
            count: daySessions.count,
            // Sum seconds, then round once: per-session integer minutes
            // dropped up to a minute per workout.
            minutes: (daySessions.reduce(0) { $0 + $1.elapsedSeconds() } + 30) / 60
        )
        let reason = isViewingToday ? buildPrimaryReason(plan: plan, habits: habits) : nil
        var checklist = TodayChecklistEngine.state(
            profile: dataStore.profile,
            // Today reads the live total, as the rings and the Now card do.
            consumption: isViewingToday ? dataStore.liveConsumption(now: reference) : dataStore.consumption(for: day),
            // A gym workout only Health has counts too, on today.
            trainedToday: workoutSummary.count > 0 || (isViewingToday && dataStore.trainedInHealth(on: day)),
            weekTrainedDays: shownDay.weekTrainedDays,
            steps: steps(on: day),
            // Last night's "Rest day" or "Train" is today's plan, for the
            // checklist and Movement as for the Now card.
            plannedRestDay: isViewingToday ? EveningClose.plannedRest(for: reference) : nil,
            now: reference
        )
        // Read as the lock-screen widget reads it, so both show the same
        // plan. The clock is applied in the card, every minute.
        let nowInput = isViewingToday ? NowInputReader.input(dataStore: dataStore, checklist: checklist) : nil
        // Today's rows follow the same plan, in the order the day runs.
        if let nowInput { checklist.usualMinutes = TodayChecklistEngine.usualMinutes(nowInput, minute: NowActionEngine.minuteOfDay(reference)) }
        // What tomorrow likely holds. Worked out on every refresh, not only
        // when nothing is left: the card re-picks its rows each minute, and
        // the done row shows this once the last one runs out.
        let tomorrow = nowInput.flatMap { _ in NowInputReader.tomorrow(dataStore: dataStore, checklist: checklist) }
        let weekPlan = isViewingToday ? weekPlanProgress(now: reference) : nil
        var wins = winsContext(checklist: checklist, habits: habits, workoutDone: checklist.trainedToday, on: day)
        wins.weeklyPlanMet = weekPlan?.metToday ?? false
        let dayInput = isViewingToday
            ? dayScoreInput(on: reference, loggedEverything: nil, checklist: checklist, workoutDone: wins.workoutDone)
            : nil
        let next = DerivedToday(
            overview: TodayOverviewSnapshot.build(
                from: dataStore,
                now: reference,
                steps: steps(on: day),
                includesInsight: isViewingToday
            ),
            plan: plan,
            timeline: buildTimelineEvents(workoutSessions: daySessions, on: day),
            primaryReason: reason,
            habits: habits,
            coachingFacts: reason.flatMap { coachingFacts(for: $0) },
            workoutsThisWeek: TrainingWeekEngine.trainedDaysThisWeek(weekSessions),
            workoutSummary: workoutSummary,
            checklist: checklist,
            supplements: supplementRows(on: reference, isToday: isViewingToday),
            now: nowInput,
            tomorrow: tomorrow,
            missedDays: isViewingToday ? dataStore.welcomeBackDays(now: reference) : [],
            wins: wins,
            weekPlan: weekPlan,
            dayInput: dayInput
        )
        // Inside an animation so the cards' numericText digits roll.
        AppAnimation.with(AppAnimation.springSmooth) { derived = next }
        consumeCloseDayDeepLink()
        // The lock screen gets the same plan, ahead for the rest of the day.
        if let now = next.now { NowWidgetPublisher.shared.publish(now, dataStore: dataStore) }
        refreshWeeklyCheckIn()
    }

    /// The day's supplements; today's carry the caffeine cut-off on any
    /// set too late for tonight's sleep.
    private func supplementRows(on day: Date, isToday: Bool) -> [SupplementEngine.Row] {
        let rows = SupplementEngine.rows(dataStore.profile.supplements, on: day, calendar: .current)
        guard isToday else { return rows }
        return SupplementPlanEngine.markingLateCaffeine(
            rows, work: dataStore.profile.workSchedule, closed: EveningClose.closed(on: day), on: day, calendar: .current
        )
    }

    private func refreshWeeklyCheckIn() {
        let next = dataStore.weeklyCheckIn(sleepHours: checkInSleep)
        AppAnimation.with(AppAnimation.springSmooth) { weeklyCheckIn = next }
    }

    /// Sleep nights for the check-in. Health-backed, so it moves without a
    /// store mutation and refreshes with the other HealthKit reads.
    private func refreshCheckInSleep() async {
        checkInSleep = dataStore.profile.healthConnected
            ? await HealthKitService.shared.dailySleepHours(days: 14)
            : []
        refreshWeeklyCheckIn()
    }

    private func refreshRecentNights() async {
        guard dataStore.profile.healthConnected else {
            recentNights = []
            return
        }
        // One night more than the window, so the oldest night the debt
        // counts is read whole rather than cut at the fetch's start.
        let segments = await HealthKitService.shared.sleepSegments(nights: SleepInsightsEngine.debtWindow + 1)
        recentNights = SleepScoreEngine.nights(from: segments, calendar: .current)
        // The bedtime win and the week plan's nights read these nights.
        refreshDerived()
    }

    /// Rebuilds everything that depends on the clock rather than the store —
    /// the derived models (day rollover, the time-of-day next meal and
    /// coaching copy) and the HealthKit-backed rings, which can move without
    /// any store mutation: overnight sleep, a new HRV sample.
    private func refreshForCurrentTime() {
        refreshDerived()
        Task { await refreshHeroSnapshot() }
        Task { await refreshHealthRange() }
        Task { await refreshSteps() }
        Task { await refreshCheckInSleep() }
        Task { await refreshRecentNights() }
    }

    /// Nil without a Health connection, or when Health has no step data
    /// for the day — the checklist then drops its steps row.
    private func steps(on day: Date) -> Double? {
        guard dataStore.profile.healthConnected else { return nil }
        return StepGoalEngine.steps(on: day, from: stepBuckets)
    }

    /// Fetches the step window and folds the shown day's count into the
    /// checklist without rebuilding the rest of Today. `recentOnly` re-reads
    /// just the last couple of days — the live tick, where older days
    /// can't have moved.
    private func refreshSteps(recentOnly: Bool = false) async {
        if !dataStore.profile.healthConnected {
            stepBuckets = []
        } else if recentOnly {
            let recent = await HealthKitService.shared.dailySteps(days: StepGoalEngine.recentFetchDays)
            stepBuckets = StepGoalEngine.merging(recent: recent, into: stepBuckets, now: Date())
        } else {
            stepBuckets = await HealthKitService.shared.dailySteps(days: StepGoalEngine.fetchDays)
        }
        // Last night's steps can finish a day's minimum after the fact. A
        // recorded day changes the profile, which rebuilds Today by itself.
        dataStore.recordMinimumDays { steps(on: $0) }
        let count = steps(on: selectedDay)
        guard derived.checklist?.steps != count else { return }
        // The Minimum day tile reads steps as well as the checklist, so a
        // new count rebuilds the overview rather than patching one row.
        refreshDerived()
    }

    /// The week's finished sessions — one fetch that also covers today, so
    /// the weekly count, Movement summary and timeline share it.
    private func finishedWorkoutSessionsThisWeek() -> [WorkoutSession] {
        guard let week = Calendar.current.dateInterval(of: .weekOfYear, for: Date()) else { return [] }
        return SwiftDataRepository.shared
            .loadWorkoutSessions(startedBetween: week.start..<week.end)
            .filter { !$0.isActive }
    }

    /// The shown day's finished sessions, and how many distinct days of
    /// its week were trained up to the end of that day — what the
    /// checklist's weekly-target rule counts. The current week reuses the
    /// week fetch; an earlier week reads its week-through-day window once
    /// and derives both from it.
    private func finishedSessions(
        on day: Date,
        thisWeek weekSessions: [WorkoutSession]
    ) -> (day: [WorkoutSession], weekTrainedDays: Int) {
        let calendar = Calendar.current
        guard let week = calendar.dateInterval(of: .weekOfYear, for: day) else { return ([], 0) }
        let end = min(week.end, TodayDayEngine.dayRange(for: day).upperBound)
        let isCurrentWeek = calendar.dateInterval(of: .weekOfYear, for: Date())?.contains(day) ?? false
        let throughDay = isCurrentWeek
            ? weekSessions.filter { $0.dayAnchor < end }
            : SwiftDataRepository.shared
                .loadWorkoutSessions(startedBetween: week.start..<end)
                .filter { !$0.isActive }
        let daySessions = throughDay.filter { calendar.isDate($0.dayAnchor, inSameDayAs: day) }
        let trainedDays = TrainingWeekEngine.trainedDays(throughDay, in: week.start..<end, calendar: calendar)
        return (daySessions, trainedDays)
    }

    /// Touches `notificationService.lastReport` so the View takes a SwiftUI
    /// observation dependency on it — without this, the dependency is on
    /// DataStore.notificationReport which reads a non-observed singleton
    /// and so the banner won't refresh after a reschedule.
    private var shouldShowNotificationBanner: Bool {
        notificationService.lastReport.hasAnyIssue && !notificationBannerDismissed
    }

    /// Gates the doses section; `rendersAnchor` reads it too, so a
    /// coaching action never scrolls to a section that isn't rendered.
    private var showsDoseSection: Bool {
        !dataStore.protocols.isEmpty && derived.plan != nil
    }

    /// Today shows the dose state once, in the doses card; a coaching line
    /// that only repeats it ("1 dose left today") goes while that card is
    /// on screen.
    private func restatesDoseCard(_ reason: PrimaryReasonEngine.Reason) -> Bool {
        showsDoseSection
            && dataStore.profile.todayLayout.visibleSections.contains(.doses)
            && reason.restatesDosePlan(hasProtocols: !dataStore.activeProtocols.isEmpty)
    }

    /// The "At a glance" trio only has meaning once there's a data
    /// source — an active protocol, a Health connection, or a workout
    /// logged this week. Hidden otherwise so a day-0 user isn't met with
    /// zero rings that read as failure.
    private var showsAtAGlance: Bool {
        !dataStore.activeProtocols.isEmpty
            || dataStore.profile.healthConnected
            || derived.workoutsThisWeek > 0
    }

    /// The trio's first ring: this week's training days against the
    /// days-per-week target.
    private var weeklyTrainingTarget: Int {
        TrainingPreferences.weeklyTargetDays(dataStore.profile.trainingPreferences)
    }

    /// A learned time waits for the user's yes in work hours.
    private func hasTimeToCheck(_ work: WorkSchedule) -> Bool {
        !LearnedTimeEngine.suggestions(
            schedule: work,
            reminders: DailyReminderSettings.load(training: dataStore.profile.trainingPreferences)
        ).isEmpty
    }

    /// The low-mood card sits under the header, outside the sections:
    /// hiding or folding Wellness must not hide where to turn.
    private var todayTopAndSupport: some View {
        VStack(alignment: .leading, spacing: 0) {
            todayTop
            if isViewingToday { LowMoodSupportCard() }
        }
    }

    /// Greeting, date row and the Now card. Split out of `body`, which
    /// is past what the type checker handles in one expression.
    @ViewBuilder
    private var todayTop: some View {
        // Greeting and date, two lines of chrome before the
        // first card. The date row steps back through earlier
        // days on the same offsets as the Meals tab's strip.
        VStack(alignment: .leading, spacing: Spacing.xs) {
            WelcomeHeader(
                greeting: greeting,
                name: dataStore.profile.name,
                logButton: shows(.quickActions) ? TodayLogButton(
                    isOpen: showQuickLogSheet,
                    includesDose: dataStore.nextDose != nil,
                    action: openQuickLog
                ) : nil
            )
            .scrollHandOff()
            if dayOffset == 0 { programDayRow }
            if dayOffset == 0, let work = dataStore.profile.workSchedule, let shift = work.shift(on: Date(), calendar: .current) {
                WorkDayRow(shift: shift, hasTimeToCheck: hasTimeToCheck(work)) { showWorkHours = true }
            }
            if dayOffset == 0, dataStore.asksShiftChange {
                ShiftChangeRow {
                    dataStore.answerShiftChange()
                    showWorkHours = true
                } onDismiss: {
                    dataStore.answerShiftChange()
                }
                .transition(.opacity)
            }
            if dayOffset == 0, let ignored = IgnoredReminderStore.shared.suggestion {
                IgnoredReminderRow(suggestion: ignored)
                    .id(ignored.id)
                    .transition(.opacity)
            }
            TodayDayRow(offset: $dayOffset)
            if let pastDayTitle {
                PastDayBanner(dayTitle: pastDayTitle, onBackToToday: backToToday)
                    .padding(.top, Spacing.xs)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .sectionAppear(index: 0)
        // Starting or finishing a workout doesn't bump the store's
        // revision, and the Now card has to follow it.
        .onChange(of: sessionService.activeSession?.id) { _, _ in
            refreshDerived()
        }
        // Reminder times and the evening close live outside the store;
        // the Now card plans by them.
        .onReceive(NotificationCenter.default.publisher(for: .dailyRemindersDidChange)) { _ in
            refreshDerived()
        }
        .onReceive(NotificationCenter.default.publisher(for: .eveningCloseDidChange)) { _ in
            refreshDerived()
        }
        // The week's plan lives outside the store; the wins card counts it.
        .onChange(of: WeeklyIntentionStore.shared.intentions) { refreshDerived() }
        .sheet(item: $closeDayPrompt) { $0.sheet }
        .sheet(isPresented: $showProgramStart) {
            ProgramStartSheet()
                .environment(dataStore)
        }
        .sheet(item: $milestoneReview) { prompt in
            MilestoneReviewSheet(day: prompt.day) { milestoneReview = nil }
                .environment(dataStore)
        }
        .sheet(isPresented: $showWorkHours) {
            NavigationStack { WorkScheduleView() }
                .environment(dataStore)
        }
        // The work hours move the Now card's times and the day's training.
        .onReceive(NotificationCenter.default.publisher(for: .workScheduleDidChange)) { _ in
            refreshDerived()
        }

        if let nowInput = derived.now {
            NowCard(
                input: nowInput,
                onAction: handleNowAction,
                pause: dataStore.activePause,
                onEndPause: { dataStore.endPause() },
                missedDays: shownMissedDays,
                onCountAsPaused: { reason in dataStore.backfillPause(reason, days: derived.missedDays) },
                onDismissWelcomeBack: { welcomeBackDismissedAt = Date().timeIntervalSince1970 },
                onWhy: showWhy,
                tomorrow: derived.tomorrow
            )
            .sectionAppear(index: 1)
        }
    }

    /// "Day 23 of 84" and the weight moved since day 1.
    private var programDayRow: some View {
        let profile = dataStore.profile
        let calendar = Calendar.current
        let now = Date()
        let plan = profile.program
        return ProgramDayRow(
            status: plan.map { ProgramDayEngine.status(of: $0, on: now, calendar: calendar) },
            dayOneOpen: plan.map { plan in
                ProgramDayEngine.isDayOneWindow(plan, on: now, calendar: calendar)
                    && !ProgramDayEngine.dayOne(
                        plan,
                        weights: profile.weightHistory,
                        photoFilenames: profile.progressPhotoFilenames,
                        calendar: calendar
                    ).isComplete
            } ?? false,
            weightChangeKg: plan.flatMap { ProgramDayEngine.weightChange(profile.weightHistory, plan: $0, on: now, calendar: calendar) },
            unit: profile.bodyMetrics.unit,
            onTap: { showProgramStart = true }
        )
    }

    // The morning sheet and energy refresh hang off the outside of Today:
    // one more modifier inside `todayStack` tips its long chain past the
    // compiler's type-check budget.
    var body: some View {
        todayStack
            // A meal, water or workout moves the energy ring right away.
            .onChange(of: energyInputsKey) { Task { await refreshHeroSnapshot() } }
            .sheet(item: $morningSummary, onDismiss: openCheckInAfterMorning) { summary in
                MorningSleepSheet(
                    summary: summary,
                    greeting: greeting,
                    offersCheckIn: dataStore.outcome() == nil
                ) {
                    checkInAfterMorning = true
                    morningSummary = nil
                }
                .liquidGlassPresentation(detents: [.large])
            }
            .sheet(isPresented: $showsBreathing) { BreathingSessionView() }
    }

    private var todayStack: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    todayTopAndSupport

                    if !heroParts.isEmpty {
                        TodayHeroCard(parts: heroParts)
                            .sectionAppear(index: 1)
                    }

                    // Today reads status → recommendation → action
                    // (Product Architecture 07). The removed
                    // TodayContextRow duplicated the date shown one
                    // line above and hid the Library behind an
                    // unlabeled pill; the Protocols section header
                    // below carries a labeled Manage entry instead.
                    // ProtocolScoreCard is gone too — its score was
                    // the trio's adherence ring restated, and its
                    // streak/weekly strip is analysis, which lives in
                    // the adherence detail sheet.

                    // Observed via the @State notificationService so the banner
                    // re-renders when a reschedule writes a fresh report. Reading
                    // through DataStore's passthrough wouldn't trigger redraw.
                    if shows(.notificationBanner),
                       shouldShowNotificationBanner,
                       let report = dataStore.notificationReport {
                        NotificationIssueBanner(
                            report: report,
                            droppedProtocolNames: dataStore.droppedReminderProtocolNames,
                            onReview: {
                                appState.pendingProtocolList = true
                                appState.showLibrary = true
                            },
                            onDismiss: {
                                AppAnimation.with(AppAnimation.toast) { notificationBannerDismissed = true }
                            }
                        )
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .sectionAppear(index: 1)
                    }

                    // The user's arrangement of Today. The default order
                    // leads with the day's actions — doses, then the
                    // checklist — before recommendation, status and the
                    // week's analysis. Entrance stagger follows that
                    // order, after the header and day switcher.
                    ForEach(Array(dataStore.profile.todayLayout.visibleSections.enumerated()), id: \.element.id) { offset, section in
                        todaySection(section, appearIndex: 2 + offset, proxy: proxy)
                    }

                    customizeTodayButton
                }
                .appAnimation(AppAnimation.toast, value: shouldShowNotificationBanner)
                .padding(.horizontal, Spacing.screenPadding)
                .padding(.bottom, Spacing.xxxxl)
                .readableContentWidth()
            }
            // Scroll-driven sticky header progress: fade begins
            // once the welcome card scrolls ~80pt out of view and
            // completes after another ~60pt — about a single finger
            // pan. Clamped 0…1 so the math behaves at the extremes.
            .onScrollGeometryChange(for: Double.self) { proxy in
                let raw = max(0, proxy.contentOffset.y - 80)
                return min(raw / 60, 1.0)
            } action: { _, newValue in
                stickyProgress = newValue
            }
            .background {
                TodayBackdrop(fade: $stickyProgress)
                    .ignoresSafeArea()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .solidTopScrollEdge()
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HomeStickyHeader(greeting: greeting, firstName: firstNameForSticky, progress: $stickyProgress)
                }
                // The same 30pt entry, in the same place, as Train,
                // Meals, Biology and Habits, so Profile doesn't jump in
                // size and position as the user switches tabs.
                ToolbarItem(placement: .topBarTrailing) { ProfileToolbarButton() }
            }
            .sheet(item: $selectedEntry) { entry in
                DoseLoggingSheet(
                    entry: entry,
                    lastInjectionSite: entry.lastInjectionSite(in: dataStore.entries)
                ) { actualDose, actualTime, site, notes in
                    dataStore.logDose(
                        entryId: entry.id,
                        actualDose: actualDose,
                        actualTime: actualTime,
                        injectionSite: site,
                        notes: notes
                    )
                }
                .liquidGlassPresentation()
            }
            .sheet(isPresented: $showProgress) {
                AtlasProgressView()
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .sheet(isPresented: $showResearchAssistant) {
                AIResearchView()
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            // One save per editing session rather than one per drag.
            .sheet(isPresented: $showEditToday, onDismiss: { dataStore.persistProfile() }) {
                EditTodaySheet(layout: todayLayoutBinding, note: editTodayNote)
                    .liquidGlassPresentation()
            }
            .sheet(isPresented: $showMinimumDay) {
                MinimumDaySheet(todaySteps: steps(on: Date()))
            }
            // Stack-warning / stack-adjustment / paywall sheets
            // moved to ProtocolsStackHealthSection in Phase 34 —
            // their host cards live on the Protocols tab now, so
            // chaining the sheets there avoids a cross-tab modal
            // dance.
            .sheet(isPresented: $showGoalDateEditor) {
                GoalDateSheet()
                    .liquidGlassPresentation(detents: [.large])
            }
            .sheet(isPresented: $showTargetsEditor) {
                NutritionTargetsEditor(
                    initial: dataStore.profile.nutritionTargets ?? .zero,
                    bodyMetrics: dataStore.currentBodyMetrics,
                    goalRaw: dataStore.profile.primaryGoal,
                    savedPhase: dataStore.profile.dietPhase,
                    expenditure: dataStore.expenditureEstimate(),
                    adaptive: dataStore.adaptiveTargetsSetting,
                    checklistGoals: dataStore.profile.checklistGoalsOrDefault,
                    onSave: { targets, adaptive, goals, phase in
                        dataStore.updateNutritionTargets(targets, adaptive: adaptive, checklistGoals: goals, dietPhase: phase)
                        showTargetsEditor = false
                    },
                    onCancel: { showTargetsEditor = false }
                )
                .liquidGlassPresentation()
            }
            .sheet(item: $completionPrompt) { item in
                CycleCompletionPromptSheet(
                    proto: item.proto,
                    daysPastEnd: item.daysPastEnd,
                    onMarkComplete: {
                        dataStore.updateProtocolStatus(id: item.proto.id, to: .completed)
                        CycleCompletionService.shared.markAutoCompleted(item.proto)
                        completionPromptResolved = true
                        completionPrompt = nil
                    },
                    onExtend: {
                        // Extending the cycle pushes `endDate` out,
                        // so `pendingCompletion` naturally stops
                        // returning this protocol until the new
                        // window expires — no suppression marker
                        // needed. Calling `markAutoCompleted` here
                        // (the previous behaviour) shared a key with
                        // the now-extended cycle (same id + same
                        // startDate) and permanently silenced the
                        // prompt for every future end-of-cycle on
                        // this protocol. Clear the dismiss counter
                        // instead so subsequent dismissals on the
                        // extended cycle start from zero.
                        CycleCompletionService.shared.resetDismissals(for: item.proto)
                        dataStore.extendProtocol(id: item.proto.id, byWeeks: 2)
                        completionPromptResolved = true
                        completionPrompt = nil
                    },
                    onStartNewCycle: {
                        // Mark BEFORE restarting so the suppression key
                        // is recorded against the pre-restart startDate
                        // (the cycle that actually ended).
                        CycleCompletionService.shared.markAutoCompleted(item.proto)
                        dataStore.restartProtocol(id: item.proto.id)
                        completionPromptResolved = true
                        completionPrompt = nil
                    },
                    onDismiss: { completionPrompt = nil }
                )
                .liquidGlassPresentation(detents: [.medium, .large])
                .onDisappear {
                    if !completionPromptResolved {
                        CycleCompletionService.shared.recordDismissal(for: item.proto)
                    }
                    completionPromptResolved = false
                }
            }
            .overlay(alignment: .top) {
                // Bevel-style sync-complete pill. The toast manages
                // its own auto-dismiss timer (2.4s) so we just bind
                // the visibility flag and forget about it.
                VStack(spacing: Spacing.xs) {
                    SyncToast(isShowing: $showSyncToast)
                    WaterLogToast(
                        isShowing: $showWaterToast,
                        message: waterToastMessage,
                        detail: waterToastDetail,
                        progress: todayWaterProgress,
                        startProgress: waterToastStartProgress,
                        undoAmount: nextWaterUndoAmount,
                        onUndo: undoWaterGlass,
                        presentationID: waterToastID
                    )
                    HabitTapUndoToast(lastTap: $lastHabitTap)
                    SyncToast(
                        isShowing: $showRoutineTickToast,
                        message: routineTick?.message ?? "",
                        autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                        action: .init(label: "Undo", perform: undoRoutineTick),
                        presentationID: routineTickToastID
                    )
                    SyncToast(
                        isShowing: $showPrepBoxToast,
                        message: prepBoxToastMessage,
                        autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                        action: .init(label: "Undo", perform: undoPrepBox),
                        presentationID: prepBoxToastID
                    )
                    SyncToast(
                        isShowing: $showSkipToast,
                        message: "Rest day today",
                        autoDismissAfter: AppAnimation.logSuccessAutoCloseDelay,
                        action: .init(label: "Undo", perform: undoSkipTodaysTraining),
                        presentationID: skipToastID
                    )
                    FastMealOfferToast(tab: .today)
                }
                .padding(.top, Spacing.sm)
            }
            // Recompute the derived Today models once per store mutation.
            // `.task(id:)` cancels and re-runs on each new revision, and fires
            // once on first appear, which covers the initial population too.
            .task(id: DerivedKey(revision: dataStore.revision, dayOffset: dayOffset)) {
                refreshDerived()
            }
            .onChange(of: NowInputReader.sourcesKey) { refreshDerived() }
            // Refetch steps for a newly browsed day and once Health connects.
            // Today's count keeps moving while the screen stays open, so it
            // is re-read every few minutes; past days are final.
            .task(id: StepsKey(dayOffset: dayOffset, healthConnected: dataStore.profile.healthConnected)) {
                await refreshSteps()
                while dayOffset == 0, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(StepGoalEngine.liveRefreshSeconds))
                    guard !Task.isCancelled, scenePhase == .active else { continue }
                    await refreshSteps(recentOnly: true)
                    // Energy drains by the minute, so the ring follows.
                    await refreshHeroSnapshot()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { backgroundedAt = Date() }
                guard phase == .active else { return }
                // A past day left open would keep habit and supplement
                // taps disabled as read-only.
                if TodayDayEngine.returnsToToday(backgroundedAt: backgroundedAt) { backToToday() }
                backgroundedAt = nil
                refreshForCurrentTime()
                // Re-checks a cycle prompt held back by a permission alert.
                checkCompletionPrompt()
                Task {
                    await dataStore.learnWorkHabits()
                    await WorkoutSessionService.shared.refreshReadiness()
                }
            }
            // The work hours follow the user's sleep, meals and workouts.
            // Readiness is read here too, so the Now card's lighter day
            // knows about low recovery before any workout starts.
            .task {
                await dataStore.learnWorkHabits()
                await WorkoutSessionService.shared.refreshReadiness()
            }
            .onChange(of: appState.todayRequest) { dayOffset = 0 }
            .closesSheetsForRouting(isPresenting: isPresentingSheet, close: closeSheets)
            // Neither notification promises main-thread delivery.
            .onReceive(
                NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                    .receive(on: DispatchQueue.main)
            ) { _ in
                backToToday()
                refreshForCurrentTime()
                // Saturday → Sunday brings the recap in, Monday → Tuesday
                // takes it out.
                Task { await refreshWeeklyRecap() }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)
                    .receive(on: DispatchQueue.main)
            ) { _ in
                refreshForCurrentTime()
            }
            // Posted on the main actor once Health samples land.
            .onReceive(NotificationCenter.default.publisher(for: .healthSamplesDidChange)) { _ in
                refreshForCurrentTime()
                // New HRV or overnight vitals can change today's lighter day.
                Task { await WorkoutSessionService.shared.refreshReadiness() }
            }
            // The coaching copy reads recovery + sleep off the hero snapshot,
            // so it has to re-pick when that lands (it arrives async, after
            // the first `refreshDerived()`).
            .onChange(of: heroSnapshot) { _, _ in
                // A past day's plan isn't today's, and its coaching is hidden.
                guard isViewingToday else { return }
                let plan = derived.plan ?? DailyScheduleEngine.plan(for: dataStore.todayEntries)
                let reason = buildPrimaryReason(plan: plan, habits: derived.habits)
                let facts = coachingFacts(for: reason)
                AppAnimation.with(AppAnimation.springSmooth) {
                    derived.primaryReason = reason
                    derived.coachingFacts = facts
                }
            }
            .onAppear {
                checkCompletionPrompt()
                consumePendingDoseDeepLink()
                consumeWeeklyDeepLink()
                consumeCloseDayDeepLink()
                Task { await refreshWeeklyRecap() }
                Task { await refreshHeroSnapshot() }
                Task { await refreshHealthRange() }
                Task { await refreshCheckInSleep() }
                Task { await refreshRecentNights() }
            }
            .onChange(of: notificationService.lastReport.droppedProtocolIDs) { _, _ in
                notificationBannerDismissed = false
            }
            .onChange(of: appState.pendingDoseLogEntryId) { _, _ in
                consumePendingDoseDeepLink()
            }
            .onChange(of: appState.pendingWeeklyRecap) { _, _ in
                consumeWeeklyDeepLink()
            }
            .onChange(of: appState.pendingCloseDay) { _, _ in
                consumeCloseDayDeepLink()
            }
            .onChange(of: appState.pendingWaterToast, initial: true) { _, _ in
                consumePendingWaterToast()
            }
            .navigationDestination(item: $detailWeekStart) { weekStart in
                if let binding = bindingForWeeklySummary(weekStart: weekStart) {
                    // Refresh only regenerates the current week, so an
                    // older recap opened by deep link gets no button
                    // rather than one that overwrites a different week.
                    WeeklySummaryDetailView(
                        summary: binding,
                        onRefresh: isCurrentWeek(weekStart)
                            ? { await loadWeeklySummary(forceRefresh: true) }
                            : nil,
                        // The check-in is about the last seven days, so it
                        // belongs only on this week's recap.
                        checkIn: isCurrentWeek(weekStart) ? weeklyCheckIn : nil,
                        unit: dataStore.profile.bodyMetrics.unit
                    )
                } else {
                    // The summary was deleted between push and render —
                    // show a real empty state instead of a blank
                    // pushed screen with only a back button.
                    EmptyStateView(
                        icon: "calendar.badge.exclamationmark",
                        title: "Recap unavailable",
                        message: "This weekly recap is no longer available."
                    )
                }
            }
            // Every other way into the scanner opens on the time of day.
            .sheet(item: $quickLogAction, onDismiss: { nowMealCategory = nil }, content: quickLogSheet)
            .sheet(item: $heroDetailKind) { item in
                HeroMetricDetailSheet(
                    kind: item.kind,
                    snapshot: heroSnapshot,
                    context: .init(
                        recoveryComponents: heroSnapshot.recoveryComponents,
                        lastSleepHours: heroSnapshot.lastSleepHours,
                        sleepTargetHours: RecoveryScoreEngine.sleepTargetHours(dataStore.profile.workSchedule)
                    ),
                    onConnectHealth: connectHealth
                )
                .environment(dataStore)
                .environment(appState)
                .liquidGlassPresentation()
            }
            .dailyCheckInSheet(isPresented: $showCheckIn)
            // The builder opens once this sheet is gone: Train presenting
            // its sheet while this one still dismisses would be dropped.
            .sheet(item: $dayPlanSheet, onDismiss: openPlannedBuilder) { item in
                DayPlanSheet(
                    reason: item.reason,
                    runs: item.runs,
                    welcomeBack: item.welcomeBack,
                    onNotToday: skipTodaysTraining,
                    onShortVersion: shortVersionAction(for: item.reason),
                    onBuild: { target in dayPlanBuildFocus = target }
                )
            }
            .sheet(isPresented: $showWeightSheet) {
                LogWeightSheet()
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .sheet(isPresented: $showSupplements) {
                SupplementsSheet()
                    .environment(dataStore)
                    .liquidGlassPresentation()
            }
            .sheet(isPresented: $showQuickLogSheet) {
                QuickLogMenuSheet(
                    nextDose: dataStore.nextDose,
                    onSnapMeal: { startQuickLog(.meal) },
                    onLogNextDose: { startQuickLog(.dose(dataStore.nextDose)) }
                )
            }
            }   // closes ScrollViewReader
        }
    }

    // MARK: - Sections

    private var todayLayoutBinding: Binding<TodayLayout> {
        Binding(
            get: { dataStore.profile.todayLayout },
            set: { dataStore.profile.todayLayout = $0 }
        )
    }

    /// A section renders when the browsed day has something for it —
    /// live, today-only sections drop out on a past day.
    @ViewBuilder
    private func todaySection(_ section: TodaySection, appearIndex: Int, proxy: ScrollViewProxy) -> some View {
        if shows(section.dayEngineSection) {
            todaySectionContent(section, appearIndex: appearIndex, proxy: proxy)
        }
    }

    @ViewBuilder
    private func todaySectionContent(_ section: TodaySection, appearIndex: Int, proxy: ScrollViewProxy) -> some View {
        switch section {
        case .atAGlance: atAGlanceSection(appearIndex: appearIndex)
        case .coaching: coachingSection(appearIndex: appearIndex, proxy: proxy)
        case .weeklyRecap: weeklyRecapSection(appearIndex: appearIndex)
        case .habits: habitsSection(appearIndex: appearIndex)
        case .checklist: checklistSection(appearIndex: appearIndex)
        case .doses: dosesSection
        case .wellness: wellnessSection
        case .movement: movementSection
        case .steps: stepsSection
        case .overview: overviewSection(proxy: proxy)
        case .momentum: momentumSection
        case .explore: exploreSection
        case .timeline: timelineSection(proxy: proxy)
        case .healthMonitor: healthMonitorSection
        }
    }

    /// PRIMARY STATUS. Hide the adherence/recovery/sleep trio for a
    /// brand-new user with no protocols and no Health connection — all
    /// zeros read as failure (roadmap day-0). They lead with the habit
    /// hero; the trio's footer offers Connect Health.
    @ViewBuilder
    private func atAGlanceSection(appearIndex: Int) -> some View {
        if showsAtAGlance {
            VStack(spacing: Spacing.sm) {
                HomeSectionHeader(title: "At a glance", marked: true)

                // Bevel-style hero trio — Training days / Recovery /
                // Sleep. Three at-a-glance numbers mapping to the
                // user's mental model from Whoop / Oura / Bevel.
                HeroMetricTrio(
                    snapshot: heroSnapshot,
                    onTapRing: { kind in
                        Haptics.impact(.light)
                        heroDetailKind = HeroDetailItem(kind: kind)
                    },
                    onConnectHealth: connectHealth,
                    workoutsDone: derived.workoutsThisWeek,
                    workoutsTarget: weeklyTrainingTarget,
                    onTapWorkouts: {
                        Haptics.impact(.light)
                        appState.selectedTab = .train
                    },
                    isLoading: isHeroLoading
                )
            }
            .sectionAppear(index: appearIndex)
        }
    }

    /// PRIMARY RECOMMENDATION — the one thing `PrimaryReasonEngine`
    /// ranked highest across recovery/sleep coaching, today's dose plan,
    /// habits due, and a freshly-changed weekly review. Same single-card
    /// discipline Bevel uses ("Excellent recovery, push today" / "Short
    /// sleep, cap intensity") — just reconciled across more signals
    /// than coaching alone used to see.
    @ViewBuilder
    private func coachingSection(appearIndex: Int, proxy: ScrollViewProxy) -> some View {
        if let reason = derived.primaryReason, !restatesDoseCard(reason) {
            // Keyed on the title so a new recommendation
            // cross-fades in rather than swapping text in place.
            CoachingCard(
                message: reason.message,
                rephrasedBody: morningBrief(for: reason.message)
                    ?? derived.coachingFacts.flatMap { summaryService.text(for: $0) },
                onAction: isViewingToday ? { handleCoachingAction($0, proxy: proxy) } : nil
            )
                .id(reason.message.title)
                .accessibilityIdentifier("coaching-card")
                .transition(.opacity.combined(with: .scale(0.98)))
                .sectionAppear(index: appearIndex)
                .task(id: derived.coachingFacts) {
                    if let facts = derived.coachingFacts { await summaryService.prepare(facts) }
                }
        }
    }

    @ViewBuilder
    private func weeklyRecapSection(appearIndex: Int) -> some View {
        if let weeklyState = weeklySummaryState,
           WeeklySummaryService.shared.isAvailable(profile: dataStore.profile),
           shouldShowWeeklyRecapOnToday {
            WeeklySummaryHeroCard(
                state: weeklyState,
                onTap: {
                    if case .ready(let summary) = weeklyState {
                        detailWeekStart = summary.weekStart
                    }
                },
                onRetry: { Task { await loadWeeklySummary(forceRefresh: true) } }
            )
            .sectionAppear(index: appearIndex)
        }
        if let weeklyCheckIn, showsWeeklyCheckIn(on: Date()) {
            WeeklyCheckInCard(
                checkIn: weeklyCheckIn,
                unit: dataStore.profile.bodyMetrics.unit,
                onLogWeight: { showWeightSheet = true },
                planInputs: dataStore.weeklyPlanInputs()
            )
            .transition(.opacity.combined(with: .scale(0.98)))
            .sectionAppear(index: appearIndex)
        }
    }

    /// PRIMARY ACTION — today's habits, the daily completion ring, and
    /// the active streak. Per-habit summary work is snapshotted off-body
    /// inside the component (audit A6).
    /// A past day drops the empty-state CTA — there's nothing to record
    /// for a day before any habit.
    @ViewBuilder
    private func habitsSection(appearIndex: Int) -> some View {
        if isViewingToday || !dataStore.activeHabits.isEmpty {
            collapsible(.habits) {
                TodayHabitsHero(snapshot: derived.habits, day: isViewingToday ? nil : selectedDay,
                                lastHabitTap: $lastHabitTap)
            }
            .sectionAppear(index: appearIndex)
            .id(TodaySection.habits)
        }
    }

    /// The day's logging loop in one card — every open row is also the
    /// shortcut that closes it. A past day gets the record without the
    /// shortcuts.
    @ViewBuilder
    private func checklistSection(appearIndex: Int) -> some View {
        if let checklist = shownChecklist {
            collapsible(.checklist) {
                TodayChecklistCard(
                    state: checklist,
                    unit: dataStore.profile.bodyMetrics.unit,
                    onAction: checklistAction,
                    dayTitle: pastDayTitle,
                    supplements: derived.supplements,
                    onToggleSupplement: supplementToggle,
                    onManageSupplements: supplementManager
                )
            }
            .sectionAppear(index: appearIndex)
        }
    }

    /// Checklist rows whose own card is on screen: the Training card
    /// answers "trained today?" and the Steps card owns the step count,
    /// so the checklist keeps only what nothing else on Today asks.
    private var shownChecklist: TodayChecklistEngine.State? {
        guard var checklist = derived.checklist else { return nil }
        if rendersAnchor(.movement) { checklist.coveredElsewhere.insert(.training) }
        if rendersAnchor(.steps) { checklist.coveredElsewhere.insert(.steps) }
        return checklist
    }

    /// `content` as one quiet row once `section` is done for today, and
    /// in full again after a tap.
    private func collapsible<Content: View>(
        _ section: TodaySection,
        @ViewBuilder content: () -> Content
    ) -> DoneCollapsible<Content> {
        DoneCollapsible(
            done: isViewingToday ? TodayDoneEngine.done(section, in: doneInput) : nil,
            isExpanded: Binding(
                get: { doneExpansion.isExpanded(section, now: Date(), calendar: .current) },
                set: { if $0 { doneExpansion.expand(section, now: Date(), calendar: .current) } }
            ),
            content: content
        )
    }

    private var doneInput: TodayDoneEngine.Input {
        TodayDoneEngine.Input(
            checkIn: dataStore.outcome(),
            sessions: derived.workoutSummary.count,
            trainingMinutes: derived.workoutSummary.minutes,
            trainedInHealth: dataStore.trainedInHealth(on: Date()),
            steps: derived.checklist?.steps,
            stepGoal: derived.checklist?.stepGoal ?? 0,
            checklist: shownChecklist,
            supplementsTaken: derived.supplements.filter(\.isTaken).count,
            supplementsTotal: derived.supplements.count,
            habitsDue: derived.habits.dueCount,
            habitsDone: derived.habits.doneCount
        )
    }

    /// The ONE place doses appear on Today — the overview card and the
    /// timeline leave them out. The header's Manage button is the
    /// labeled Library entry that replaced the removed cycle pill.
    @ViewBuilder
    private var dosesSection: some View {
        if showsDoseSection, let plan = derived.plan, isViewingToday || plan.hasAny {
            VStack(spacing: Spacing.sm) {
                HomeSectionHeader(title: isViewingToday ? "Today's doses" : "Doses", marked: true) {
                    Button {
                        Haptics.impact(.light)
                        appState.pendingProtocolList = true
                        appState.showLibrary = true
                    } label: {
                        Text("Manage")
                            .font(AppFont.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(AppColor.accentPrimary)
                    }
                    .minimumHitArea()
                    .accessibilityLabel("Manage protocols")
                }

                if isViewingToday {
                    DailyPlanCard(
                        plan: plan,
                        hasActiveProtocols: !dataStore.activeProtocols.isEmpty,
                        onTapDose: { entry in selectedEntry = entry },
                        onToggleDose: toggleDose,
                        onAddProtocol: {
                            appState.pendingProtocolList = true
                            appState.showLibrary = true
                        }
                    )
                } else {
                    // Taken/pending as recorded; no toggles.
                    DailyPlanCard(plan: plan, hasActiveProtocols: !dataStore.activeProtocols.isEmpty)
                }
            }
            .id(TodaySection.doses)
            // No scroll reveal: a day's dose list runs taller than the
            // screen, so it never reached the fully-visible phase and sat
            // dimmed under the hero.
        }
    }

    /// The check-in sheet hangs off the screen (`showCheckIn`), not the
    /// card: saving collapses the card, which would tear down a sheet
    /// the card hosted mid-dismiss.
    private var wellnessSection: some View {
        collapsible(.wellness) {
            DailyCheckInCard(todayEntry: dataStore.outcome(), onTap: { showCheckIn = true })
        }
            .id(TodaySection.wellness)
            .scrollReveal()
    }

    private var movementSection: some View {
        collapsible(.movement) {
            HomeMovementSection(
                summary: derived.workoutSummary,
                isTrainingDay: derived.checklist?.isTrainingDay ?? true,
                trainedInHealth: isViewingToday && dataStore.trainedInHealth(on: selectedDay),
                isPastDay: !isViewingToday
            )
        }
        .id(TodaySection.movement)
        .scrollReveal()
    }

    /// The shown day's steps against the goal. Hidden without Health
    /// step data, like the checklist's steps row.
    @ViewBuilder
    private var stepsSection: some View {
        if let checklist = derived.checklist, let steps = checklist.steps {
            collapsible(.steps) {
                TodayStepsCard(steps: steps, goal: checklist.stepGoal, isPastDay: !isViewingToday)
            }
            .scrollReveal()
        }
    }

    /// Lifestyle overview: calorie / streak / check-in / water grid and
    /// the rotating insight.
    @ViewBuilder
    private func overviewSection(proxy: ScrollViewProxy) -> some View {
        if let overview = derived.overview, overview.hasAnySignal {
            // Headed like every other Today section, so the grid reads as
            // its own group rather than a stray card.
            VStack(spacing: Spacing.sm) {
                HomeSectionHeader(title: "Overview", marked: true)
                overviewCard(overview, proxy: proxy)
            }
            .scrollReveal()
        }
    }

    private func overviewCard(_ overview: TodayOverviewSnapshot, proxy: ScrollViewProxy) -> some View {
        TodayOverviewCard(
            snapshot: overview,
            onTapInsight: { insight in
                switch insight {
                case .latestLab:
                    appState.pendingLabsOpen = true
                    appState.selectedTab = .biology
                case .nudge(_, _, _, .setCalorieTarget):
                    showTargetsEditor = true
                case .nudge(_, _, _, .logMeal):
                    appState.selectedTab = .meals
                }
            },
            // Tiles log and route for today; a past day's tiles are a
            // read-only record.
            onTapTile: isViewingToday
                ? { tile in handleOverviewTile(tile, proxy: proxy) }
                : nil,
            isToday: isViewingToday
        )
    }

    /// Momentum — today's wins first, then the goal countdown for users
    /// who committed to a target date, and the earned Atlas Score (level /
    /// tier / progress). The wins live here rather than in a card of their
    /// own, so Today gains no section. The goal half is guarded so its
    /// header never sits alone when no goal date is set.
    @ViewBuilder
    private var momentumSection: some View {
        // Ticks each minute so "Close the day" joins at 19:00 even when
        // nothing else redraws Today.
        TimelineView(.everyMinute) { timeline in
            TodayWinsCard(
                context: derived.wins,
                weekPlan: derived.weekPlan,
                showsIfThen: showsIfThen(at: timeline.date),
                offersClose: WinsEngine.offersClose(minuteOfDay: winsMinute(at: timeline.date)),
                nudge: dayNudge(at: timeline.date),
                onCloseDay: { closeDayPrompt = CloseDayPrompt(sheet: makeCloseDaySheet()) }
            )
        }
        .scrollReveal()

        if GoalCountdownCard.isShown(goalDate: dataStore.profile.goalDate) {
            VStack(spacing: Spacing.sm) {
                HomeSectionHeader(title: "Your goal", marked: true)

                Button {
                    Haptics.impact(.light)
                    showGoalDateEditor = true
                } label: {
                    GoalCountdownCard(
                        goalDate: dataStore.profile.goalDate,
                        primaryGoal: dataStore.profile.primaryGoal,
                        startDate: dataStore.profile.program?.start(in: .current) ?? dataStore.profile.memberSince
                    )
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.98))
                .accessibilityHint("Changes or clears your goal date")
            }
            .scrollReveal()
        }

        if dataStore.momentum.score > 0 {
            AtlasScoreCard(onTap: { showProgress = true })
                .scrollReveal()
        }
    }

    /// The AI research chat's only other entry is an icon in the Library
    /// toolbar. Pro opens the chat; free users see the paywall for it
    /// from the root. Protocol tracking is an optional advanced feature,
    /// so with zero protocols its entry sits here with the other explore
    /// rows — still one labeled row, so the Library stays findable.
    @ViewBuilder
    private var exploreSection: some View {
        ResearchAssistantRow(isLocked: !StoreService.shared.isProUser) {
            if StoreService.shared.isProUser {
                showResearchAssistant = true
            } else {
                appState.presentedPaywall = .aiResearch
            }
        }
        .scrollReveal()

        if dataStore.protocols.isEmpty {
            ProtocolsDiscoverRow {
                appState.pendingProtocolList = true
                appState.showLibrary = true
            }
            .scrollReveal()
        }
    }

    /// Bevel-style chronological feed — meals, check-in and workouts
    /// merged into one sorted list (doses stay in their own section).
    /// Hides itself when the day has no events (a brand-new install
    /// before the first log).
    private func timelineSection(proxy: ScrollViewProxy) -> some View {
        TodayTimelineCard(
            events: derived.timeline,
            // A past day's rows stay display-only: Meals and Train open on
            // today, not the day being read.
            onTap: isViewingToday
                ? { event in handleTimelineTap(event, proxy: proxy) }
                : nil
        )
        .scrollReveal()
    }

    /// Bevel-style Health Monitor grid — HRV / RHR / Sleep with
    /// personal-range indicators. Hides individual cards (or the whole
    /// grid) when there's not enough HealthKit history to render a
    /// meaningful range.
    private var healthMonitorSection: some View {
        HealthMonitorGrid(snapshot: healthRange, unit: dataStore.profile.bodyMetrics.unit)
            .scrollReveal()
    }

    /// Edit Today's line under a section that renders nothing for this
    /// user yet, naming what it waits for.
    private func editTodayNote(_ section: TodaySection) -> String? {
        let health = dataStore.profile.healthConnected
        switch section {
        case .atAGlance where !showsAtAGlance:
            return String(localized: "Shows once you connect Apple Health or log a workout")
        case .doses where !showsDoseSection:
            return String(localized: "Shows once you add a protocol")
        case .steps where !health || stepBuckets.isEmpty:
            return String(localized: "Needs step data from Apple Health")
        case .weeklyRecap where !StoreService.shared.canAccessAIFeatures:
            return String(localized: "Needs Winday Pro")
        case .weeklyRecap where !WeeklySummaryService.shared.isAvailable(profile: dataStore.profile):
            return String(localized: "Turn on Weekly recap in Profile")
        case .weeklyRecap where !shouldShowWeeklyRecapOnToday:
            return String(localized: "Shows on Sundays and Mondays")
        case .overview where !(derived.overview?.hasAnySignal ?? false):
            return String(localized: "Shows once you log a meal, water or a check-in, or set a calorie target")
        case .timeline where derived.timeline.isEmpty:
            return String(localized: "Shows once you log a meal, check-in or workout")
        case .healthMonitor where !health:
            return String(localized: "Needs Apple Health")
        case .healthMonitor where healthRange.isEmpty:
            return String(localized: "Shows after a week of Apple Health data")
        default:
            return nil
        }
    }

    /// Opens "Edit today". Sits at the end of the scroll — the place a
    /// user who wants a different Today has just reached. Until it's
    /// first tapped, a line above it says where the sections that now
    /// start off went, so a returning user isn't left hunting for them.
    private var customizeTodayButton: some View {
        VStack(spacing: Spacing.sm) {
            Button {
                Haptics.impact(.light)
                showEditToday = true
            } label: {
                Label("Edit today", systemImage: "slider.horizontal.3")
                    .font(AppFont.chipText)
                    .foregroundStyle(AppColor.textSecondary)
                    .padding(.horizontal, Spacing.lg)
                    .frame(minHeight: Spacing.minimumHitTarget)
                    .glassControl(.capsule, interactive: false)
            }
            .buttonStyle(ScalePressStyle())
        }
    }

    // MARK: - Quick-log routing

    /// Scrolls Today to one of its sections.
    private func scroll(to section: TodaySection, proxy: ScrollViewProxy) {
        AppAnimation.with(AppAnimation.settle) {
            proxy.scrollTo(section, anchor: .top)
        }
    }

    /// The "+" log button: a one-row menu is just an extra tap, so with
    /// no dose pending it goes straight to the meal scanner.
    private func openQuickLog() {
        if dataStore.nextDose == nil {
            quickLogAction = .meal
        } else {
            showQuickLogSheet = true
        }
    }

    private func handleCoachingAction(_ action: CoachingMessageEngine.CoachingMessage.Action, proxy: ScrollViewProxy) {
        switch action {
        case .connectHealth:
            connectHealth()
        case .scrollToHabits:
            Haptics.impact(.light)
            show(.habits, proxy: proxy)
        case .scrollToDoses:
            Haptics.impact(.light)
            show(.doses, proxy: proxy)
        case .dismissForToday:
            Haptics.selection()
            KindLineReader.dismissSelfCompassion()
            refreshDerived()
        }
    }

    /// Scrolls to `section` when Today renders it. Edit Today can hide
    /// any of them, and then there's no anchor to scroll to, so the tap
    /// opens the same content where it lives instead.
    private func show(_ section: TodaySection, proxy: ScrollViewProxy) {
        if rendersAnchor(section) {
            doneExpansion.expand(section, now: Date(), calendar: .current)
            scroll(to: section, proxy: proxy)
            return
        }
        switch section {
        case .habits:
            appState.selectedTab = .habits
        case .doses:
            appState.pendingProtocolList = true
            appState.showLibrary = true
        case .wellness:
            showCheckIn = true
        default:
            break
        }
    }

    /// Whether `section`'s `.id` anchor is in the scroll: on in the
    /// user's layout, showing for the shown day, and — for doses — with
    /// a plan to show.
    private func rendersAnchor(_ section: TodaySection) -> Bool {
        guard dataStore.profile.todayLayout.visibleSections.contains(section),
              shows(section.dayEngineSection) else { return false }
        return section != .doses || showsDoseSection
    }

    private func backToToday() {
        AppAnimation.with(AppAnimation.springSnappy) { dayOffset = 0 }
    }

    /// Nil on a past day, which makes the checklist read-only.
    private var checklistAction: ((TodayChecklistEngine.Item) -> Void)? {
        guard isViewingToday else { return nil }
        return handleChecklistAction
    }

    /// Asks HealthKit directly from the trio's footer rather than
    /// sending the user to hunt for the Health row in Profile.
    private func connectHealth() {
        Haptics.impact(.light)
        Task { @MainActor in
            guard !dataStore.profile.healthConnected,
                  await dataStore.toggleHealthConnection() else { return }
            await refreshHeroSnapshot()
            await refreshHealthRange()
        }
    }

    private func handleOverviewTile(_ tile: TodayOverviewCard.Tile, proxy: ScrollViewProxy) {
        Haptics.impact(.light)
        switch tile {
        case .calories:
            if dataStore.profile.nutritionTargets == nil {
                showTargetsEditor = true
            } else {
                appState.selectedTab = .meals
            }
        case .minimumDay:
            showMinimumDay = true
        }
    }

    private func handleTimelineTap(_ event: TodayTimelineEvent, proxy: ScrollViewProxy) {
        Haptics.impact(.light)
        switch event.tint {
        case .meal:
            appState.selectedTab = .meals
        case .workout:
            appState.selectedTab = .train
        case .checkIn:
            show(.wellness, proxy: proxy)
        }
    }

    /// The dose row's one-tap check. A success haptic marks the dose
    /// taken; un-checking gets a soft tap.
    private func toggleDose(_ entry: ProtocolEntry) {
        if entry.completed { Haptics.impact(.soft) } else { Haptics.success() }
        AppAnimation.with(AppAnimation.springSnappy) { dataStore.toggleEntry(entry.id) }
    }

    /// Checks a supplement off for the shown day, so one taken but not
    /// ticked yesterday can still be logged. A past day only lists the
    /// supplements that already existed then.
    private var supplementToggle: (UUID) -> Void {
        toggleSupplement
    }

    private var supplementManager: (() -> Void)? {
        guard isViewingToday else { return nil }
        return { showSupplements = true }
    }

    /// The supplement row's one-tap check; the row plays the haptic.
    private func toggleSupplement(_ id: UUID) {
        AppAnimation.with(AppAnimation.springSnappy) { dataStore.toggleSupplement(id: id, on: selectedDay) }
    }

    // MARK: - Now card

    private func startableRoutines() -> [Routine] {
        RoutineStore.shared.routines.filter { !$0.exercises.isEmpty }
    }

    /// The wins card's clock; a `--wins-fixture` run sits at 21:00.
    private func winsMinute(at date: Date) -> Int {
        #if DEBUG
        if WinsFixture.isRequested { return WinsFixture.pinnedMinute }
        #endif
        return NowActionEngine.minuteOfDay(date)
    }

    /// The check-in sits on Today at the turn of the week; a
    /// `--weekly-plan-fixture` run shows it any day.
    private func showsWeeklyCheckIn(on date: Date) -> Bool {
        #if DEBUG
        if WeeklyPlanFixture.isRequested { return true }
        #endif
        return WeeklyCheckInEngine.isCheckInDay(date, calendar: .current)
    }

    /// The plan's if-then joins the wins card in the evening, or once
    /// today's work and the commute home are over.
    private func showsIfThen(at date: Date) -> Bool {
        #if DEBUG
        if WeeklyPlanFixture.isRequested { return true }
        #endif
        let afterWork = HabitAnchorEngine.minute(
            for: .afterWork(minutes: 0), on: date, work: dataStore.profile.workSchedule, calendar: .current
        )
        return WeeklyIntentionEngine.showsIfThen(minuteOfDay: NowActionEngine.minuteOfDay(date), afterWorkMinute: afterWork)
    }

    /// This week's plan counted from the week's workouts, meals, steps
    /// and nights.
    private func weekPlanProgress(now: Date) -> WeeklyIntentionEngine.Progress? {
        let calendar = Calendar.current
        guard let intention = WeeklyIntentionStore.shared.intention(forWeekOf: now, calendar: calendar) else { return nil }
        let facts = dataStore.weeklyPlanFacts(steps: stepBuckets, sleepStarts: recentNights.map(\.start))
        return WeeklyIntentionEngine.progress(intention, facts: facts, now: now, calendar: calendar)
    }

    private func asksOneGoodThing(on date: Date, calendar: Calendar) -> Bool {
        #if DEBUG
        if WinsFixture.isRequested { return true }
        #endif
        return WinsEngine.promptKind(for: date, calendar: calendar) == .oneGoodThing
    }

    /// Today's wins as facts the day already holds. A past day's card
    /// doesn't show, so it reads empty there.
    private func winsContext(
        checklist: TodayChecklistEngine.State,
        habits: HabitsHeroSnapshot,
        workoutDone: Bool,
        on day: Date
    ) -> WinsEngine.Context {
        guard isViewingToday else { return WinsEngine.Context() }
        let calendar = Calendar.current
        let consumption = dataStore.consumption(for: day)
        let targets = dataStore.nutritionTargets(on: day)
        let lastNight = recentNights.last(where: { calendar.isDate($0.end, inSameDayAs: day) })
        let plan = EveningClose.plan(for: day, calendar: calendar)
        var context = WinsEngine.Context()
        context.workoutDone = workoutDone
        // No workout today, no record set today: skips the fetch.
        context.personalRecordSet = workoutDone
            && WinsEngine.personalRecordSet(dataStore.personalRecordsForBackup(), on: day, calendar: calendar)
        context.proteinTargetHit = WinsEngine.proteinTargetHit(eatenG: consumption.proteinG, targetG: targets?.proteinG)
        context.caloriesInRange = WinsEngine.caloriesInRange(eaten: consumption.caloriesKcal, target: targets?.calories)
        context.waterTargetHit = checklist.tracksWater && checklist.isDone(.water)
        context.stepsTargetHit = checklist.steps != nil && checklist.isDone(.steps)
        context.inBedByPlan = WinsEngine.inBedByPlan(
            closedOn: plan?.closedOn, plannedBedtime: plan?.bedtimeMinute, sleepStart: lastNight?.start, calendar: calendar
        )
        context.firstMealLogged = !checklist.loggedMeals.isEmpty
        context.habitsDone = habits.items.filter(\.isCompleted).map { item in
            WinsEngine.Context.DoneHabit(id: item.habit.id, name: item.habit.name, systemImage: item.habit.iconSymbol)
        }
        // A rest or walk day suggests the walk, as the Now card does.
        context.workoutPlanned = checklist.isTrainingDay && sessionService.lighterDay?.advisesRest != true
        return context
    }

    /// Fridge boxes still good on `day`, soonest eat-by first, by name.
    private func freshBoxes(on day: Date) -> [CloseDaySheet.Option] {
        let prep = WeeklyPrepStore.shared
        return prep.freshBoxes(on: day)
            .compactMap { batch in
                prep.recipes[batch.recipeID].map { CloseDaySheet.Option(id: batch.id, name: $0.displayName(locale: locale)) }
            }
    }

    /// Tomorrow's likely answers: the rotation's next routine first, a
    /// rest day when tomorrow isn't a training day, the boxes still good
    /// tomorrow, and the last bedtime picked.
    private func makeCloseDaySheet() -> CloseDaySheet {
        let now = Date()
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let next = nextRoutine(on: tomorrow)
        let routines = ([next].compactMap { $0 } + startableRoutines().filter { $0.id != next?.id })
            .map { CloseDaySheet.Option(id: $0.id, name: $0.name) }
        // A new week starts its count again.
        let sameWeek = calendar.isDate(tomorrow, equalTo: now, toGranularity: .weekOfYear)
        let work = dataStore.profile.workSchedule
        // A paused day, or one whose work leaves no room for a session,
        // starts as rest.
        let pausedTomorrow = TodayChecklistEngine.isPaused(tomorrow, profile: dataStore.profile, calendar: calendar)
            && !InjuryEngine.trainsAround(dataStore.profile.routinePause)
        let trainingTomorrow = !pausedTomorrow
            && TodayChecklistEngine.isTrainingDay(
            preferences: dataStore.profile.trainingPreferences,
            trainedToday: false,
            weekTrainedDays: sameWeek ? derived.workoutsThisWeek : 0,
            now: tomorrow,
            calendar: calendar
        ) && WorkScheduleEngine.hasRoomToTrain(on: tomorrow, schedule: work?.planning(.training), calendar: calendar)
        let tomorrowShift = work?.shift(on: tomorrow, calendar: calendar)
        let sleepWork = work?.planning(.bedtime)
        // The bedtime the user set, else what they usually do before this
        // kind of day, else the last pick: a full night before work only
        // ever moves it earlier.
        let plannedBedtime = sleepWork.flatMap { work in
            work.bedtimeMinutes
                ?? work.usualBedtime(beforeWorkday: WorkLearningEngine.isWorkday(tomorrow, schedule: work, calendar: calendar))
        }
        let usualBedtime = plannedBedtime ?? EveningClose.stored().last?.bedtimeMinute ?? CloseDaySheet.usualBedtime
        let fullNight = WorkScheduleEngine.bedtime(
            before: sleepWork == nil ? nil : tomorrowShift,
            commute: work?.commuteMinutes ?? 0,
            latest: usualBedtime,
            sleep: sleepWork?.sleepNeed ?? WorkScheduleEngine.sleepMinutes,
            morning: sleepWork?.morningNeed ?? WorkScheduleEngine.morningMinutes
        ) ?? usualBedtime
        // Never while still at work or on the way home from tonight's shift.
        let tonightWork = WorkScheduleEngine.blocks(on: calendar.startOfDay(for: now), schedule: sleepWork, calendar: calendar)
        let bedtime = WorkScheduleEngine.bedtime(fullNight, after: tonightWork)
        // A short week moves it earlier too, but only from a bedtime the
        // user set or Atlas learned: one built on last night's pick would
        // ratchet earlier every evening.
        let catchUp = SleepDebtBedtimeEngine.isEnabled && plannedBedtime != nil
            ? SleepDebtBedtimeEngine.adjusted(
                bedtime: bedtime,
                debt: SleepDebtBedtimeEngine.debt(
                    nights: recentNights,
                    targetHours: RecoveryScoreEngine.sleepTargetHours(work),
                    now: now,
                    calendar: calendar
                ),
                tonight: WorkScheduleEngine.blocks(on: calendar.startOfDay(for: now), schedule: work, calendar: calendar)
            )
            : nil
        return CloseDaySheet(
            closedOn: now,
            routines: routines,
            tomorrowIsTrainingDay: trainingTomorrow,
            boxes: freshBoxes(on: calendar.date(byAdding: .hour, value: 12, to: tomorrow) ?? tomorrow),
            initial: EveningClose.closed(on: now),
            defaultBedtime: catchUp?.bedtime ?? bedtime,
            catchUp: catchUp,
            tomorrowShift: tomorrowShift,
            shortRestWake: sleepWork.flatMap { work in
                WorkScheduleEngine.shortRestWake(
                    today: work.shift(on: now, calendar: calendar), tomorrow: tomorrowShift,
                    commute: work.commuteMinutes, morning: work.morningNeed
                )
            },
            earliestBedtime: WorkScheduleEngine.earliestBedtime(after: tonightWork),
            tomorrowPlan: TomorrowPlanEngine.items(
                reminders: DailyReminderSettings.load(training: dataStore.profile.trainingPreferences),
                schedule: work,
                on: tomorrow,
                calendar: calendar
            ),
            wins: WinsEngine.wins(derived.wins, added: WinsJournalStore.shared.day(on: now)?.added ?? []),
            asksOneGoodThing: asksOneGoodThing(on: now, calendar: calendar),
            dayResult: { tomorrow, loggedEverything in
                recordDayResult(tomorrow: tomorrow, loggedEverything: loggedEverything)
            }
        ) { close in
            close.save()
            // A rest day picked for tomorrow drops its workout reminder;
            // tonight's bedtime reminder is planned with the daily ones,
            // and a picked bedtime moves the before-bed habits.
            Task {
                await DailyReminderScheduler.reconcile(dataStore: dataStore)
                await dataStore.rescheduleHabitReminders()
            }
        }
    }

    /// Scores the day just closed, keeps the result in the wins journal
    /// and banks its points. Nil on a paused or empty day, which closes as
    /// before.
    private func recordDayResult(tomorrow: DayReviewEngine.Tomorrow, loggedEverything: Bool?) -> DayResultView.Model? {
        let now = Date()
        let input = dayScoreInput(
            on: now,
            loggedEverything: loggedEverything,
            checklist: derived.checklist,
            workoutDone: derived.wins.workoutDone
        )
        guard var result = DayScoreEngine.result(input) else { return nil }
        let journal = WinsJournalStore.shared
        let previous = journal.results(before: now, count: 6)
        let lastWeek = journal.results(before: now, count: 7).compactMap { $0?.score }
        let comparison = DayScoreEngine.comparison(score: result.score, earlier: journal.scores(before: now), lastWeek: lastWeek)
        result.closedAt = now
        let isNewComeback = journal.day(on: now)?.comebackPoints == nil
            && DayScoreEngine.isComeback(today: now, lastClosed: journal.lastClosedDay(before: now), calendar: .current)
        if isNewComeback { journal.setComeback(points: DayScoreEngine.comebackPoints, on: now) }
        journal.setDayResult(result, on: now)
        let banked = dataStore.bankClosedDay(bonus: isNewComeback ? DayScoreEngine.comebackPoints : 0)
        let level = MomentumEngine.level(for: banked.after)
        let crossed = level > MomentumEngine.level(for: banked.before)
        let wins = WinsEngine.wins(derived.wins, added: journal.day(on: now)?.added ?? []).map(\.title)
        var picks = tomorrow
        picks.weeklyIfThen = WeeklyIntentionEngine.tomorrowsIfThen(WeeklyIntentionStore.shared.intentions, now: now, calendar: .current)
        return DayResultView.Model(
            result: result,
            comparison: comparison,
            review: DayReviewEngine.review(today: result, previous: previous, wins: wins, tomorrow: picks),
            levelUp: crossed ? DayResultView.LevelUp(points: banked.closeAdded, level: level) : nil,
            comebackPoints: journal.day(on: now)?.comebackPoints
        )
    }

    /// "+8 to 70: a protein shake" in the evening of a day still open.
    private func dayNudge(at date: Date) -> DayScoreEngine.Nudge? {
        guard let input = derived.dayInput, EveningClose.closed(on: date) == nil else { return nil }
        return DayScoreEngine.nudge(input, minuteOfDay: winsMinute(at: date))
    }

    /// The day's facts for its result, read fresh so habits answered in
    /// the close count.
    private func dayScoreInput(
        on day: Date,
        loggedEverything: Bool?,
        checklist: TodayChecklistEngine.State?,
        workoutDone: Bool
    ) -> DayScoreEngine.Input {
        let calendar = Calendar.current
        let profile = dataStore.profile
        let consumption = dataStore.consumption(for: day)
        let habits = HabitsHeroSnapshot.build(
            activeHabits: dataStore.activeHabits,
            entries: profile.habitEntries,
            frozenDayKeys: profile.streakFreezeDays,
            pausedDayKeys: dataStore.pausedDayKeys,
            on: day
        )
        let doses = dataStore.todayEntries
        var input = DayScoreEngine.Input()
        input.isPaused = TodayChecklistEngine.isPaused(day, profile: profile, calendar: calendar)
        input.workoutDone = workoutDone
        input.workoutPlanned = checklist?.isTrainingDay ?? false
        // A rest or walk day from raised overnight readings is a rest day
        // too: resting as asked never costs the Move part.
        input.plannedRest = EveningClose.plannedRest(for: day, calendar: calendar) == true
            || (calendar.isDateInToday(day) && sessionService.lighterDay?.advisesRest == true)
        input.steps = checklist?.steps
        input.stepGoal = checklist?.stepGoal ?? StepGoalEngine.defaultGoal
        input.proteinEatenG = consumption.proteinG
        input.proteinTargetG = profile.nutritionTargets?.proteinG
        input.caloriesEaten = consumption.caloriesKcal
        input.calorieTarget = dataStore.nutritionTargets(on: day)?.calories
        input.mealsLogged = checklist?.loggedMeals.count ?? 0
        input.loggedEverything = loggedEverything
        input.bedtimeMinutesLate = lastNightBedtimeMinutesLate(on: day, calendar: calendar)
        input.habitsDue = habits.dueCount
        input.habitsDone = habits.doneCount
        input.dosesDue = doses.count
        input.dosesDone = doses.filter(\.completed).count
        input.checkIn = checkInState(on: day, input: input)
        return input
    }

    /// The check-in as the minimum day judges it, from facts already
    /// read; `.unmeasured` when the user's minimum doesn't include it.
    private func checkInState(on day: Date, input: DayScoreEngine.Input) -> MinimumDayEngine.PartState {
        guard dataStore.minimumDay.parts.contains(.checkIn) else { return .unmeasured }
        let facts = MinimumDayEngine.DayInput(
            mealsLogged: input.mealsLogged,
            proteinG: input.proteinEatenG,
            proteinTargetG: input.proteinTargetG,
            steps: input.steps,
            checkedIn: dataStore.outcome(for: day) != nil
        )
        return MinimumDayEngine.state(of: .checkIn, in: facts)
    }

    /// Last night's sleep start against the bedtime picked at its close.
    private func lastNightBedtimeMinutesLate(on day: Date, calendar: Calendar) -> Int? {
        guard let plan = EveningClose.plan(for: day, calendar: calendar) else { return nil }
        let lastNight = recentNights.last(where: { calendar.isDate($0.end, inSameDayAs: day) })
        return DayScoreEngine.bedtimeMinutesLate(
            planned: WinsEngine.plannedBedtimeDate(closedOn: plan.closedOn, minute: plan.bedtimeMinute, calendar: calendar),
            sleepStart: lastNight?.start
        )
    }

    /// The routine suggested for `day`: the same pick, from the same
    /// cached history, as Train's start button.
    private func nextRoutine(on day: Date) -> Routine? {
        let routine = TrainOverviewView.suggestedRoutine(from: RoutineStore.shared.routines, history: dataStore.finishedWorkoutHistory(), on: day)
        guard let routine, !TrainOverviewView.hitsInjury(routine, pause: dataStore.profile.routinePause, now: day, calendar: .current) else { return nil }
        return routine
    }

    private func handleNowAction(_ kind: NowActionEngine.Kind) {
        switch kind {
        case .resumeWorkout:
            appState.selectedTab = .train
        case .breathe:
            showsBreathing = true
        case .carryOver(let text):
            Haptics.success()
            CarryOverNote.markDone()
            showRoutineTick(RoutineTick(kind: .carryOver(text), day: Date(), message: "Ticked off"))
        case .eatNow(let box):
            if box == nil { openMealScan(.lunch) } else { eatPrepBox(as: .lunch) }
        case .meal(let category, let box, _, _):
            if box == nil { openMealScan(category) } else { eatPrepBox(as: category) }
        case .beforeLeaving(let box, _):
            // Packing isn't eating: the box is logged when lunch is.
            if box == nil { openMealScan(nil) } else {
                Haptics.success()
                PackedBox.markPacked(on: Date())
            }
        case .protein:
            openMealScan(nil)
        case .weighIn:
            showWeightSheet = true
        case .checkIn:
            showCheckIn = true
        case .dose(_, let entryID):
            selectedEntry = dataStore.todayEntries.first { $0.id == entryID }
        case .workout(_, .illnessRest?):
            // A rest or walk day has no session to build.
            showWhy(kind)
        case .workout(_, _?):
            // A lighter day opens the session builder, which offers the
            // short length itself. Calisthenics only starts its own
            // session instead: it already drops the levers on a lighter day.
            if let preferences = calisthenicsOnly {
                if sessionService.activeSession == nil {
                    CalisthenicsStart.start(preferences, history: dataStore.finishedWorkoutHistory(), dataStore: dataStore)
                }
            } else {
                appState.pendingSessionBuilder = true
            }
            appState.selectedTab = .train
        case .dayPlan(.calisthenics):
            // Starts the session the Train card's Start would; "Why?"
            // under the row explains it.
            if sessionService.activeSession == nil,
               let preferences = dataStore.profile.trainingPreferences?.calisthenics, preferences.enabled {
                CalisthenicsStart.start(preferences, history: dataStore.finishedWorkoutHistory(), dataStore: dataStore)
            }
            appState.selectedTab = .train
        case .dayPlan(let plan):
            // The runs are read once, here, so the sheet lists the ones
            // the card was sized from even if Health updates under it.
            dayPlanSheet = DayPlanItem(
                reason: .plan(plan),
                runs: RunPlanEngine.suggestion(from: dataStore.recentRunsAndRides ?? [], now: .now)?.recent ?? [],
                welcomeBack: welcomeBack(for: .plan(plan))
            )
        case .workout(let shown, nil):
            // Starts exactly the routine the card named, looked up by id.
            // "Plan today's workout" opens the session builder, as the
            // lighter-day row does; a routine since deleted or emptied
            // only opens Train.
            if shown == nil {
                appState.pendingSessionBuilder = true
            } else if sessionService.activeSession == nil,
               let id = shown?.id,
               let routine = RoutineStore.shared.routines.first(where: { $0.id == id && !$0.exercises.isEmpty }) {
                RoutineStore.shared.startWorkout(from: routine)
            }
            appState.selectedTab = .train
        case .water:
            logWaterGlass()
        case .closeDay:
            closeDayPrompt = CloseDayPrompt(sheet: makeCloseDaySheet())
        case .bedtime:
            // Off the card, and the reminder still to ring goes with it.
            BedtimeReminderScheduler.goingToBed()
        case .deloadAhead:
            // Train carries the same heads-up with the week card.
            appState.selectedTab = .train
        case .milestone(let day):
            milestoneReview = MilestoneReviewSheet.Prompt(day: day)
        case .supplements(let ids, _, _):
            takeSupplements(ids)
        case .goal:
            // The sitting happens outside the app; Goals logs it.
            appState.pendingGoalsPage = true
            appState.selectedTab = .habits
        case .habit(_, _, true):
            // A count needs a number: Habits takes it.
            appState.selectedTab = .habits
        case .habit(let id, _, false):
            tickHabit(id)
        }
    }

    /// Checks off the supplements the row named, as their reminder's Done
    /// does. A toast offers Undo for the ones this tap checked off.
    private func takeSupplements(_ ids: [UUID]) {
        let now = Date()
        let taken = dataStore.profile.supplements
            .filter { ids.contains($0.id) && !SupplementEngine.isTaken($0, on: now, calendar: .current) }
            .map(\.id)
        for id in taken {
            dataStore.toggleSupplement(id: id, on: now)
        }
        Haptics.success()
        Task { await DailyReminderScheduler.reconcile(dataStore: dataStore) }
        guard !taken.isEmpty else { return }
        showRoutineTick(RoutineTick(kind: .supplements(taken), day: now, message: "Supplements taken"))
    }

    /// Ticks the row's yes/no habit off for today, never un-ticking one
    /// done since the row was built. A toast offers Undo.
    private func tickHabit(_ id: UUID) {
        let now = Date()
        guard let habit = dataStore.activeHabits.first(where: { $0.id == id }),
              !HabitsService.summary(for: habit, entries: dataStore.profile.habitEntries, on: now).isCompletedToday
        else { return }
        dataStore.toggleHabitEntry(habitId: id, on: now)
        Haptics.success()
        Task { await dataStore.rescheduleHabitReminders() }
        showRoutineTick(RoutineTick(
            kind: .habit(id),
            day: now,
            message: LocalizedStringResource("Checked off \(habit.name)", comment: "Toast after ticking a habit from Today's Now card, e.g. Checked off Read")
        ))
    }

    private func showRoutineTick(_ tick: RoutineTick) {
        routineTick = tick
        routineTickToastID += 1
        showRoutineTickToast = true
    }

    /// Takes the Now card's last tick back, on the day it was made.
    private func undoRoutineTick() {
        guard let tick = routineTick else { return }
        routineTick = nil
        switch tick.kind {
        case .supplements(let ids):
            for supplement in dataStore.profile.supplements
            where ids.contains(supplement.id) && SupplementEngine.isTaken(supplement, on: tick.day, calendar: .current) {
                dataStore.toggleSupplement(id: supplement.id, on: tick.day)
            }
            Task { await DailyReminderScheduler.reconcile(dataStore: dataStore) }
        case .habit(let id):
            guard let habit = dataStore.activeHabits.first(where: { $0.id == id }),
                  HabitsService.summary(for: habit, entries: dataStore.profile.habitEntries, on: tick.day).isCompletedToday
            else { return }
            dataStore.toggleHabitEntry(habitId: id, on: tick.day)
            Task { await dataStore.rescheduleHabitReminders() }
        case .carryOver(let text):
            CarryOverNote.restore(text, on: tick.day)
        }
        Haptics.impact(.light)
    }

    /// The return ramp easing the loads, for the welcome line.
    private func welcomeBack(for reason: TrainingWhyEngine.Reason) -> ReturnRampEngine.Ramp? {
        #if DEBUG
        if let days = DayPlanFixture.welcomeBackDays { return ReturnRampEngine.Ramp(step: .firstWeek, daysOff: days) }
        #endif
        return TrainingWhyEngine.welcomeBack(
            workoutDays: dataStore.finishedWorkoutHistory().map(\.dayAnchor),
            pause: dataStore.profile.routinePause,
            autoProgression: dataStore.profile.trainingPreferences?.autoProgression ?? true,
            reason: reason,
            now: .now,
            calendar: .current
        )
    }

    /// A lighter-day or routine row's reason, read once at the tap.
    private func showWhy(_ kind: NowActionEngine.Kind) {
        guard let reason = NowInputReader.why(for: kind, dataStore: dataStore) else { return }
        dayPlanSheet = DayPlanItem(reason: reason, runs: [], welcomeBack: welcomeBack(for: reason))
    }

    /// The row named a prep box, so the tap eats it, with Undo, instead
    /// of photographing a dish Atlas already knows. A box gone since the
    /// card was planned opens the scanner instead.
    private func eatPrepBox(as category: MealCategory) {
        guard let entry = WeeklyPrepStore.shared.eatPlannedBox(as: category, into: dataStore, locale: locale) else {
            openMealScan(category)
            return
        }
        Haptics.success()
        prepBoxMealID = entry.id
        prepBoxToastMessage = LocalizedStringResource("Logged to \(entry.category.displayName)")
        prepBoxToastID += 1
        showPrepBoxToast = true
    }

    /// Deleting the meal puts its box back in the fridge.
    private func undoPrepBox() {
        guard let id = prepBoxMealID else { return }
        prepBoxMealID = nil
        dataStore.unlogMealEntry(id: id)
        Haptics.impact(.light)
    }

    private func openMealScan(_ category: MealCategory?) {
        nowMealCategory = category
        quickLogAction = .meal
    }

    private func handleChecklistAction(_ item: TodayChecklistEngine.Item) {
        switch item {
        case .meals:
            quickLogAction = .meal
        case .training:
            appState.selectedTab = .train
        case .water:
            logWaterGlass()
        case .weight:
            showWeightSheet = true
        case .steps:
            // Display-only: steps fill from Health.
            break
        }
    }

    /// One glass from the checklist row or the overview tile. Both are
    /// a single tap that a scroll can trigger by mistake, so each log
    /// opens an Undo toast.
    private func logWaterGlass() {
        let glass = TodayChecklistEngine.glassFluidOunces(for: dataStore.profile.bodyMetrics.unit)
        let date = Date()
        dataStore.logWater(fluidOunces: glass, date: date)
        confirmWaterGlass(WaterGlassLog(fluidOunces: glass, date: date))
    }

    /// The amount the toast's minus takes back next, capped at what the
    /// day holds; nil once nothing from here is left to take back.
    private var nextWaterUndoAmount: String? {
        let total = dataStore.consumption().waterFluidOunces
        guard let log = waterUndo.latest(on: Date(), dayTotal: total) else { return nil }
        return dataStore.profile.bodyMetrics.unit.volumeLabel(min(log.fluidOunces, total))
    }

    /// Today's water as a share of the goal, for the toast's figure.
    private var todayWaterProgress: Double {
        let goal = dataStore.profile.checklistGoalsOrDefault.waterFluidOunces
        return goal > 0 ? dataStore.consumption().waterFluidOunces / goal : 0
    }

    /// "1.3 L of 3.0 L", the same wording as the checklist's water row.
    private var waterToastDetail: String {
        let unit = dataStore.profile.bodyMetrics.unit
        let goal = dataStore.profile.checklistGoalsOrDefault.waterFluidOunces
        return String(localized: "\(unit.volumeLabel(dataStore.consumption().waterFluidOunces)) of \(unit.volumeLabel(goal))")
    }

    /// Shows the "Added" toast with Undo for a glass logged here or by
    /// the home-screen shortcut. Both have already logged it, so the
    /// figure rises from the level before it.
    private func confirmWaterGlass(_ log: WaterGlassLog) {
        waterUndo.push(log)
        let goal = dataStore.profile.checklistGoalsOrDefault.waterFluidOunces
        waterToastStartProgress = goal > 0 ? max(0, todayWaterProgress - log.fluidOunces / goal) : 0
        waterToastMessage = LocalizedStringResource(
            "Added \(dataStore.profile.bodyMetrics.unit.volumeLabel(log.fluidOunces))",
            comment: "Toast after a one-tap water log on Today. The value is the amount with its unit."
        )
        waterToastID += 1
        showWaterToast = true
    }

    private func consumePendingWaterToast() {
        guard let log = appState.pendingWaterToast else { return }
        appState.pendingWaterToast = nil
        confirmWaterGlass(log)
    }

    /// Takes back the newest glass and keeps the toast up, re-armed,
    /// so each further tap takes back one more.
    private func undoWaterGlass() {
        guard let log = waterUndo.popLatest(on: Date(), dayTotal: dataStore.consumption().waterFluidOunces) else { return }
        dataStore.logWater(fluidOunces: -log.fluidOunces, date: log.date)
        Haptics.impact(.light)
        waterToastMessage = LocalizedStringResource(
            "Removed \(dataStore.profile.bodyMetrics.unit.volumeLabel(log.fluidOunces))",
            comment: "Toast after undoing a one-tap water log on Today. The value is the amount with its unit."
        )
        waterToastID += 1
    }

    /// Closes the quick-log menu, then mounts the picked flow once the
    /// menu has finished dismissing — SwiftUI drops a second sheet that
    /// races the first on the same tick.
    /// Any sheet Today presents itself, so a route can close them first.
    private var isPresentingSheet: Bool {
        selectedEntry != nil || showProgress || showResearchAssistant || showEditToday
            || showMinimumDay || showGoalDateEditor || showTargetsEditor
            || completionPrompt != nil || quickLogAction != nil || heroDetailKind != nil
            || showCheckIn || showWeightSheet || showSupplements || showQuickLogSheet
            || closeDayPrompt != nil || showProgramStart || showWorkHours
            || dayPlanSheet != nil || milestoneReview != nil || morningSummary != nil
    }

    private func closeSheets() {
        selectedEntry = nil
        morningSummary = nil
        checkInAfterMorning = false
        showProgress = false
        showResearchAssistant = false
        showEditToday = false
        showMinimumDay = false
        showGoalDateEditor = false
        showTargetsEditor = false
        completionPrompt = nil
        quickLogAction = nil
        heroDetailKind = nil
        showCheckIn = false
        showWeightSheet = false
        showSupplements = false
        showQuickLogSheet = false
        closeDayPrompt = nil
        showProgramStart = false
        showWorkHours = false
        // The route goes elsewhere, so the plan's builder doesn't open
        // on top of it once the Why sheet closes.
        dayPlanBuildFocus = nil
        dayPlanBuildMinutes = nil
        dayPlanSheet = nil
        milestoneReview = nil
    }

    private func startQuickLog(_ action: QuickLogAction) {
        showQuickLogSheet = false
        Task { @MainActor in
            try? await Task.sleep(for: AppAnimation.sheetDismissDelay)
            quickLogAction = action
        }
    }

    /// The shown day's chronological event feed for `TodayTimelineCard`.
    /// Pulls meals + check-in + the day's finished workouts and hands them
    /// to the pure `TodayTimelineEvent.build` for sorting + row
    /// construction.
    private func buildTimelineEvents(workoutSessions: [WorkoutSession], on day: Date) -> [TodayTimelineEvent] {
        // Plan C: workouts now live in StoredWorkoutSession; the
        // timeline still expects the legacy `WorkoutEntry` shape, so
        // adapt at this boundary. Empty-exercise quick-log sessions
        // still render — the timeline only needs name + date +
        // duration.
        let workoutsOnDay: [WorkoutEntry] = workoutSessions
            .map { session in
                let sets = session.exercises.flatMap(\.sets)
                let reps = sets.reduce(0) { $0 + $1.reps }
                let avgReps = sets.isEmpty ? 0 : reps / sets.count
                return WorkoutEntry(
                    id: session.id,
                    date: session.startedAt,
                    name: session.displayName,
                    sets: sets.count,
                    reps: avgReps,
                    durationMinutes: (session.elapsedSeconds() + 30) / 60
                )
            }
        return TodayTimelineEvent.build(
            meals: dataStore.mealEntries(for: day),
            checkIn: dataStore.outcome(for: day),
            workouts: workoutsOnDay
        )
    }

    /// Builds the coaching context from the current store + hero
    /// snapshot. Pure read — synchronous so the view body can
    /// consume it without an async hop.
    private func buildCoachingContext() -> CoachingMessageEngine.Context {
        let stats = todayStats
        // Only a dose still ahead is "next": `nextDose` falls back to an
        // overdue one, which would read as an instruction for the past.
        let now = Date()
        let next = dataStore.nextDose.flatMap { $0.date > now ? $0 : nil }
        let nextTimeDisplay: String? = next.map {
            DateFormatter.localizedString(from: $0.date, dateStyle: .none, timeStyle: .short)
        }
        let memberDays = Calendar.current
            .dateComponents([.day], from: dataStore.profile.memberSince, to: Date())
            .day ?? 0
        let quiet = quietsHeroSignals
        return CoachingMessageEngine.Context(
            hasProtocols: !dataStore.protocols.isEmpty,
            healthConnected: dataStore.profile.healthConnected,
            recoveryScore: !quiet && heroSnapshot.recovery.isAvailable ? heroSnapshot.recovery.displayPercent : nil,
            sleepHours: !quiet && heroSnapshot.sleep.isAvailable ? heroSnapshot.lastSleepHours : nil,
            adherenceRatio: stats.score,
            pendingDoseCount: stats.total - stats.completed,
            nextDoseAbbreviation: next?.peptide.abbreviation,
            nextDoseTimeDisplay: nextTimeDisplay,
            hourOfDay: Calendar.current.component(.hour, from: Date()),
            memberDays: memberDays,
            // The same training day and lighter day the Now card plans
            // from; a dive today makes it a rest day too.
            isRestDay: (derived.checklist.map { !$0.isTrainingDay } ?? false) || derived.now?.dayPlan == .afterDive,
            lighterDay: NowInputReader.lighterDay(dataStore: dataStore),
            selfCompassion: KindLineReader.selfCompassion(dataStore: dataStore)
        )
    }

    /// A `--kind-fixture` run leaves recovery and sleep out of coaching, so
    /// nothing outranks the kind line it captures.
    private var quietsHeroSignals: Bool {
        #if DEBUG
        return KindFixture.isRequested
        #else
        return false
        #endif
    }

    /// The welcome-back line's days, unless it is switched off or "Not
    /// now" hid it within the day.
    private var shownMissedDays: [Date] {
        let dismissedAt = welcomeBackDismissedAt > 0 ? Date(timeIntervalSince1970: welcomeBackDismissedAt) : nil
        guard welcomeBackEnabled, !WelcomeBackEngine.isDismissed(at: Date(), dismissedAt: dismissedAt) else { return [] }
        return derived.missedDays
    }

    /// Calisthenics replaces the lift sessions: no gym alongside it.
    private var calisthenicsOnly: CalisthenicsPreferences? {
        guard let preferences = dataStore.profile.trainingPreferences?.calisthenics,
              preferences.enabled, !preferences.withGym else { return nil }
        return preferences
    }

    /// "Short version" builds a short lift session, so calisthenics-only
    /// days don't offer it: their own session already eases a lighter day.
    private func shortVersionAction(for reason: TrainingWhyEngine.Reason) -> (() -> Void)? {
        guard calisthenicsOnly == nil else { return nil }
        return {
            dayPlanBuildMinutes = SessionBuilderEngine.shortVersionMinutes
            dayPlanBuildFocus = Self.shortVersionFocus(reason)
        }
    }

    /// The muscle a short version keeps: the plan's, or the one the
    /// routine was picked for. Nil leaves the builder to pick.
    private static func shortVersionFocus(_ reason: TrainingWhyEngine.Reason) -> SessionBuilderEngine.Target? {
        switch reason {
        case .plan(.lift(let target, _, _)), .routine(_, .behind(let target, _)): target
        case .plan, .routine, .lighter: nil
        }
    }

    private func openPlannedBuilder() {
        guard dayPlanBuildFocus != nil || dayPlanBuildMinutes != nil else { return }
        appState.pendingSessionBuilderFocus = dayPlanBuildFocus
        appState.pendingSessionBuilderMinutes = dayPlanBuildMinutes
        dayPlanBuildFocus = nil
        dayPlanBuildMinutes = nil
        appState.pendingSessionBuilder = true
        appState.selectedTab = .train
    }

    /// "Not today": today turns into a rest day, the workout reminder goes
    /// quiet and the card names tomorrow. A toast offers Undo.
    private func skipTodaysTraining() {
        SkippedTraining.skip(on: Date())
        Haptics.selection()
        skipToastID += 1
        showSkipToast = true
        Task { await DailyReminderScheduler.reconcile(dataStore: dataStore) }
    }

    private func undoSkipTodaysTraining() {
        SkippedTraining.undo(on: Date())
        Haptics.impact(.light)
        Task { await DailyReminderScheduler.reconcile(dataStore: dataStore) }
    }

    /// The morning's paragraph tying last night to the card's advice, in
    /// place of the advice alone. Only for the recovery and sleep messages:
    /// a task card (habits due, connect Health) keeps its own line.
    private func morningBrief(for message: CoachingMessageEngine.CoachingMessage) -> String? {
        switch message.kind {
        case .strongRecovery, .weakRecovery, .shortSleep, .onTrack: break
        case .welcome, .connectHealth, .other, .catchUp, .habitsDue, .weeklyReview, .selfCompassion, .sleepMood: return nil
        }
        // The capture runs at any hour, so it reads a demo morning.
        let demo = ScreenshotMode.shared.isEnabled ? MorningBriefEngine.demoMorning(on: Date()) : nil
        let night = demo?.night ?? recentNights.last
        let evening = demo == nil ? night.map { eveningLogs(before: $0) } : nil
        return MorningBriefEngine.paragraph(.init(
            now: demo?.now ?? Date(),
            lastNight: night,
            sleepTargetHours: RecoveryScoreEngine.sleepTargetHours(dataStore.profile.workSchedule),
            recovery: heroSnapshot.recoveryComponents,
            advice: message.body,
            advicePushes: message.kind == .strongRecovery,
            alcohol: evening?.alcohol ?? [],
            caffeine: evening?.caffeine ?? []
        ))
    }

    /// Alcohol and caffeine logged in the app in the hours before `night`:
    /// drinks from meals, and caffeine supplements checked off the day
    /// before waking. The day before waking is the evening only for a
    /// night sleep; the brief names nothing after a day sleep. Health's
    /// drinks aren't read here: the brief is built synchronously and no
    /// Health alcohol is loaded on this screen.
    private func eveningLogs(before night: SleepScoreEngine.Night) -> (alcohol: [AlcoholEngine.Dose], caffeine: [CaffeineEngine.Dose]) {
        let profile = dataStore.profile
        let since = night.start.addingTimeInterval(-StressEngine.alcoholLookback)
        let entries = profile.mealHistory.filter { $0.date >= since && $0.date < night.end }
        let dayBefore = Calendar.current.date(byAdding: .day, value: -1, to: night.end) ?? night.end
        return (
            alcohol: entries.flatMap(Self.drinkAlcohol),
            caffeine: CaffeineEngine.merged([Self.supplementCaffeine(profile.supplements, on: dayBefore), entries.flatMap(Self.drinkCaffeine)])
        )
    }

    private func coachingFacts(for reason: PrimaryReasonEngine.Reason) -> OnDeviceSummaryEngine.Facts? {
        OnDeviceSummaryEngine.coaching(reason.message, context: buildCoachingContext())
    }

    /// Reconciles coaching, today's dose plan, habits due, and a freshly
    /// changed weekly review into the one top-of-Today reason to act.
    /// `plan` is threaded in from `refreshDerived()` rather than recomputed
    /// so the two stay built from the same `dataStore.todayEntries` pass.
    private func buildPrimaryReason(
        plan: DailyScheduleEngine.DailyPlan,
        habits: HabitsHeroSnapshot
    ) -> PrimaryReasonEngine.Reason {
        let context = PrimaryReasonEngine.Context(
            coaching: buildCoachingContext(),
            dailyPlanHeadline: plan.hasAny ? plan.headline(now: Date()) : nil,
            habitsDueCount: habits.dueCount,
            habitsDoneCount: habits.doneCount,
            weeklyReviewHeadline: currentWeeklyReviewChangeHeadline()
        )
        return PrimaryReasonEngine.pick(context: context)
    }

    /// A real, non-noise week-over-week delta for the most recently
    /// generated weekly summary — only when one is actually ready to view
    /// on Today right now. `nil` suppresses the "PROGRESS INSIGHT" tier
    /// entirely rather than ever showing a manufactured trend.
    private func currentWeeklyReviewChangeHeadline() -> String? {
        guard case .ready(let current) = weeklySummaryState else { return nil }
        let previous = dataStore.profile.weeklySummaries.values
            .filter { $0.weekStart != current.weekStart }
            .max { $0.weekStart < $1.weekStart }
        return WeeklySummaryEngine.changeHeadline(current: current, previous: previous)
    }

    /// Rebuilds the hero metric trio snapshot. Recovery + Sleep
    /// round-trip to HealthKit. Cheap to call — the underlying queries are
    /// cached for short windows by HealthKit itself.
    private func refreshHeroSnapshot() async {
        // The screenshot simulator has no Apple Watch nights, so the
        // capture shows believable Recovery and Sleep rings, as Biology's
        // sleep card does.
        let snapshot = ScreenshotMode.shared.isEnabled
            ? HeroMetricSnapshot.demo
            : await HeroMetricSnapshot.build(
                healthConnected: dataStore.profile.healthConnected,
                sleepTargetHours: RecoveryScoreEngine.sleepTargetHours(dataStore.profile.workSchedule),
                energyContext: tunedEnergyContext
            )
        AppAnimation.with(AppAnimation.springSmooth) {
            heroSnapshot = snapshot
            isHeroLoading = false
        }
        if !ScreenshotMode.shared.isEnabled {
            recordEnergyCheckIn(snapshot.energyDay)
            if let day = snapshot.energyDay { EnergyHistory.record(day, on: day.wake) }
            EnergyWidgetPublisher.publish(snapshot.energyDay)
            dataStore.updateWatchEnergy(snapshot.energyDay)
            await EnergyDipReminderScheduler.reconcile(day: snapshot.energyDay, pause: dataStore.profile.routinePause)
        }
        await presentMorningSleepIfNew()
    }

    /// Pairs today's check-in energy with what the model said at that
    /// moment, so the ring learns how the user's days actually feel.
    private func recordEnergyCheckIn(_ day: BodyEnergyEngine.Day?) {
        guard let day, let checkIn = dataStore.outcome(for: Date()),
              checkIn.energyCarriedOver != true,
              checkIn.updatedAt >= day.wake,
              let modelled = EnergyCalibrationEngine.modelled(day, at: checkIn.updatedAt)
        else { return }
        EnergyCalibrationLedger.record(.init(
            day: SupplementEngine.dayKey(for: checkIn.date, calendar: .current),
            modelled: modelled,
            rating: checkIn.energy
        ))
    }

    /// `energyContext` with the fit the user's check-ins have taught it.
    private var tunedEnergyContext: HeroMetricSnapshot.EnergyContext {
        var context = energyContext
        context.personal = EnergyCalibrationEngine.personal(EnergyCalibrationLedger.pairs())
        return context
    }

    /// Today's meals, water, caffeine, alcohol and running workout, which
    /// move the energy ring.
    private var energyContext: HeroMetricSnapshot.EnergyContext {
        let profile = dataStore.profile
        let now = Date()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let since = today.addingTimeInterval(-6 * 3600)
        let weekAgo = calendar.date(byAdding: .day, value: -CaffeineEngine.habitDays, to: today) ?? today
        let waterGoal = profile.checklistGoalsOrDefault.waterFluidOunces
        let drunk = dataStore.consumption().waterFluidOunces
            + profile.mealHistory.filter { $0.date >= today }.reduce(0) { $0 + Self.uncreditedDrinkOunces($1) }
        let work = profile.workSchedule?.planning(.training)
        let dayBefore = calendar.date(byAdding: .day, value: -2, to: now) ?? now
        return HeroMetricSnapshot.EnergyContext(
            meals: profile.mealHistory
                .filter { $0.date >= since }
                .map(Self.energyMeal),
            // Someone who logs food: an empty stretch of today means not
            // eaten. Judged over recent days, so logging a late first meal
            // doesn't suddenly add the morning's hunger.
            tracksFood: profile.mealHistory.contains {
                $0.date >= now.addingTimeInterval(-3 * 86_400) && $0.calories >= Self.loggedFoodCalories
            },
            calorieTarget: profile.nutritionTargets?.calories,
            waterShare: waterGoal > 0 ? drunk / waterGoal : nil,
            age: profile.bodyMetrics.age,
            activeWorkoutStart: sessionService.activeSession?.startedAt,
            caffeine: [
                Self.supplementCaffeine(profile.supplements, on: now),
                profile.mealHistory.filter { $0.date >= since }.flatMap(Self.drinkCaffeine),
            ],
            caffeineWeek: profile.mealHistory.filter { $0.date >= weekAgo && $0.date < today }.flatMap(Self.drinkCaffeine),
            alcohol: profile.mealHistory.filter { $0.date >= since }.flatMap(Self.drinkAlcohol),
            afterNightShift: LighterDayEngine.isAfterNightShift(dayBefore: work?.shift(on: dayBefore, calendar: calendar))
        )
    }

    /// Fluid in drinks logged as food that the water count left out:
    /// milk, juice, a latte or a sweet soda hydrate about as well as water
    /// (Maughan et al. 2016, Am J Clin Nutr 103:717), but only drinks
    /// near-free of calories go into the water goal. Alcohol isn't counted.
    private static func uncreditedDrinkOunces(_ entry: MealEntry) -> Double {
        let drinks = (entry.components ?? []).filter { $0.isDrink == true && AlcoholEngine.drink(named: $0.name) == nil }
        let millilitres = drinks.reduce(0) { $0 + $1.grams }
        return max(0, millilitres - (entry.waterMillilitres ?? 0)) / Self.millilitresPerOunce
    }

    private static let millilitresPerOunce = 29.5735

    /// Beer, wine, spirits and cocktails in a logged meal, by the drink's
    /// logged amount when it has one, else a usual serving.
    private static func drinkAlcohol(_ entry: MealEntry) -> [AlcoholEngine.Dose] {
        let named: [(name: String, millilitres: Double?)] = entry.components.map { components in
            components.map { (name: $0.name, millilitres: $0.isDrink == true ? $0.grams : nil) }
        } ?? [(name: entry.name, millilitres: nil)]
        return named.compactMap { part in
            AlcoholEngine.drink(named: part.name).map {
                AlcoholEngine.Dose(date: entry.date, grams: AlcoholEngine.grams(in: $0, millilitres: part.millilitres))
            }
        }
    }

    private static func energyMeal(_ entry: MealEntry) -> BodyEnergyEngine.Meal {
        let isDrink = entry.components.map { !$0.isEmpty && $0.allSatisfy { $0.isDrink == true } } ?? false
        let parts: [(name: String, carbsG: Double)] = entry.components.flatMap { components in
            let parts = components.compactMap { part in part.macros.map { (name: part.name, carbsG: Double($0.carbsG)) } }
            return parts.count == components.count ? parts : nil
        } ?? [(name: entry.name, carbsG: Double(entry.carbsG))]
        // The entry's carbs can be edited apart from its parts, so the
        // parts' fast share is scaled to the total.
        let partsCarbs = parts.reduce(0) { $0 + $1.carbsG }
        let fast = GlycemicIndexEngine.fastCarbs(parts: parts, defaultShare: isDrink ? MealDigestionEngine.drinkFastShare : MealDigestionEngine.fastShare)
            .map { partsCarbs > 0 ? $0 / partsCarbs * Double(entry.carbsG) : 0 }
        return BodyEnergyEngine.Meal(
            date: entry.date,
            calories: entry.calories,
            carbsG: Double(entry.carbsG),
            proteinG: Double(entry.proteinG),
            fatG: Double(entry.fatG),
            fiberG: entry.fiberG,
            isDrink: isDrink,
            fastCarbsG: fast
        )
    }

    /// Caffeine supplements checked off on `day` and not since, at the
    /// time they were. `takenMinutes` keeps no day per sample, so a dose
    /// on `day` is only known while it's the newest check-off: one taken
    /// again the next morning hides the evening before's.
    private static func supplementCaffeine(_ supplements: [Supplement], on day: Date) -> [CaffeineEngine.Dose] {
        let calendar = Calendar.current
        let key = SupplementEngine.dayKey(for: day, calendar: calendar)
        return supplements.compactMap { supplement in
            guard supplement.latestTakenDay == key, let minute = supplement.takenMinutes?.last,
                  let milligrams = SupplementLabelEngine.amounts(in: supplement).first(where: { $0.id == "caffeine" })?.amount,
                  let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
            else { return nil }
            return CaffeineEngine.Dose(date: date, milligrams: milligrams)
        }
    }

    /// Coffee, tea, energy drinks and cola in a logged meal, by the drink's
    /// logged amount when it has one, else a usual cup.
    private static func drinkCaffeine(_ entry: MealEntry) -> [CaffeineEngine.Dose] {
        let named: [(name: String, millilitres: Double?)] = entry.components.map { components in
            components.map { (name: $0.name, millilitres: $0.isDrink == true ? $0.grams : nil) }
        } ?? [(name: entry.name, millilitres: nil)]
        return named.compactMap { part in
            CaffeineEngine.drink(named: part.name).map {
                CaffeineEngine.Dose(date: entry.date, milligrams: CaffeineEngine.milligrams(in: $0, millilitres: part.millilitres, name: part.name))
            }
        }
    }

    private static let loggedFoodCalories = 50

    /// Changes when something the energy model reads from the app changes:
    /// a meal logged or edited, water, a supplement checked off, or a
    /// workout starting or ending. Hashes the raw entries, so a render
    /// doesn't rebuild the whole energy context.
    private var energyInputsKey: Int {
        let profile = dataStore.profile
        let since = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-6 * 3600)
        var hasher = Hasher()
        for meal in profile.mealHistory where meal.date >= since { hasher.combine(meal) }
        for supplement in profile.supplements {
            hasher.combine(supplement.latestTakenDay)
            hasher.combine(supplement.takenMinutes)
        }
        hasher.combine(dataStore.consumption().waterOz)
        hasher.combine(sessionService.activeSession?.id)
        return hasher.finalize()
    }

    /// Greets the first open after a night's sleep with that night and the
    /// energy the body woke up with. Runs after each hero refresh, so the
    /// energy shown is the Recovery number on the ring underneath, and a
    /// night that syncs from the watch while the app is open still lands.
    private func presentMorningSleepIfNew() async {
        #if DEBUG
        if ScreenshotMode.shared.isEnabled {
            if ProcessInfo.processInfo.arguments.contains("--morning-sleep-fixture"), morningSummary == nil {
                morningSummary = MorningSleepEngine.demo()
            }
            return
        }
        #endif
        guard dataStore.profile.healthConnected,
              isViewingToday,
              appState.selectedTab == .today,
              sessionService.activeSession == nil,
              !isPresentingSheet
        else { return }
        let segments = await HealthKitService.shared.recentSleepSegments()
        let now = Date()
        let night = SleepScoreEngine.lastNight(from: segments, now: now)
        guard let night,
              MorningSleepEngine.shouldShow(night: night, lastShownEnd: MorningSleepLedger.lastShownEnd(), now: now),
              appState.selectedTab == .today,
              !isPresentingSheet,
              !Self.isAnotherPromptShowing
        else { return }
        // This morning's readings, so the sheet's line agrees with the
        // Now card's lighter day; the wait can let another prompt in.
        await sessionService.refreshReadiness()
        guard MorningSleepEngine.shouldShow(night: night, lastShownEnd: MorningSleepLedger.lastShownEnd(), now: Date()),
              appState.selectedTab == .today, !isPresentingSheet, !Self.isAnotherPromptShowing
        else { return }
        MorningSleepLedger.markShown(night)
        morningSummary = MorningSleepEngine.summary(
            night: night,
            // The energy ring's own number, so the sheet and Today agree.
            energy: heroSnapshot.energy.isAvailable ? heroSnapshot.energy.displayPercent : nil,
            targetHours: RecoveryScoreEngine.sleepTargetHours(dataStore.profile.workSchedule),
            // The same lighter day the Now card plans from, once Health's
            // readings for this morning are in.
            lighterDay: sessionService.lighterDay
        )
    }

    private func openCheckInAfterMorning() {
        guard checkInAfterMorning else { return }
        checkInAfterMorning = false
        showCheckIn = true
    }

    /// Builds the Health Monitor grid's personal-range snapshot.
    /// Three HealthKit daily-series queries (HRV / RHR / Sleep) fire
    /// in parallel via async-let. Skips entirely when HealthKit isn't
    /// connected — the grid's empty-state branch hides it.
    private func refreshHealthRange() async {
        guard dataStore.profile.healthConnected else {
            healthRange = .init(hrv: nil, rhr: nil, sleep: nil)
            return
        }
        let previous = healthRange
        healthRange = await HealthRangeService.build()
        // "Sync complete" only when the refresh brought something new.
        // Firing on any non-empty result announced a sync on every tab
        // return, and stacked on top of an achievement toast.
        let hasData = !healthRange.isEmpty
        defer { if hasData { hasLoadedHealthRange = true } }
        if hasData && hasLoadedHealthRange && healthRange != previous && achievementService.latestUnlock == nil {
            showSyncToast = true
        }
    }

    @ViewBuilder
    private func quickLogSheet(for action: QuickLogAction) -> some View {
        switch action {
        case .meal:
            MealScanFlow(initialCategory: nowMealCategory, onClose: { quickLogAction = nil })
                .environment(dataStore)
                .liquidGlassPresentation()
        case .dose(let next):
            if let next {
                DoseLoggingSheet(
                    entry: next,
                    lastInjectionSite: next.lastInjectionSite(in: dataStore.entries)
                ) { actualDose, actualTime, site, notes in
                    dataStore.logDose(
                        entryId: next.id,
                        actualDose: actualDose,
                        actualTime: actualTime,
                        injectionSite: site,
                        notes: notes
                    )
                    quickLogAction = nil
                }
                .liquidGlassPresentation()
            } else {
                // `nextDose` was nil at the menu tap (e.g. just
                // logged on the Watch). Show a real "nothing to log"
                // state, not a blank modal.
                EmptyStateView(
                    icon: "checkmark.circle",
                    title: "Nothing to log",
                    message: "All of today's doses are already logged."
                )
                .padding(Spacing.screenPadding)
                .liquidGlassPresentation()
            }
        }
    }

    /// Whether to surface the weekly recap card on Today: on Sunday for
    /// the week ending, on Monday for the one just finished
    /// (`WeeklyRecapScheduleEngine`), and never as the "not enough data
    /// yet" placeholder. View layer reads
    /// `WeeklySummaryService.isAvailable(...)` separately to suppress
    /// entirely for free users + opt-outs.
    private var shouldShowWeeklyRecapOnToday: Bool {
        guard let state = weeklySummaryState,
              WeeklyRecapScheduleEngine.role(on: Date(), calendar: .current) != nil
        else { return false }
        if case .empty = state { return false }
        return true
    }

    /// Loads the recap Today shows for the day: Sunday generates or
    /// refreshes the current week, Monday shows last week's, other days
    /// show none.
    private func refreshWeeklyRecap() async {
        let now = Date()
        switch WeeklyRecapScheduleEngine.role(on: now, calendar: .current) {
        case .currentWeek:
            await loadWeeklySummary(forceRefresh: false)
        case .lastWeek:
            await loadLastWeekRecap(dayInWeek: WeeklyRecapScheduleEngine.dayInLastWeek(from: now, calendar: .current))
        case nil:
            weeklySummaryState = nil
        }
    }

    /// Monday's recap of the week just finished: the cached one while
    /// it still matches that week, or one generated for it now. Nothing shows if the week had too little to recap.
    private func loadLastWeekRecap(dayInWeek: Date) async {
        let service = WeeklySummaryService.shared
        guard service.isAvailable(profile: dataStore.profile) else {
            weeklySummaryState = nil
            return
        }
        // A summary written on Sunday predates that evening's doses, so
        // it is reused only while the finished week still reads the same.
        if let cached = service.cachedIfFresh(
            profile: dataStore.profile,
            protocols: dataStore.protocols,
            entries: dataStore.entries,
            workoutDates: dataStore.recentWorkoutDates(),
            referenceDate: dayInWeek
        ) {
            weeklySummaryState = .ready(cached)
            return
        }
        weeklySummaryState = nil
        let hrv = dataStore.profile.healthConnected
            ? await HealthKitService.shared.dailyHRV(days: 21)
            : []
        let bodyFacts = dataStore.profile.healthConnected
            ? await WeeklyBodySection.load(weekContaining: dayInWeek, meals: dataStore.profile.mealHistory, workSchedule: dataStore.profile.workSchedule)
            : []
        guard let summary = try? await service.generate(
            profile: dataStore.profile,
            protocols: dataStore.protocols,
            entries: dataStore.entries,
            workoutDates: dataStore.recentWorkoutDates(),
            hrvSeries: hrv,
            topInsightCategory: dataStore.topInsightCategory?.rawValue,
            bodyFacts: bodyFacts,
            // The nights read on Today reach back only about a week. Steps
            // not read yet are uncounted, not zero.
            behavior: dataStore.weeklyBehavior(
                weekOf: dayInWeek, steps: stepBuckets.isEmpty ? nil : stepBuckets, sleepStarts: nil
            ),
            referenceDate: dayInWeek
        ) else { return }
        service.record(summary, in: &dataStore.profile)
        dataStore.persistProfile()
        weeklySummaryState = .ready(summary)
    }

    /// Builds the binding into `profile.weeklySummaries[weekStart]`
    /// the detail view writes back into on refresh. Nil when the
    /// entry has disappeared (deleted between push + render).
    private func bindingForWeeklySummary(weekStart: String) -> Binding<WeeklySummary>? {
        guard dataStore.profile.weeklySummaries[weekStart] != nil else { return nil }
        return Binding(
            get: { dataStore.profile.weeklySummaries[weekStart] ?? .placeholder(weekStart: weekStart) },
            set: { newValue in
                dataStore.profile.weeklySummaries[weekStart] = newValue
                dataStore.persistProfile()
            }
        )
    }

    /// Loads (or refreshes) the current-week summary. Suppresses
    /// the card entirely when the user isn't Pro + opted-in. Routes
    /// through `WeeklySummaryService` so the Pro gate, opt-out gate,
    /// network call, cache, and offline fallback all stay in one
    /// place. Returns the loaded summary's kind, or nil when none was
    /// produced.
    @discardableResult
    private func loadWeeklySummary(forceRefresh: Bool) async -> WeeklySummary.Kind? {
        guard WeeklySummaryService.shared.isAvailable(profile: dataStore.profile) else {
            weeklySummaryState = nil
            return nil
        }

        // Cached value short-circuits unless the caller asked for a
        // refresh — but only when its source fingerprint still matches
        // the week's current data. A summary generated before the user
        // edited a dose/meal/lab within the same week falls through to
        // `generate(...)`, which regenerates. Synchronous read so the
        // .ready state lands before `generate(...)` returns.
        if !forceRefresh, let cached = WeeklySummaryService.shared.cachedIfFresh(
            profile: dataStore.profile,
            protocols: dataStore.protocols,
            entries: dataStore.entries,
            workoutDates: dataStore.recentWorkoutDates()
        ) {
            weeklySummaryState = .ready(cached)
            return cached.kind
        }

        // The week's data changed since the recap was generated. Keep the
        // stale recap on screen and regenerate it in the background, at
        // most every few hours, instead of a shimmer plus an AI request
        // on every Today appear after each log.
        var isRefreshingStale = false
        if !forceRefresh,
           let stale = WeeklySummaryService.shared.cached(in: dataStore.profile, for: Date()) {
            weeklySummaryState = .ready(stale)
            guard WeeklySummaryService.isDueForRegeneration(stale) else { return stale.kind }
            isRefreshingStale = true
        }

        if !isRefreshingStale { weeklySummaryState = .loading }
        do {
            // Pull a fresh HRV series each refresh — cheaper than
            // caching it on the @State, and the user is unlikely to
            // refresh more than once per minute.
            let hrv = dataStore.profile.healthConnected
                ? await HealthKitService.shared.dailyHRV(days: 21)
                : []
            // Read at the same point, so "Your body this week" matches the
            // week the recap describes.
            let bodyFacts = dataStore.profile.healthConnected
                ? await WeeklyBodySection.load(weekContaining: Date(), meals: dataStore.profile.mealHistory, workSchedule: dataStore.profile.workSchedule)
                : []
            let summary = try await WeeklySummaryService.shared.generate(
                profile: dataStore.profile,
                protocols: dataStore.protocols,
                entries: dataStore.entries,
                workoutDates: dataStore.recentWorkoutDates(),
                hrvSeries: hrv,
                // Pass a stable category code rather than the
                // free-text title — the title can embed details about
                // dose timing / protocol count that the aggregate's
                // privacy contract says we never send. The proxy
                // model has the numeric fields to infer the situation.
                topInsightCategory: dataStore.topInsightCategory?.rawValue,
                bodyFacts: bodyFacts,
                // Health not read yet leaves a steps or bedtime plan
                // uncounted rather than "0 of N".
                behavior: dataStore.weeklyBehavior(
                    weekOf: Date(),
                    steps: stepBuckets.isEmpty ? nil : stepBuckets,
                    sleepStarts: recentNights.isEmpty ? nil : recentNights.map(\.start)
                ),
                forceRefresh: forceRefresh
            )
            WeeklySummaryService.shared.record(summary, in: &dataStore.profile)
            dataStore.persistProfile()
            weeklySummaryState = .ready(summary)
            return summary.kind
        } catch WeeklySummaryService.GenerationError.insufficientData {
            weeklySummaryState = .empty
            return nil
        } catch {
            if !isRefreshingStale { weeklySummaryState = .failed }
            return nil
        }
    }

    private func isCurrentWeek(_ weekStart: String) -> Bool {
        WeeklySummaryService.shared.cached(in: dataStore.profile, for: Date())?.weekStart == weekStart
    }

    /// Honours the evening close reminder's `peptidex://close/today`.
    /// Waits for a derive of today, so the sheet's wins are today's: the
    /// derive that follows (first launch, or the switch back from a past
    /// day) calls this again.
    private func consumeCloseDayDeepLink() {
        guard appState.pendingCloseDay else { return }
        guard isViewingToday else {
            backToToday()
            return
        }
        // Nil until today has been derived, as on a cold launch.
        guard derived.dayInput != nil else { return }
        appState.pendingCloseDay = false
        // A reminder tapped after the day was closed elsewhere.
        guard EveningClose.closed(on: Date()) == nil else { return }
        closeDayPrompt = CloseDayPrompt(sheet: makeCloseDaySheet())
    }

    /// Honours the `peptidex://weekly/current` deep-link. Sets the
    /// detail-push target to the most recent cached summary, or
    /// generates one first if nothing is cached yet.
    private func consumeWeeklyDeepLink() {
        guard appState.pendingWeeklyRecap else { return }
        appState.pendingWeeklyRecap = false
        backToToday()

        let latest = dataStore.profile.weeklySummaries
            .values
            .max(by: { $0.weekStart < $1.weekStart })
        if let latest {
            detailWeekStart = latest.weekStart
        } else {
            // Nothing cached yet: generate it, then open what was tapped.
            Task {
                guard await loadWeeklySummary(forceRefresh: true) != nil,
                      case .ready(let summary) = weeklySummaryState else { return }
                detailWeekStart = summary.weekStart
            }
        }
    }

    /// Honours the deep-link UUID parked by the Live Activity tap
    /// handler in `PeptideApp.onOpenURL`. Resolves the matching
    /// entry and presents the same `DoseLoggingSheet` the user
    /// would see from a row tap. Cleared after consumption so a
    /// re-appear (e.g. switching tabs back) doesn't re-present.
    private func consumePendingDoseDeepLink() {
        guard let pendingId = appState.pendingDoseLogEntryId else { return }
        appState.pendingDoseLogEntryId = nil
        backToToday()
        guard let entry = dataStore.entries.first(where: { $0.id == pendingId })
        else { return }
        selectedEntry = entry
    }

    /// Surfaces the cycle-completion prompt (Plan A: an `.active`
    /// protocol whose cycle window ended) when Home becomes visible.
    /// Skipped when another sheet is already up so we never stack modals
    /// on top of each other. Sharing is never prompted here: it stays on
    /// the protocol detail's share button.
    private func checkCompletionPrompt() {
        // TabView can call onAppear for retained, off-screen tabs during
        // modal transitions. A Today prompt must never replace Train's
        // workout cover or completion summary. Screenshot runs stay
        // clear of prompts so captures and tab taps aren't covered.
        guard !ScreenshotMode.shared.isEnabled,
              appState.selectedTab == .today,
              completionPrompt == nil
        else { return }

        // Run the auto-completion sweep BEFORE deciding which prompt
        // to fire. A user who never backgrounds the app (scene-phase
        // .active never re-triggers) but switches between tabs would
        // otherwise see a prompt for a protocol the next foreground
        // would have silently auto-completed — three buttons that
        // all apply to a soon-to-be-completed cycle. Running the
        // sweep here too keeps the two surfaces consistent.
        dataStore.performCycleAutoCompletion()
        CycleCompletionService.shared.pruneState(keeping: dataStore.protocols)

        guard let pending = CycleCompletionService.shared.pendingCompletion(in: dataStore.protocols) else {
            return
        }
        let days = max(0, daysPastCycleEnd(of: pending))
        // Defer slightly so the home tab's appear animation lands first.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard appState.selectedTab == .today, completionPrompt == nil, !Self.isAnotherPromptShowing else { return }
            completionPrompt = CompletionPromptItem(proto: pending, daysPastEnd: days)
        }
    }

    /// A system permission alert leaves the app inactive, and onboarding,
    /// the What's New tour or a trial offer present over the root. Either
    /// way a cycle prompt would stack on top; it waits for the next
    /// activation instead.
    @MainActor private static var isAnotherPromptShowing: Bool {
        UIApplication.shared.applicationState != .active
            || UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
    }

    private func daysPastCycleEnd(of proto: PeptideProtocol) -> Int {
        // Reads `cycleEndDay` (the model's single source of truth)
        // so this surface stays in lockstep with CycleCompletionService.
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return cal.dateComponents([.day], from: proto.cycleEndDay, to: today).day ?? 0
    }

    private struct CompletionPromptItem: Identifiable {
        let proto: PeptideProtocol
        let daysPastEnd: Int
        var id: String { "\(proto.id.uuidString):\(Int(proto.startDate.timeIntervalSince1970))" }
    }

    // The "Create your first protocol" empty state moved to the
    // Library tab (PeptideListView) — protocol creation now lives
    // alongside the peptide database there, so Today stays focused
    // on the day's signals rather than onboarding chrome.

    // Stack-warning + stack-adjustment helpers moved to
    // ProtocolsStackHealthSection in Phase 34 alongside the cards
    // that called them.

    /// First-name token for the sticky header. Trimmed +
    /// space-split so "Alex Chen" reads as "Good evening, Alex". Empty
    /// string is handled by the sticky header's own fallback so
    /// this helper stays a pure transform.
    private var firstNameForSticky: String {
        dataStore.profile.name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ")
            .first
            .map(String.init) ?? ""
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return String(localized: "Good morning")
        case 12..<17: return String(localized: "Good afternoon")
        case 17..<24: return String(localized: "Good evening")
        default: return String(localized: "Up late")
        }
    }
}

#Preview("With Data") {
    HomeView()
        .environment(DataStore(seedSampleData: true))
        .environment(AppState())
        .preferredColorScheme(.dark)
}

#Preview("Empty State") {
    HomeView()
        .environment(DataStore())
        .environment(AppState())
        .preferredColorScheme(.dark)
}

/// One opening of the evening close.
private struct CloseDayPrompt: Identifiable {
    let id = UUID()
    let sheet: CloseDaySheet
}

/// A supplement or habit tick from the Now card, kept for its Undo.
private struct RoutineTick {
    enum Kind {
        case supplements([UUID])
        case habit(UUID)
        case carryOver(String)
    }

    let kind: Kind
    let day: Date
    let message: LocalizedStringResource
}

/// A training row's "Why?" as a sheet item.
private struct DayPlanItem: Identifiable {
    let id = UUID()
    let reason: TrainingWhyEngine.Reason
    /// The runs an easy run was sized from, newest first.
    let runs: [RunPlanEngine.Run]
    /// Read once at the tap, like the runs.
    var welcomeBack: ReturnRampEngine.Ramp?
}
