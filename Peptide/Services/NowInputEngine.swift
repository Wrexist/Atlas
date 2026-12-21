import Foundation

/// Turns what Today knows about the day into the Now card's input. The
/// same input feeds the card and the lock-screen Now widget, so the two
/// can't disagree. `NowInputReader` gathers the sources from the stores;
/// this part is pure so each rule is pinned by a test.
enum NowInputEngine {
    /// Everything the input is read from, already fetched.
    struct Sources {
        var checklist: TodayChecklistEngine.State
        /// The reminder times are the day's plan whether or not the
        /// reminder itself is on.
        var reminders: DailyReminderSettings
        /// Nil without a protein target.
        var proteinTargetG: Int?
        var proteinEatenG = 0
        var checkedIn = false
        var workoutActive = false
        /// Last night's pick, else the rotation's next. Only offered on a
        /// training day.
        var routine: NowActionEngine.Routine?
        var openDoses: [NowActionEngine.Dose] = []
        /// The prep box to eat next, by name.
        var box: String?
        /// A fridge item going off today or soon, by name.
        var useFirst: String?
        /// Last night's close: today's plan.
        var plan: EveningClose?
        /// Tonight's close, once made.
        var tonight: EveningClose?
        /// Today's work, which the reminder times step around.
        var work: [WorkScheduleEngine.Block] = []
        /// Today's work for the workout, when workouts plan around it.
        var trainingWork: [WorkScheduleEngine.Block] = []
        /// The user's buffer, session room and usual workday times.
        var tuning: [DailyReminderKind: WorkScheduleEngine.Tuning] = [:]
        /// Next week's planned deload week, when today is this week's
        /// last training day (see `isLastTrainingDay`).
        var deloadAheadWeek: Int?
        /// Minute of the day the user woke today, from Health; nil without
        /// a night ending today.
        var wakeMinute: Int?
        /// Why today's workout should be short and light, if it should.
        var lighterDay: LighterDayEngine.Reason?
        /// What to train with no routine to start. Only offered on a
        /// training day.
        var dayPlan: DayPlanEngine.Plan?
        /// A run or ride in Health today. Today's cardio is done, so the
        /// plan doesn't offer more; a lift and the routine still stand.
        var cardioToday = false
        /// A dive in Health that ended today, read only with the day plan
        /// on: no heavy lifting after it (see `plan`).
        var divedToday = false
        /// Today's work, when bedtime plans around it: a late shift moves
        /// the evening close past coming home.
        var bedtimeWork: [WorkScheduleEngine.Block] = []
        /// The shift that starts today, and the travel to it.
        var todayShift: WorkSchedule.Shift?
        var commuteMinutes = 0
        var boxPacked = false
        /// When the user usually has an afternoon snack; nil until learned.
        var snackMinute: Int?
        /// The milestone review open today, if one is.
        var milestoneDay: Int?
        /// The minutes today the open fast runs; nil without one.
        var fastWindow: Range<Int>?
        /// The time of day chosen in Training; nil before onboarding.
        var trainingTimeOfDay: PreferredTimeOfDay?
        /// The usual workout time learned for today's kind of day, once
        /// it may replace the reminder's time.
        var learnedWorkoutMinute: Int?
        /// Whether the user set the workout reminder's time themselves.
        var workoutReminderIsOwn = false
        /// Today's timed supplements not taken yet, and habits due with a
        /// time and not done; empty with the setting off.
        var openSupplements: [NowActionEngine.OpenSupplement] = []
        var openHabits: [NowActionEngine.OpenHabit] = []
        /// Today's goals still open, most needing first, and the gaps work
        /// leaves; the workout and the day's load are applied in `input`.
        var openGoals: [PersonalGoal] = []
        var goalGaps: [GoalEngine.FreeWindow] = []
        /// A pause covers today.
        var isPaused = false
    }

    /// "Habits and supplements in Now", on until turned off.
    static let routinesSettingKey = "atlas.now.habitsAndSupplements"

    static func showsRoutines(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: routinesSettingKey) as? Bool ?? true
    }

    /// A shift this long or longer needs lunch brought from home.
    static let packedLunchShiftMinutes = 8 * 60

    /// The weigh-in and check-in come due this soon after waking.
    static let wakeWeighInDelay = 10
    /// Breakfast after a late wake when the plan has no gap of its own.
    static let defaultBreakfastGap = 45
    /// A planned gap longer than this isn't kept after a late wake.
    static let longestBreakfastGap = 90

    static func input(_ sources: Sources) -> NowActionEngine.Input {
        let checklist = sources.checklist
        // A time at work moves as its reminder does; one with no room
        // left keeps its time, and the checklist already rests the workout.
        func minute(_ kind: DailyReminderKind) -> Int {
            let slot = sources.reminders.slot(kind)
            let planned = slot.hour * 60 + slot.minute
            return WorkScheduleEngine.minute(for: planned, rule: WorkScheduleEngine.rule(for: kind), blocks: kind == .workout ? sources.trainingWork : sources.work, tuning: sources.tuning[kind] ?? WorkScheduleEngine.Tuning()) ?? planned
        }
        let workoutPlanned = plannedWorkoutMinute(
            timeOfDay: sources.trainingTimeOfDay,
            learned: sources.learnedWorkoutMinute,
            reminder: sources.reminders.slot(.workout),
            reminderIsOwn: sources.workoutReminderIsOwn
        )
        // The usual time is already in the plan, below the user's own times.
        var workoutTuning = sources.tuning[.workout] ?? WorkScheduleEngine.Tuning()
        workoutTuning.preferred = nil
        workoutTuning.preferredOff = nil
        let workoutMinute = WorkScheduleEngine.minute(
            for: workoutPlanned, rule: .training, blocks: sources.trainingWork, tuning: workoutTuning
        ) ?? workoutPlanned
        let morning = morningMinutes(
            weighIn: minute(.weighIn),
            breakfast: minute(.breakfast),
            lunch: minute(.lunch),
            wake: sources.wakeMinute
        )
        let goals = goalPlan(
            sources, workoutMinute: workoutMinute, isTrainingDay: checklist.isTrainingDay, trainedToday: checklist.trainedToday
        )
        return NowActionEngine.Input(
            checkedIn: sources.checkedIn,
            weighedIn: checklist.weightTodayKg != nil,
            loggedMeals: checklist.loggedMeals,
            countedMeals: checklist.goals.meals,
            mealMinutes: [
                .breakfast: morning.breakfast,
                .lunch: minute(.lunch),
                .dinner: minute(.dinner),
            ],
            weighInMinute: morning.weighIn,
            clockMorning: morning.weighIn == minute(.weighIn) && morning.breakfast == minute(.breakfast)
                ? nil
                : NowActionEngine.Morning(weighIn: minute(.weighIn), breakfast: minute(.breakfast)),
            isTrainingDay: checklist.isTrainingDay,
            trainedToday: checklist.trainedToday,
            workoutActive: sources.workoutActive,
            workoutMinute: workoutMinute,
            nextRoutine: checklist.isTrainingDay && !sources.divedToday ? sources.routine : nil,
            lighterDay: sources.divedToday ? nil : sources.lighterDay,
            dayPlan: checklist.isTrainingDay
                ? plan(sources.dayPlan, cardioToday: sources.cardioToday, divedToday: sources.divedToday)
                : nil,
            fastWindow: sources.fastWindow,
            proteinRemainingG: sources.proteinTargetG.map { max(0, $0 - sources.proteinEatenG) },
            proteinMinute: sources.snackMinute ?? NowActionEngine.proteinDueMinute,
            waterDone: !checklist.tracksWater || checklist.waterProgress >= 1,
            openDoses: sources.openDoses,
            box: sources.box,
            useFirst: sources.useFirst,
            longShiftLeaveMinute: longShiftLeaveMinute(sources.todayShift, commute: sources.commuteMinutes),
            boxPacked: sources.boxPacked,
            needsClose: sources.tonight == nil,
            closeFromMinute: closeDayMinute(after: sources.bedtimeWork),
            bedtimeMinute: bedtimeMinute(tonight: sources.tonight, plan: sources.plan),
            deloadAheadWeek: checklist.isTrainingDay ? sources.deloadAheadWeek : nil,
            milestoneDay: sources.milestoneDay,
            openSupplements: sources.openSupplements,
            openHabits: sources.openHabits,
            openGoals: goals.open,
            goalWindows: goals.windows,
            isPaused: sources.isPaused
        )
    }

    /// The goals the day can take and the gaps to put them in: nothing on
    /// a rest day, short sittings on a light one, and not over the
    /// workout still to come.
    private static func goalPlan(
        _ sources: Sources, workoutMinute: Int, isTrainingDay: Bool, trainedToday: Bool
    ) -> (open: [NowActionEngine.OpenGoal], windows: [Range<Int>]) {
        let load = GoalEngine.Load(sources.lighterDay)
        guard load != .rest else { return ([], []) }
        let workoutStillAhead = isTrainingDay && !trainedToday && !sources.workoutActive
        let busy = workoutStillAhead ? [GoalEngine.FreeWindow(start: workoutMinute, end: workoutMinute + workoutBlockMinutes)] : []
        let windows = sources.goalGaps.flatMap { gap in
            GoalEngine.subtracting(busy, from: [gap]).map { $0.start..<$0.end }
        }
        let open = sources.openGoals
            .filter(load.allows)
            .map { NowActionEngine.OpenGoal(id: $0.id, name: $0.title, minutes: $0.sessionMinutes, span: $0.timeOfDay.span) }
        return (open, windows)
    }

    /// How long the planned workout is kept clear of goal suggestions.
    static let workoutBlockMinutes = 90

    /// When today's workout is planned, before work moves it: a workout
    /// reminder time the user set, else the time of day chosen in Training,
    /// else the usual time learned from the user's workouts, else the
    /// reminder's starting time, 17:00 without a time of day.
    static func plannedWorkoutMinute(
        timeOfDay: PreferredTimeOfDay?,
        learned: Int?,
        reminder: DailyReminderSettings.Slot,
        reminderIsOwn: Bool
    ) -> Int {
        let reminderMinute = reminder.hour * 60 + reminder.minute
        if reminderIsOwn { return reminderMinute }
        return timeOfDay?.workoutMinute ?? learned ?? reminderMinute
    }

    /// Whether `now` is a training day with no other one after it this
    /// week: no later preferred weekday, or, without preferred days, the
    /// day that reaches the weekly target. Counts the day itself whether
    /// or not it's trained yet. `weekTrainedDays` is the week's distinct
    /// trained days through today.
    static func isLastTrainingDay(
        preferences: TrainingPreferences?,
        isTrainingDay: Bool,
        trainedToday: Bool,
        weekTrainedDays: Int,
        now: Date,
        calendar: Calendar
    ) -> Bool {
        guard isTrainingDay else { return false }
        let preferences = preferences ?? TrainingPreferences()
        guard preferences.preferredDays.isEmpty else {
            guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return false }
            let preferred = Set(preferences.preferredDays.map(\.calendarWeekdayValue))
            var day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            while let next = day, next < week.end {
                if preferred.contains(calendar.component(.weekday, from: next)) { return false }
                day = calendar.date(byAdding: .day, value: 1, to: next)
            }
            return true
        }
        let throughToday = weekTrainedDays + (trainedToday ? 0 : 1)
        return throughToday >= TrainingPreferences.weeklyTargetDays(preferences)
    }

    /// After a late wake, a shift sleeper's weigh-in and check-in come
    /// due just after getting up and breakfast the plan's usual gap
    /// later, instead of being overdue the moment he opens his eyes. An
    /// early wake, no wake, or one too close to lunch keeps the clock.
    static func morningMinutes(weighIn: Int, breakfast: Int, lunch: Int, wake: Int?) -> (weighIn: Int, breakfast: Int) {
        guard let wake, wake + wakeWeighInDelay < lunch, wake + wakeWeighInDelay > weighIn else { return (weighIn, breakfast) }
        let gap = breakfast > weighIn ? min(breakfast - weighIn, longestBreakfastGap) : defaultBreakfastGap
        let shiftedWeighIn = wake + wakeWeighInDelay
        // Never after lunch: a wake just before it eats breakfast first.
        let latest = max(shiftedWeighIn, lunch - NowActionEngine.leadMinutes)
        return (shiftedWeighIn, min(max(breakfast, shiftedWeighIn + gap), latest))
    }

    /// When the evening close is due: 21:00, or half an hour after coming
    /// home from a shift that ends later (see
    /// `WorkScheduleEngine.earliestBedtime`). Past midnight it isn't
    /// offered that evening.
    static func closeDayMinute(after tonight: [WorkScheduleEngine.Block]) -> Int {
        max(NowActionEngine.closeDayMinute, WorkScheduleEngine.earliestBedtime(after: tonight) ?? 0)
    }

    /// When the user leaves for a shift of eight hours or more, break
    /// included. Nil for a shorter one, or one that starts so early the
    /// leaving falls on yesterday's clock.
    static func longShiftLeaveMinute(_ shift: WorkSchedule.Shift?, commute: Int) -> Int? {
        guard let shift, shift.endOnStartDay - shift.start >= packedLunchShiftMinutes else { return nil }
        let leave = shift.start - commute
        return leave >= 0 ? leave : nil
    }

    /// Last night, as readiness and the Recovery % read it
    /// (`SleepScoreEngine.lastNight`), when it ended on `day`: its end is
    /// the wake, its length says whether it was a short one.
    static func night(endingOn day: Date, segments: [SleepScoreEngine.Segment], now: Date, calendar: Calendar) -> SleepScoreEngine.Night? {
        SleepScoreEngine.lastNight(from: segments, now: now).flatMap { calendar.isDate($0.end, inSameDayAs: day) ? $0 : nil }
    }

    /// The close whose bedtime row shows now: tonight's, or after
    /// midnight last night's when its bedtime was past midnight. Nil once
    /// the row was tapped away.
    static func bedtimeClose(tonight: EveningClose?, plan: EveningClose?) -> EveningClose? {
        let close = tonight ?? plan.flatMap { $0.bedtimeMinute >= 24 * 60 ? $0 : nil }
        return close?.bedtimeAcknowledged == false ? close : nil
    }

    /// The bedtime on today's clock: last night's past midnight reads as
    /// early this morning.
    private static func bedtimeMinute(tonight: EveningClose?, plan: EveningClose?) -> Int? {
        bedtimeClose(tonight: tonight, plan: plan).map { close in
            close.closedOn == tonight?.closedOn ? close.bedtimeMinute : close.bedtimeMinute - 24 * 60
        }
    }

    /// A cardio plan is spent once a run or ride is in Health today; a
    /// lift or calisthenics isn't, so a morning jog still leaves the
    /// evening session. A
    /// dive today turns any plan into rest or an easy walk: hard effort
    /// soon after a dive is what dive medicine advises against, and the
    /// dive already was the day's cardio.
    static func plan(_ plan: DayPlanEngine.Plan?, cardioToday: Bool, divedToday: Bool = false) -> DayPlanEngine.Plan? {
        if divedToday { return .afterDive }
        guard cardioToday, let plan else { return plan }
        switch plan {
        case .lift, .calisthenics: return plan
        case .easyCardio, .easyRun, .afterDive: return nil
        }
    }

    /// Minute of the day the latest workout so far today ended, from the
    /// end times of Atlas sessions and Health runs and rides; nil before one.
    static func workoutEndedMinute(_ ends: [Date], now: Date, calendar: Calendar) -> Int? {
        ends.filter { $0 <= now && calendar.isDate($0, inSameDayAs: now) }
            .max()
            .map { NowActionEngine.minuteOfDay($0, calendar: calendar) }
    }

    /// Whether a dive in Health ended today, by `now`. Swimming and other
    /// water sports don't count: only `.diving` asks for the wait.
    static func divedToday(_ workouts: [ImportedCardioWorkout], now: Date, calendar: Calendar) -> Bool {
        workouts.contains { $0.activity == .diving && $0.end <= now && calendar.isDate($0.end, inSameDayAs: now) }
    }
}
