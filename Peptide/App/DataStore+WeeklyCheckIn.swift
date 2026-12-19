import Foundation

extension DataStore {
    /// The weekly check-in from the store's own history. Sleep comes from
    /// Health, so the caller fetches it and passes it in.
    func weeklyCheckIn(sleepHours: [(date: Date, value: Double)], now: Date = Date()) -> WeeklyCheckIn? {
        WeeklyCheckInEngine.build(
            weights: dedupedWeightHistory,
            consumption: Array(profile.dailyConsumption.values),
            targets: profile.nutritionTargets,
            goalRaw: profile.primaryGoal,
            dietPhase: profile.dietPhase,
            targetsAreCustom: profile.nutritionTargets != adaptiveTargetsSetting.followedTargets,
            // Only a measured estimate moves the targets; the formula
            // fallback leaves them where they are.
            targetsFollowEstimate: targetsFollowEstimate && expenditureEstimate(asOf: now)?.source == .adaptive,
            // Four weeks: the usual-week baseline averages the three
            // before this one.
            workoutDates: recentWorkoutDates(days: 28),
            plannedWorkoutsPerWeek: profile.trainingPreferences?.daysPerWeek,
            sleepHours: sleepHours,
            uncountedIntakeDays: UncountedDaysEngine.intakeDayKeys(of: profile),
            uncountedWeighInDays: UncountedDaysEngine.weighInDayKeys(of: profile, calendar: .current),
            now: now,
            calendar: .current
        )
    }

    /// What the week's plan suggests a goal from: the user's own targets.
    /// The bedtime is the one set in Work & sleep, else last night's pick.
    func weeklyPlanInputs(now: Date = Date()) -> WeeklyIntentionEngine.Inputs {
        WeeklyIntentionEngine.Inputs(
            sessionsPerWeek: profile.trainingPreferences?.daysPerWeek,
            proteinTargetG: profile.nutritionTargets?.proteinG,
            bedtimeMinute: profile.workSchedule?.bedtimeMinutes ?? EveningClose.plan(for: now)?.bedtimeMinute,
            stepGoal: profile.trainingPreferences?.stepGoal ?? StepGoalEngine.defaultGoal,
            healthConnected: profile.healthConnected
        )
    }

    /// This week's facts for the plan's count. Steps and sleep come from
    /// Health, so the caller passes them in.
    func weeklyPlanFacts(steps: [(date: Date, value: Double)], sleepStarts: [Date]) -> WeeklyIntentionEngine.Facts {
        WeeklyIntentionEngine.Facts(
            // A week reaches back at most six days before today.
            workoutDates: recentWorkoutDates(days: 7),
            proteinByDay: profile.dailyConsumption.values.map { (date: $0.date, value: Double($0.proteinG)) },
            proteinTargetG: profile.nutritionTargets?.proteinG,
            stepsByDay: steps,
            sleepStarts: sleepStarts
        )
    }

    /// "Is it working?" for the week holding `date`: day scores, habits,
    /// the week's plan, weight change and the top lift. Steps and nights
    /// come from Health; nil, when the caller hasn't read them for the
    /// whole week, leaves a steps or bedtime plan uncounted.
    func weeklyBehavior(
        weekOf date: Date,
        steps: [(date: Date, value: Double)]?,
        sleepStarts: [Date]?,
        now: Date = Date()
    ) -> WeeklyBehaviorEngine.Facts? {
        let calendar = Calendar.current
        var planFacts = weeklyPlanFacts(steps: steps ?? [], sleepStarts: sleepStarts ?? [])
        // Last week's recap reaches back past the plan's usual six days.
        planFacts.workoutDates = recentWorkoutDates(days: 14)
        let inputs = WeeklyBehaviorEngine.Inputs(
            days: WinsJournalStore.shared.days,
            habits: activeHabits,
            habitEntries: profile.habitEntries,
            frozenDayKeys: profile.streakFreezeDays,
            pausedDayKeys: pausedDayKeys,
            intention: WeeklyIntentionStore.shared.intention(forWeekOf: date, calendar: calendar),
            planFacts: planFacts,
            stepsCounted: profile.healthConnected && steps != nil,
            nightsCounted: profile.healthConnected && sleepStarts != nil,
            weights: dedupedWeightHistory,
            uncountedWeighInDays: UncountedDaysEngine.weighInDayKeys(of: profile, calendar: calendar),
            sessions: finishedWorkoutHistory()
        )
        return WeeklyBehaviorEngine.facts(inputs, weekOf: date, now: now, calendar: calendar)
    }
}
