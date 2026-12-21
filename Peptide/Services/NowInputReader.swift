import Foundation

/// Reads today's Now input from the stores, for Today's card and for the
/// lock-screen widget when Today isn't on screen. Both read through here,
/// so the widget shows exactly what the card does.
@MainActor
enum NowInputReader {
    /// Today's input with the checklist built here, as Today builds it,
    /// for callers that don't have Today's.
    static func todayInput(dataStore: DataStore, now: Date = Date(), calendar: Calendar = .current) -> NowActionEngine.Input {
        input(dataStore: dataStore, checklist: checklist(dataStore: dataStore, now: now, calendar: calendar), now: now)
    }

    /// Today's input around the checklist Today already built.
    static func input(dataStore: DataStore, checklist: TodayChecklistEngine.State, now: Date = Date()) -> NowActionEngine.Input {
        let profile = dataStore.profile
        let plan = EveningClose.plan(for: now)
        let prep = WeeklyPrepStore.shared
        // The same box a tap on the row eats; a plan's "No box" suggests none.
        let box = prep.boxToEat(on: now, plan: plan).flatMap { prep.recipes[$0.recipeID]?.displayName(locale: .current) }
        let reminders = DailyReminderSettings.load(training: profile.trainingPreferences)
        // The rotation reads the whole history: only on a training day.
        let routine = checklist.isTrainingDay ? todaysRoutine(planned: plan?.routineID, dataStore: dataStore, now: now) : nil
        let lighter = lighterDay(dataStore: dataStore, now: now)
        let cardioToday = ranOrRodeToday(dataStore: dataStore, now: now)
        let trainingSchedule = profile.workSchedule?.planning(.training)
        let trainingWork = WorkScheduleEngine.blocks(on: now, schedule: trainingSchedule, calendar: .current)
        // A pause set for tomorrow leaves tonight's routines on the card.
        let pausedToday = TodayChecklistEngine.isPaused(now, profile: profile, calendar: .current)
        let routinesDue = NowInputEngine.showsRoutines() && !pausedToday
        var result = NowInputEngine.input(NowInputEngine.Sources(
            checklist: checklist,
            reminders: reminders,
            proteinTargetG: profile.nutritionTargets?.proteinG,
            proteinEatenG: dataStore.liveConsumption(now: now).proteinG,
            checkedIn: dataStore.outcome(for: now) != nil,
            workoutActive: WorkoutSessionService.shared.activeSession != nil,
            routine: routine,
            openDoses: dataStore.todayEntries.filter { !$0.completed }.map {
                NowActionEngine.Dose(name: $0.peptide.name, entryID: $0.id, minute: NowActionEngine.minuteOfDay($0.date))
            },
            box: box,
            useFirst: FridgeStore.shared.useFirstName(now: now),
            plan: plan,
            tonight: EveningClose.closed(on: now),
            work: WorkScheduleEngine.blocks(on: now, schedule: profile.workSchedule?.planning(.reminders), calendar: .current),
            trainingWork: trainingWork,
            tuning: Dictionary(uniqueKeysWithValues: DailyReminderKind.allCases.map { kind in
                let area: WorkSchedule.Area = kind == .workout ? .training : .reminders
                let slot = reminders.slot(kind)
                return (kind, profile.workSchedule?.planning(area)?.tuning(kind, planned: slot.hour * 60 + slot.minute) ?? WorkScheduleEngine.Tuning())
            }),
            deloadAheadWeek: deloadAheadWeek(dataStore: dataStore, checklist: checklist, now: now),
            wakeMinute: dataStore.todayWake.flatMap { wake in
                Calendar.current.isDate(wake, inSameDayAs: now) ? NowActionEngine.minuteOfDay(wake) : nil
            },
            lighterDay: lighter,
            dayPlan: checklist.isTrainingDay && routine == nil && lighter == nil && !checklist.trainedToday
                ? dayPlan(dataStore: dataStore, now: now)
                : nil,
            cardioToday: cardioToday,
            divedToday: (profile.trainingPreferences?.plansDay ?? true)
                && NowInputEngine.divedToday(dataStore.recentDives, now: now, calendar: .current),
            bedtimeWork: WorkScheduleEngine.blocks(on: now, schedule: profile.workSchedule?.planning(.bedtime), calendar: .current),
            todayShift: profile.workSchedule?.planning(.reminders)?.shift(on: now, calendar: .current),
            commuteMinutes: profile.workSchedule?.commuteMinutes ?? 0,
            boxPacked: PackedBox.isPacked(on: now),
            snackMinute: UsualMealEngine.usualSnackMinute(before: now, in: dataStore.profile.mealHistory, calendar: .current),
            milestoneDay: MilestoneReviewEngine.due(
                plan: profile.program,
                now: now,
                done: MilestoneReviewRecord.done(),
                snoozedOn: MilestoneReviewRecord.snoozedOn(),
                calendar: .current
            ),
            fastWindow: FastingEngine.fastingWindowToday(FastingStore.shared.active, now: now, calendar: .current),
            trainingTimeOfDay: profile.trainingPreferences?.timeOfDay,
            learnedWorkoutMinute: trainingSchedule?.learnedWorkoutMinute(
                workday: !trainingWork.isEmpty,
                planned: reminders.slot(.workout).hour * 60 + reminders.slot(.workout).minute
            ),
            workoutReminderIsOwn: reminders.isOwn(.workout, training: profile.trainingPreferences),
            openSupplements: routinesDue ? openSupplements(dataStore: dataStore, now: now) : [],
            openHabits: routinesDue ? openHabits(dataStore: dataStore, now: now) : [],
            openGoals: routinesDue ? openGoals(dataStore: dataStore, now: now) : [],
            goalGaps: GoalEngine.freeWindows(on: now, work: profile.workSchedule, calendar: .current),
            isPaused: pausedToday
        ))
        result.carryOver = CarryOverNote.text(on: now)
        // A Watch gym workout only Health has carries no end time here
        // (see `DataStore.trainedInHealth`), so it keeps the usual protein time.
        // Newest first, from yesterday's start: a session begun before
        // midnight that ended today counts.
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: now)) ?? now
        let sessionEnds = dataStore.finishedWorkoutHistory()
            .prefix(while: { $0.startedAt >= yesterday })
            .compactMap(\.finishedAt)
        result.workoutEndedMinute = NowInputEngine.workoutEndedMinute(
            sessionEnds + (dataStore.recentRunsAndRides ?? []).map(\.end),
            now: now,
            calendar: .current
        )
        // Only a reading inside the window; an older one says nothing about now.
        result.stressHighAt = StressService.shared.latest?.sustainedHighSince
            .flatMap { now.timeIntervalSince($0) < Double(NowActionEngine.breatheWindowMinutes) * 60 ? $0 : nil }
            .map { NowActionEngine.minuteOfDay($0) }
        #if DEBUG
        if DayPlanFixture.isRequested { return DayPlanFixture.applied(to: result) }
        if DayPlanFixture.isWhyRequested { return DayPlanFixture.lighterDay }
        if DayPlanFixture.isIllnessRequested { return DayPlanFixture.illnessDay }
        if DayPlanFixture.isIllnessRestRequested { return DayPlanFixture.illnessRestDay }
        if DayPlanFixture.isDiveRequested { return DayPlanFixture.diveDay }
        if DayPlanFixture.isCalisthenicsRequested { return DayPlanFixture.calisthenicsDay }
        if DayPlanFixture.isCloseDayRequested { return DayPlanFixture.closeDay }
        if DayPlanFixture.isDayDoneRequested { return DayPlanFixture.dayDone }
        if DayPlanFixture.isCarryOverRequested { return DayPlanFixture.carryOverMorning }
        #endif
        return result
    }

    /// Today's supplements with a time, not taken yet, at the time each
    /// rings today. A pre-workout one waits on a day without training,
    /// as its reminder does.
    private static func openSupplements(dataStore: DataStore, now: Date) -> [NowActionEngine.OpenSupplement] {
        let calendar = Calendar.current
        let open = SupplementEngine.rows(RoutineQuickLog.supplementsAsTheyRing(in: dataStore, on: now, calendar: calendar), on: now, calendar: calendar)
            .filter { !$0.isTaken && $0.supplement.minuteOfDay != nil }
            .map(\.supplement)
        let trainingOff = open.contains { $0.moment == .preWorkout }
            && DailyReminderScheduler.isTrainingOffToday(now, dataStore: dataStore, calendar: calendar)
        return open
            .filter { !(trainingOff && $0.moment == .preWorkout) }
            .compactMap { supplement in
                supplement.minuteOfDay.map { NowActionEngine.OpenSupplement(id: supplement.id, name: supplement.name, minute: $0) }
            }
    }

    /// Today's habits with a reminder time, due and not done yet, at the
    /// time their reminder starts from (the user's, or the learned one).
    private static func openHabits(dataStore: DataStore, now: Date) -> [NowActionEngine.OpenHabit] {
        let calendar = Calendar.current
        let entries = dataStore.profile.habitEntries
        let work = dataStore.profile.workSchedule
        let isWorkday = work.map { WorkLearningEngine.isWorkday(now, schedule: $0, calendar: calendar) } ?? false
        return dataStore.activeHabits.compactMap { habit -> NowActionEngine.OpenHabit? in
            guard let planned = habit.reminderMinute(calendar: calendar),
                  habit.schedule.isDue(on: now, calendar: calendar),
                  !HabitReminderEngine.isDone(habit, on: now, entries: entries, calendar: calendar)
            else { return nil }
            let minute = HabitTimeEngine.starts(
                for: habit, planned: planned, entries: entries, schedule: work, now: now, calendar: calendar
            ).minute(workday: isWorkday)
            return NowActionEngine.OpenHabit(id: habit.id, name: habit.name, minute: minute, isCountable: habit.isCountable)
        }
    }

    /// What today asks of goal nudges planned ahead: the day's load and
    /// the workout still to come, as the Now row reads them.
    static func goalConditions(dataStore: DataStore, now: Date = Date()) -> GoalEngine.Conditions {
        let calendar = Calendar.current
        let profile = dataStore.profile
        var conditions = GoalEngine.Conditions(load: GoalEngine.Load(lighterDay(dataStore: dataStore, now: now)))
        let today = checklist(dataStore: dataStore, now: now, calendar: calendar)
        guard today.isTrainingDay, !today.trainedToday else { return conditions }
        let reminders = DailyReminderSettings.load(training: profile.trainingPreferences)
        let trainingSchedule = profile.workSchedule?.planning(.training)
        let trainingWork = WorkScheduleEngine.blocks(on: now, schedule: trainingSchedule, calendar: calendar)
        let slot = reminders.slot(.workout)
        let planned = NowInputEngine.plannedWorkoutMinute(
            timeOfDay: profile.trainingPreferences?.timeOfDay,
            learned: trainingSchedule?.learnedWorkoutMinute(workday: !trainingWork.isEmpty, planned: slot.hour * 60 + slot.minute),
            reminder: slot,
            reminderIsOwn: reminders.isOwn(.workout, training: profile.trainingPreferences)
        )
        // Moved around work the way the Now row moves it.
        var tuning = trainingSchedule?.tuning(.workout, planned: slot.hour * 60 + slot.minute) ?? WorkScheduleEngine.Tuning()
        tuning.preferred = nil
        tuning.preferredOff = nil
        let start = WorkScheduleEngine.minute(for: planned, rule: .training, blocks: trainingWork, tuning: tuning) ?? planned
        conditions.busy = [GoalEngine.FreeWindow(start: start, end: start + NowInputEngine.workoutBlockMinutes)]
        return conditions
    }

    /// The goals still open today, the one that most needs time first.
    private static func openGoals(dataStore: DataStore, now: Date) -> [PersonalGoal] {
        GoalEngine.ranked(
            dataStore.personalGoals,
            entries: dataStore.profile.personalGoalLogs,
            on: now,
            work: dataStore.profile.workSchedule,
            now: now,
            calendar: .current
        ).map(\.goal)
    }

    /// A run or ride in Health today, so the plan doesn't offer cardio
    /// again on top of it.
    private static func ranOrRodeToday(dataStore: DataStore, now: Date) -> Bool {
        (dataStore.recentRunsAndRides ?? []).contains { Calendar.current.isDate($0.start, inSameDayAs: now) }
    }

    /// What was logged in the eight days before `day`, the span recovery
    /// and the weekly sets read. Editing a saved workout keeps its finish
    /// time, so without this the cached plan would outlive the edit. Counted
    /// from the start of the day, so the window doesn't slide past a
    /// workout mid-day and replan.
    private static func recentWorkFingerprint(_ history: [WorkoutSession], day: Date) -> String {
        let since = Calendar.current.date(byAdding: .day, value: -8, to: day) ?? day
        return history
            .filter { ($0.finishedAt ?? .distantPast) >= since }
            .map { session in
                session.exercises.map { entry in
                    "\(entry.exerciseID):\(entry.sets.filter { $0.completed && !$0.isWarmup }.count)"
                }.joined(separator: ",")
            }
            .joined(separator: ";")
    }

    /// Today's plan from recovery and the weekly sets, worked out once a
    /// day: muscles keep recovering by the hour, and a plan that changed
    /// under the user's eyes would be worse than a slightly stale one. So
    /// a cardio morning stays a cardio day. Changed history, readiness or
    /// experience plans again. Nil with the setting off, and until the
    /// exercise library has loaded (the next store change fills it in).
    private static func dayPlan(dataStore: DataStore, now: Date) -> DayPlanEngine.Plan? {
        let preferences = dataStore.profile.trainingPreferences
        guard preferences?.plansDay ?? true else { return nil }
        let library = ExerciseLibrary.shared
        guard library.isLoaded else { return nil }
        let history = dataStore.finishedWorkoutHistory()
        let readiness = (preferences?.adaptsToRecovery ?? true) ? WorkoutSessionService.shared.readiness.level : nil
        let experienceRaw = UserDefaults.standard.string(forKey: "experienceLevel")
        let day = Calendar.current.startOfDay(for: now)
        let unit = dataStore.profile.bodyMetrics.unit
        let cardio = dataStore.recentRunsAndRides
        let usualRun = cardio.flatMap { RunPlanEngine.suggestion(from: $0, now: now) }
        // Read only with a run to shorten: it projects tomorrow's plan.
        let legsTomorrow = usualRun != nil && memoisedLegsTomorrow(dataStore: dataStore, history: history, library: library, now: now)
        let easyRun = legsTomorrow ? usualRun.map(RunPlanEngine.beforeLegDay) : usualRun
        let runsKey = cardio.map { DayPlanCache.digest(cardioKey($0, easyRun: easyRun)) }
        let isDeload = isDeloadWeek(dataStore: dataStore, history: history, now: now)
        let inCut = isSteepCut(dataStore: dataStore)
        let skill = calisthenicsSkill(dataStore: dataStore, history: history, library: library, now: now)
        let groupClasses = dataStore.profile.trainingPreferences?.groupClasses ?? []
        let injury: String = InjuryEngine.restingArea(dataStore.profile.routinePause, now: now, calendar: .current)?.rawValue ?? "-"
        let skillKey: String = skill.map { "\($0.ladder.rawValue):\($0.stepName):\($0.prescription.sets)x\($0.prescription.perSet)" } ?? "-"
        let lastFinish: String = history.compactMap(\.finishedAt).max().map { String($0.timeIntervalSinceReferenceDate) } ?? "-"
        let readinessKey: String = readiness.map { "\($0)" } ?? "off"
        let parts: [String] = [
            String(history.count),
            lastFinish,
            recentWorkFingerprint(history, day: day),
            readinessKey,
            experienceRaw ?? "-",
            unit.rawValue,
            isDeload ? "deload" : "-",
            inCut ? "cut" : "-",
            legsTomorrow ? "legs-tomorrow" : "-",
            injury,
            skillKey,
            GroupClassEngine.fingerprint(groupClasses),
        ]
        let basis = parts.joined(separator: "|")
        // Health's runs land a moment after launch: until then a cached
        // lift or cardio plan holds rather than flicking, and a first plan
        // of the day waits for them. An easy run's distance and pace stay
        // out of UserDefaults, so a cached easy run waits for them too.
        let cached = DayPlanCache.load()
        if let cached, cached.day == day, cached.basis == basis, runsKey == nil || cached.runs == runsKey {
            guard cached.isEasyRun else { return cached.plan }
            guard let easyRun else { return nil }
            return .easyRun(km: easyRun.km, paceSecondsPerKm: easyRun.paceSecondsPerKm, unit: unit)
        }
        if runsKey == nil, dataStore.profile.healthConnected, cached?.day != day { return nil }
        let plan = DayPlanEngine.plan(
            states: muscleStates(history: history, library: library, readiness: readiness, cardio: cardio ?? [], groupClasses: groupClasses, pause: dataStore.profile.routinePause, now: now),
            experience: ProgramRequest.experience(fromRaw: experienceRaw),
            hasHistory: !history.isEmpty,
            easyRun: easyRun,
            unit: unit,
            isDeload: isDeload,
            inCut: inCut,
            skill: skill
        )
        DayPlanCache(day: day, basis: basis, runs: runsKey, plan: plan).save()
        return plan
    }

    /// The Train card's headline calisthenics step, for a user who trains
    /// calisthenics only.
    private static func calisthenicsSkill(
        dataStore: DataStore, history: [WorkoutSession], library: ExerciseLibrary, now: Date
    ) -> DayPlanEngine.Skill? {
        DayPlanEngine.calisthenics(
            dataStore.profile.trainingPreferences?.calisthenics,
            history: history,
            now: now,
            calendar: .current,
            name: { library.displayName(for: $0) }
        )
    }

    /// Each muscle's recovery at `now` and its hard sets in the 7 days
    /// before it, as the session builder scores them.
    private static func muscleStates(
        history: [WorkoutSession],
        library: ExerciseLibrary,
        readiness: ReadinessEngine.Level?,
        cardio: [ImportedCardioWorkout],
        groupClasses: [GroupClass],
        pause: RoutinePause?,
        now: Date
    ) -> [SessionBuilderEngine.Target: SessionBuilderEngine.State] {
        SessionBuilderEngine.states(
            recovery: InjuryEngine.applying(
                InjuryEngine.restingTargets(pause, now: now, calendar: .current),
                to: MuscleRecoveryEngine.recovery(from: history, library: library, readiness: readiness, cardio: cardio, groupClasses: groupClasses, now: now)
            ),
            weekly: WeeklyMuscleHeatmap.frequencies(from: history, library: library, now: now)
        )
    }

    /// A steep calorie deficit, in which the plan stops chasing sets.
    /// Train's weekly sets read it too, so they don't flag the shortfall.
    static func isSteepCut(dataStore: DataStore) -> Bool {
        dataStore.profile.dietPhase?.isSteepDeficit(atKg: dataStore.profile.bodyMetrics.weightKg) ?? false
    }

    /// The reason behind a lighter-day, routine or calisthenics row, for
    /// its "Why?" sheet. Nil for any other row.
    static func why(for kind: NowActionEngine.Kind, dataStore: DataStore, now: Date = Date()) -> TrainingWhyEngine.Reason? {
        switch kind {
        case .dayPlan(let plan):
            return .plan(plan)
        case .workout(_, let lighter?):
            return .lighter(lighter)
        case .workout(let routine?, nil):
            return .routine(name: routine.name, fit: routineFit(routine, dataStore: dataStore, now: now))
        default:
            return nil
        }
    }

    /// Why the routine on the card fits today, from the muscles its
    /// exercises mainly train.
    private static func routineFit(_ shown: NowActionEngine.Routine, dataStore: DataStore, now: Date) -> TrainingWhyEngine.RoutineFit {
        let library = ExerciseLibrary.shared
        let history = dataStore.finishedWorkoutHistory()
        let preferences = dataStore.profile.trainingPreferences
        let readiness = (preferences?.adaptsToRecovery ?? true) ? WorkoutSessionService.shared.readiness.level : nil
        let exercises = RoutineStore.shared.routines.first { $0.id == shown.id }?.exercises ?? []
        let trains = Set(exercises.compactMap { library.lookup(id: $0.exerciseID) }.flatMap(SessionBuilderEngine.targets(of:)))
        return TrainingWhyEngine.routineFit(
            trains: trains,
            isPlanned: shown.isPlanned,
            states: muscleStates(history: history, library: library, readiness: readiness, cardio: dataStore.recentRunsAndRides ?? [], groupClasses: dataStore.profile.trainingPreferences?.groupClasses ?? [], pause: dataStore.profile.routinePause, now: now),
            experience: ProgramRequest.experience(fromRaw: UserDefaults.standard.string(forKey: "experienceLevel")),
            hasHistory: !history.isEmpty,
            isDeload: isDeloadWeek(dataStore: dataStore, history: history, now: now),
            inCut: isSteepCut(dataStore: dataStore)
        )
    }

    /// Tomorrow's likely training for the Now card's done row, once
    /// today's is done or on a rest day: the routine tonight's close
    /// picked, else the rotation's, else the day plan from recovery
    /// projected a day ahead. Tomorrow's readiness isn't known yet, so
    /// it's left out.
    static func tomorrow(dataStore: DataStore, checklist: TodayChecklistEngine.State, now: Date = Date()) -> TrainingWhyEngine.Tomorrow? {
        #if DEBUG
        if DayPlanFixture.isDayDoneRequested { return DayPlanFixture.tomorrow }
        #endif
        // Refreshed on every store change: the history, recovery and
        // deload reads below are skipped while today's training is still
        // open or tomorrow is rest, which `TrainingWhyEngine.tomorrow`
        // would turn down anyway.
        guard checklist.trainedToday || !checklist.isTrainingDay,
              tomorrowIsTrainingDay(dataStore: dataStore, now: now)
        else { return nil }
        let calendar = Calendar.current
        let ahead = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let history = dataStore.finishedWorkoutHistory()
        let library = ExerciseLibrary.shared
        return TrainingWhyEngine.tomorrow(
            todayDone: checklist.trainedToday,
            todayIsTrainingDay: checklist.isTrainingDay,
            tomorrowIsTrainingDay: true,
            routine: tomorrowsRoutine(history: history, now: now)?.name,
            states: library.isLoaded
                ? muscleStates(history: history, library: library, readiness: nil, cardio: dataStore.recentRunsAndRides ?? [], groupClasses: dataStore.profile.trainingPreferences?.groupClasses ?? [], pause: dataStore.profile.routinePause, now: ahead)
                : [:],
            experience: ProgramRequest.experience(fromRaw: UserDefaults.standard.string(forKey: "experienceLevel")),
            hasHistory: library.isLoaded && !history.isEmpty,
            isDeload: isDeloadWeek(dataStore: dataStore, history: history, now: ahead),
            inCut: isSteepCut(dataStore: dataStore),
            plansDay: dataStore.profile.trainingPreferences?.plansDay ?? true,
            skill: library.isLoaded ? calisthenicsSkill(dataStore: dataStore, history: history, library: library, now: ahead) : nil
        )
    }

    /// The last `legsLikelyTomorrow` answer and what it was read from.
    private static var legsTomorrowMemo: (key: String, legs: Bool)?

    /// `legsLikelyTomorrow`, worked out again only for a new day, a new
    /// workout or a changed close, so every read before the plan cache
    /// check doesn't project tomorrow's plan.
    private static func memoisedLegsTomorrow(
        dataStore: DataStore, history: [WorkoutSession], library: ExerciseLibrary, now: Date
    ) -> Bool {
        let close = EveningClose.closed(on: now)
        let key = [
            String(Calendar.current.startOfDay(for: now).timeIntervalSinceReferenceDate),
            String(history.count),
            close?.routineID?.uuidString ?? "-",
            close?.isRestDay == true ? "rest" : "-",
        ].joined(separator: "|")
        if let memo = legsTomorrowMemo, memo.key == key { return memo.legs }
        let legs = legsLikelyTomorrow(dataStore: dataStore, history: history, library: library, now: now)
        legsTomorrowMemo = (key, legs)
        return legs
    }

    /// Whether tomorrow's likely training loads the legs, so today's easy
    /// run stays short: the routine's main muscles, else the day plan
    /// projected a day ahead. False when tomorrow is a rest day.
    private static func legsLikelyTomorrow(
        dataStore: DataStore, history: [WorkoutSession], library: ExerciseLibrary, now: Date
    ) -> Bool {
        guard tomorrowIsTrainingDay(dataStore: dataStore, now: now) else { return false }
        let ahead = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
        let routineTargets = tomorrowsRoutine(history: history, now: now).map { routine in
            Set(routine.exercises.compactMap { library.lookup(id: $0.exerciseID) }.flatMap(SessionBuilderEngine.targets(of:)))
        }
        let plan = routineTargets != nil ? nil : DayPlanEngine.plan(
            states: muscleStates(history: history, library: library, readiness: nil, cardio: dataStore.recentRunsAndRides ?? [], groupClasses: dataStore.profile.trainingPreferences?.groupClasses ?? [], pause: dataStore.profile.routinePause, now: ahead),
            experience: ProgramRequest.experience(fromRaw: UserDefaults.standard.string(forKey: "experienceLevel")),
            hasHistory: !history.isEmpty,
            isDeload: isDeloadWeek(dataStore: dataStore, history: history, now: ahead)
        )
        return DayPlanEngine.trainsLegs(routineTargets: routineTargets, plan: plan)
    }

    /// The routine tonight's close picked for tomorrow, else the rotation's.
    private static func tomorrowsRoutine(history: [WorkoutSession], now: Date) -> Routine? {
        let ahead = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
        let routines = RoutineStore.shared.routines
        return EveningClose.closed(on: now)?.routineID.flatMap { id in routines.first { $0.id == id && !$0.exercises.isEmpty } }
            ?? TrainOverviewView.suggestedRoutine(from: routines, history: history, on: ahead)
    }

    /// Tomorrow is a training day, and tonight's close didn't make it a
    /// rest day.
    private static func tomorrowIsTrainingDay(dataStore: DataStore, now: Date) -> Bool {
        let calendar = Calendar.current
        let ahead = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return !(EveningClose.closed(on: now)?.isRestDay ?? false) && isTrainingDay(ahead, dataStore: dataStore, calendar: calendar)
    }

    /// Whether `day` is a training day as the evening close reads it: not
    /// paused, on the plan, and with room around work.
    private static func isTrainingDay(_ day: Date, dataStore: DataStore, calendar: Calendar) -> Bool {
        let profile = dataStore.profile
        guard !TodayChecklistEngine.isPaused(day, profile: profile, calendar: calendar)
            || InjuryEngine.trainsAround(profile.routinePause) else { return false }
        return TodayChecklistEngine.isTrainingDay(
            preferences: profile.trainingPreferences,
            trainedToday: false,
            weekTrainedDays: training(on: day, calendar: calendar).weekTrainedDays,
            now: day,
            calendar: calendar
        ) && WorkScheduleEngine.hasRoomToTrain(on: day, schedule: profile.workSchedule?.planning(.training), calendar: calendar)
    }

    /// What the runs and rides gave the plan: the leg work they add and
    /// the easy run sized from them. Only its digest is stored.
    private static func cardioKey(_ cardio: [ImportedCardioWorkout], easyRun: RunPlanEngine.Suggestion?) -> String {
        let workouts = cardio.map { "\($0.id):\($0.activity.rawValue):\($0.end.timeIntervalSinceReferenceDate):\($0.duration)" }
        return ([RunPlanEngine.planKey(easyRun)] + workouts).joined(separator: "|")
    }

    /// This week's deload, planned or earned, as the session builder
    /// applies it, unless the user turned it down.
    private static func isDeloadWeek(dataStore: DataStore, history: [WorkoutSession], now: Date) -> Bool {
        let service = WorkoutSessionService.shared
        guard !service.isDeloadDeclined else { return false }
        return DeloadEngine.reason(
            history: history,
            now: now,
            calendar: .current,
            plan: dataStore.profile.program,
            week: service.deloadWeek(dataStore: dataStore, now: now)
        ) != nil
    }

    /// Next week's planned deload, as Train's note reads it, on this
    /// week's last training day only. The history is read only then.
    private static func deloadAheadWeek(dataStore: DataStore, checklist: TodayChecklistEngine.State, now: Date) -> Int? {
        let calendar = Calendar.current
        guard checklist.isTrainingDay,
              let plan = dataStore.profile.program,
              let week = calendar.dateInterval(of: .weekOfYear, for: now)
        else { return nil }
        let history = dataStore.finishedWorkoutHistory()
        guard NowInputEngine.isLastTrainingDay(
            preferences: dataStore.profile.trainingPreferences,
            isTrainingDay: checklist.isTrainingDay,
            trainedToday: checklist.trainedToday,
            weekTrainedDays: TrainingWeekEngine.trainedDays(history, in: week.start..<week.end, calendar: calendar),
            now: now,
            calendar: calendar
        ) else { return nil }
        return DeloadEngine.plannedDeloadAhead(plan, history: history, on: now, calendar: calendar)
    }

    /// Why today's workout should be short and light: yesterday's shift
    /// ran late or left under 11 h before today's, last night was short,
    /// Health says recovery is low, or a mild sign in Health that today's
    /// check-in or the last workouts' effort backs up. The Now card, the
    /// session builder and the workout's lowered loads all read it here.
    /// Nil when the user turned "Adapt to recovery" off.
    static func lighterDay(
        dataStore: DataStore,
        readiness: ReadinessEngine.Assessment? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LighterDayEngine.Reason? {
        guard dataStore.profile.trainingPreferences?.adaptsToRecovery ?? true else { return nil }
        let work = dataStore.profile.workSchedule?.planning(.training)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let dayBefore = calendar.date(byAdding: .day, value: -2, to: now) ?? now
        let night = dataStore.todayNight.flatMap { calendar.isDate($0.end, inSameDayAs: now) ? $0 : nil }
        return LighterDayEngine.reason(
            yesterday: work?.shift(on: yesterday, calendar: calendar),
            today: work?.shift(on: now, calendar: calendar),
            commuteMinutes: work?.commuteMinutes ?? 0,
            asleepMinutes: night.map { Int($0.asleep / 60) },
            feel: ReadinessEngine.feel(
                checkIn: dataStore.outcome(for: now),
                history: dataStore.finishedWorkoutHistory(),
                now: now,
                calendar: calendar
            ),
            readiness: readiness ?? WorkoutSessionService.shared.readiness,
            afterNightShift: LighterDayEngine.isAfterNightShift(dayBefore: work?.shift(on: dayBefore, calendar: calendar)),
            stress: StressService.shared.lighterDayStress(checkIns: dataStore.profile.outcomeHistory, now: now, calendar: calendar)
        )
    }

    /// What the input reads from stores that don't bump the DataStore
    /// revision: the fridge's boxes, the startable routines, today's
    /// readiness from Health, the lighter day (which stress read later
    /// can change) and the open fast. A change re-plans the card and the
    /// widget.
    struct SourcesKey: Equatable {
        let boxes: [PrepBoxBatch]
        let routines: [UUID: String]
        let readiness: ReadinessEngine.Assessment
        let lighterDay: LighterDayEngine.Reason?
        let useFirst: String?
        let fast: FastSession?
    }

    static var sourcesKey: SourcesKey {
        SourcesKey(
            boxes: WeeklyPrepStore.shared.boxes,
            routines: Dictionary(
                RoutineStore.shared.routines.filter { !$0.exercises.isEmpty }.map { ($0.id, $0.name) },
                uniquingKeysWith: { first, _ in first }
            ),
            readiness: WorkoutSessionService.shared.readiness,
            lighterDay: WorkoutSessionService.shared.lighterDay,
            useFirst: FridgeStore.shared.useFirstName(now: .now),
            fast: FastingStore.shared.active
        )
    }

    /// Today's checklist as Today builds it, for readers outside Today
    /// that need its training day.
    static func todayChecklist(dataStore: DataStore, now: Date = Date()) -> TodayChecklistEngine.State {
        checklist(dataStore: dataStore, now: now, calendar: .current)
    }

    /// Today's checklist as Today builds it, less the steps, which the
    /// Now input doesn't read.
    private static func checklist(dataStore: DataStore, now: Date, calendar: Calendar) -> TodayChecklistEngine.State {
        let day = TodayDayEngine.day(offset: 0, from: now, calendar: calendar)
        let trained = training(on: day, calendar: calendar)
        return TodayChecklistEngine.state(
            profile: dataStore.profile,
            consumption: dataStore.liveConsumption(now: now),
            trainedToday: trained.trainedToday || dataStore.trainedInHealth(on: day, calendar: calendar),
            weekTrainedDays: trained.weekTrainedDays,
            // Last night's "Rest day" or "Train" is today's plan.
            plannedRestDay: EveningClose.plannedRest(for: now, calendar: calendar),
            now: now,
            calendar: calendar
        )
    }

    /// Whether `day` has a finished session, and the distinct days of its
    /// week trained up to the end of it, counted as Today counts them.
    private static func training(on day: Date, calendar: Calendar) -> (trainedToday: Bool, weekTrainedDays: Int) {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: day) else { return (false, 0) }
        let end = min(week.end, TodayDayEngine.dayRange(for: day, calendar: calendar).upperBound)
        let throughDay = SwiftDataRepository.shared
            .loadWorkoutSessions(startedBetween: week.start..<week.end)
            .filter { !$0.isActive && $0.dayAnchor < end }
        return (
            throughDay.contains { calendar.isDate($0.dayAnchor, inSameDayAs: day) },
            TrainingWeekEngine.trainedDays(throughDay, in: week.start..<end, calendar: calendar)
        )
    }

    /// The routine picked in last night's close when it can still be
    /// started, else the rotation's next; none when it leans on an injured
    /// area, so the day's plan trains around it instead.
    private static func todaysRoutine(planned id: UUID?, dataStore: DataStore, now: Date) -> NowActionEngine.Routine? {
        TrainOverviewView.todaysRoutine(
            planned: id,
            from: RoutineStore.shared.routines,
            history: dataStore.finishedWorkoutHistory(),
            pause: dataStore.profile.routinePause,
            now: now
        )
        .map { NowActionEngine.Routine(id: $0.id, name: $0.name, isPlanned: $0.id == id) }
    }
}

/// Today's plan as first worked out, so it holds for the day. Local to
/// the device: it's derived from history and Health, and replans in a
/// moment anywhere else. Health's runs stay in memory only, so nothing
/// here holds a distance or pace: an easy run is stored as a marker and
/// its figures are read again from the runs.
private struct DayPlanCache: Codable {
    let day: Date
    /// What the plan was worked out from: a finished, edited or deleted
    /// workout, a new readiness read, another experience level or unit
    /// plans again.
    let basis: String
    /// A digest of the runs and rides the plan read: a new or corrected
    /// one plans again. Nil when worked out before Health's runs were read.
    let runs: String?
    /// Nil for an easy run, which `isEasyRun` marks instead.
    let plan: DayPlanEngine.Plan?
    let isEasyRun: Bool

    private static let key = "atlas.dayPlan.today"

    init(day: Date, basis: String, runs: String?, plan: DayPlanEngine.Plan?) {
        self.day = day
        self.basis = basis
        self.runs = runs
        if case .easyRun = plan {
            self.plan = nil
            isEasyRun = true
        } else {
            self.plan = plan
            isEasyRun = false
        }
    }

    /// FNV-1a, 64-bit: stable across launches, unlike `hashValue`, and
    /// it can't be read back into the runs.
    static func digest(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    static func load() -> DayPlanCache? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(DayPlanCache.self, from: $0) }
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }
}
