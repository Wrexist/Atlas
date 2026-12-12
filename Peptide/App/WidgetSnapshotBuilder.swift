import Foundation

/// Pure builder for the home-screen / lock-screen widget payload.
/// Extracted from `DataStore.updateWidgetData` so the snapshot shape
/// is unit-testable and the side effects (PersistenceService write,
/// WidgetCenter reload) stay isolated on DataStore.
///
/// The widget target consumes the resulting `WidgetData` verbatim via
/// `WidgetStore.load()`, so any drift in this
/// transformation surfaces immediately on the next render — there's
/// no schema migration between phone and widget.
enum WidgetSnapshotBuilder {

    /// Captures the inputs the widget cares about: today's entries
    /// (regardless of completion) and the day's nutrition rollup. The
    /// next dose is the earliest unlogged one, missed or not — the rule
    /// the Watch complication uses — so a missed dose stays the hero
    /// (and overdue) until it's logged. Nutrition is optional so non-nutrition widgets
    /// (NextDose, Compliance) continue to work even on a fresh install
    /// where the user hasn't logged anything yet.
    static func build(
        today: [ProtocolEntry],
        hasActiveProtocol: Bool = false,
        consumption: DailyConsumption = .empty(on: Date()),
        targets: NutritionTargets? = nil,
        breakdown: LifestyleDataLogic.CategoryBreakdown? = nil,
        workouts: [WorkoutSession] = [],
        activeWorkout: WorkoutSession? = nil,
        unit: MeasurementUnit = .metric,
        dayPlan: WidgetDayPlan? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WidgetData {
        let completed = today.filter(\.completed).count

        // Surface 3 doses for the Medium widget's today list — see slot 7
        // in docs/APP_STORE_SCREENSHOTS_GUIDE_1.md. Pending doses come
        // first so a morning of logged doses can't crowd out the ones
        // still due, soonest first; logged doses fill any spare rows
        // most recent first, so the dose just taken is the one shown.
        let chronological = today.sorted { $0.date < $1.date }
        let pending = chronological.filter { !$0.completed }
        let next = pending.first
        let logged = chronological.filter(\.completed).reversed()
        let upcoming = (pending + logged)
            .prefix(3)
            .map { entry in
                WidgetDoseSlot(
                    peptideName: entry.peptide.abbreviation,
                    dose: entry.dose,
                    time: entry.date,
                    completed: entry.completed
                )
            }

        let meals: [WidgetMealSlot]
        if let b = breakdown {
            // Names come from `MealCategory.displayName` so the widget
            // matches the in-app labels (and follows localization
            // through Xcode's string catalog) — previously the four
            // strings were duplicated as literals.
            meals = [
                WidgetMealSlot(category: MealCategory.breakfast.displayName, calories: b.breakfast.calories, entryCount: b.breakfast.entryCount),
                WidgetMealSlot(category: MealCategory.lunch.displayName,     calories: b.lunch.calories,     entryCount: b.lunch.entryCount),
                WidgetMealSlot(category: MealCategory.dinner.displayName,    calories: b.dinner.calories,    entryCount: b.dinner.entryCount),
                WidgetMealSlot(category: MealCategory.snack.displayName,     calories: b.snack.calories,     entryCount: b.snack.entryCount),
            ]
        } else {
            meals = []
        }

        let trainingFields = training(from: workouts, now: now, calendar: calendar)
        let running = activeWorkout.flatMap { $0.isActive ? $0 : nil }

        return WidgetData(
            nextPeptideName: next?.peptide.abbreviation ?? "",
            nextDose: next?.dose ?? "",
            nextDoseTime: next?.date,
            completedToday: completed,
            totalToday: today.count,
            lastUpdated: now,
            upcoming: Array(upcoming),
            hasActiveProtocol: hasActiveProtocol,
            caloriesToday: consumption.caloriesKcal,
            calorieTarget: targets?.calories ?? 0,
            proteinToday: consumption.proteinG,
            carbsToday: consumption.carbsG,
            fatToday: consumption.fatG,
            proteinTarget: targets?.proteinG ?? 0,
            carbsTarget: targets?.carbsG ?? 0,
            fatTarget: targets?.fatG ?? 0,
            mealsByCategory: meals,
            lastWorkout: trainingFields.lastWorkout,
            workoutsThisWeek: trainingFields.workoutsThisWeek,
            weeklySetCount: trainingFields.weeklySetCount,
            weeklyVolumeKg: trainingFields.weeklyVolumeKg,
            // An in-progress session is reported here, never as
            // history — the widget's live layout keys off its presence.
            activeWorkoutStartedAt: running?.startedAt,
            activeWorkoutPausedSeconds: running?.focus?.pausedSeconds ?? 0,
            activeWorkoutPausedAt: running?.focus?.pausedAt,
            trainingDaysThisWeek: trainingFields.trainingDays,
            measurementUnit: unit.rawValue,
            dayPlan: dayPlan
        )
    }

    /// The meal and workout times of the Now line's input, for the
    /// widgets' Smart Stack relevance: the counted meals at their planned
    /// minutes, those inside a running fast marked, and the workout
    /// while today is a training day still to train.
    static func dayPlan(from input: NowActionEngine.Input, on now: Date = Date(), calendar: Calendar = .current) -> WidgetDayPlan {
        let meals = TodayChecklistEngine.countableMeals
            .filter(input.countedMeals.contains)
            .compactMap { meal -> WidgetDayPlan.Meal? in
                guard let minute = input.mealMinutes[meal] else { return nil }
                return WidgetDayPlan.Meal(
                    minute: minute,
                    logged: input.loggedMeals.contains(meal),
                    fasted: input.fastWindow?.contains(minute) == true
                )
            }
            .sorted { $0.minute < $1.minute }
        return WidgetDayPlan(
            day: calendar.startOfDay(for: now),
            meals: meals,
            workoutMinute: input.isTrainingDay && !input.trainedToday ? input.workoutMinute : nil
        )
    }

    /// The training half of the payload. Separate from `build` because
    /// it's the only part with real derivation in it, and because the
    /// tests want to pin the week boundary without constructing a full
    /// dose + nutrition fixture.
    ///
    /// `workouts` is whatever recent slice the caller has to hand — it
    /// may include the in-progress session and sessions from earlier
    /// weeks. Both are filtered out here so the call site stays a
    /// single bounded fetch.
    static func training(
        from workouts: [WorkoutSession],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> TrainingSnapshot {
        let finished = workouts.filter { !$0.isActive }
        let thisWeek: [WorkoutSession]
        if let week = calendar.dateInterval(of: .weekOfYear, for: now) {
            thisWeek = finished.filter { $0.dayAnchor >= week.start && $0.dayAnchor < week.end }
        } else {
            thisWeek = []
        }

        return TrainingSnapshot(
            lastWorkout: finished
                .max { lhs, rhs in
                    (lhs.finishedAt ?? .distantPast) < (rhs.finishedAt ?? .distantPast)
                }
                .map { summary(of: $0) },
            workoutsThisWeek: TrainingWeekEngine.trainedDaysThisWeek(finished, now: now, calendar: calendar),
            weeklySetCount: thisWeek.reduce(0) { $0 + $1.completedSetCount },
            weeklyVolumeKg: thisWeek.reduce(0) { $0 + $1.totalVolumeKg },
            trainingDays: Set(thisWeek.map { midday(of: $0.dayAnchor, in: calendar) })
                .sorted()
        )
    }

    /// The training fields of `WidgetData`, grouped so `build` reads as
    /// one assembly step rather than four.
    struct TrainingSnapshot: Equatable {
        var lastWorkout: WidgetWorkoutSummary?
        /// Distinct trained days this week (`TrainingWeekEngine`), the
        /// same count Today and Train compare to the days-per-week target.
        var workoutsThisWeek: Int
        var weeklySetCount: Int
        var weeklyVolumeKg: Double
        /// Midday of each day this week with a finished session, oldest first.
        var trainingDays: [Date]
    }

    /// The widget matches training days by calendar day in whatever time
    /// zone it is in. Midnight would slide to the previous evening after
    /// a trip west; midday stays on its day for any offset up to 12 hours.
    private static func midday(of date: Date, in calendar: Calendar) -> Date {
        calendar.startOfDay(for: date).addingTimeInterval(12 * 60 * 60)
    }

    private static func summary(of session: WorkoutSession) -> WidgetWorkoutSummary {
        // Callers filter to sealed sessions, so the fallback is only
        // ever reached if that invariant breaks — a zero-minute
        // workout beats a crash on the home screen.
        let finishedAt = session.finishedAt ?? session.startedAt
        return WidgetWorkoutSummary(
            name: session.name ?? "",
            startedAt: session.dayAnchor,
            finishedAt: finishedAt,
            setCount: session.completedSetCount,
            volumeKg: session.totalVolumeKg,
            durationMinutes: session.finishedAt == nil ? 0 : session.elapsedSeconds() / 60
        )
    }
}
