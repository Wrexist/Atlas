import Foundation

/// The things that make a day "logged" — the main meals the user eats,
/// the day's training (or rest), the step goal, water, and the morning
/// weigh-in — reduced to one value Today's checklist renders. Pure so the
/// done-rules live in one tested place. The meals and the water goal
/// come from the profile's `DailyChecklistGoals`.
enum TodayChecklistEngine {
    enum Item: String, CaseIterable, Identifiable, Sendable {
        case meals, training, steps, water, weight
        var id: String { rawValue }
    }

    /// The meals a user can count toward the checklist. Snacks stay a
    /// bonus, never a gap.
    static let countableMeals: [MealCategory] = [.breakfast, .lunch, .dinner]

    struct State: Equatable, Sendable {
        var loggedMeals: Set<MealCategory>
        var trainedToday: Bool
        var isTrainingDay: Bool
        var waterFluidOunces: Double
        var weightTodayKg: Double?
        /// The meal whose time-of-day window `now` falls in; `.snack`
        /// outside all three.
        var currentMeal: MealCategory
        /// The day's steps from Health; nil when Health has no step
        /// data, which drops the steps row instead of leaving it
        /// unreachable.
        var steps: Double? = nil
        var stepGoal: Int = StepGoalEngine.defaultGoal
        /// The meals counted and the water goal. Snacks are a bonus, not
        /// a gap, unless the user counts them.
        var goals: DailyChecklistGoals = .default
        /// False for a user who neither set a water goal nor logged water
        /// in the past week, so Today's goal ring and the checklist don't
        /// wait on a goal they don't track.
        var tracksWater = true
        /// Rows another Today card already shows — the Training card, the
        /// Steps card — so the checklist doesn't ask the same question
        /// twice. Hiding that card in Edit Today brings its row back.
        var coveredElsewhere: Set<Item> = []
        /// The minute of the day each row is usually done, so the rows
        /// read in the order the day runs. Rows without one follow.
        var usualMinutes: [Item: Int] = [:]

        /// The rows this day has, in display order.
        var items: [Item] {
            TodayChecklistEngine.ordered(
                Item.allCases.filter {
                    ($0 != .steps || steps != nil) && ($0 != .water || tracksWater) && !coveredElsewhere.contains($0)
                },
                by: usualMinutes
            )
        }

        /// The first unlogged main meal from the current window on. Nil
        /// once every remaining window has passed, so a skipped
        /// breakfast isn't pitched as "next" in the evening.
        var nextMeal: MealCategory? {
            let order = MealCategory.allCases
            guard let current = order.firstIndex(of: currentMeal) else { return nil }
            return goals.meals.first { meal in
                (order.firstIndex(of: meal) ?? 0) >= current && !loggedMeals.contains(meal)
            }
        }

        var loggedMainMealCount: Int {
            goals.meals.filter(loggedMeals.contains).count
        }

        var mainMealCount: Int { goals.meals.count }

        var waterProgress: Double {
            guard goals.waterFluidOunces > 0 else { return 0 }
            return min(1, waterFluidOunces / goals.waterFluidOunces)
        }

        var stepProgress: Double {
            StepGoalEngine.progress(steps: steps ?? 0, goal: stepGoal)
        }

        func isDone(_ item: Item) -> Bool {
            switch item {
            case .meals:    loggedMainMealCount == mainMealCount
            // A rest day is a planned outcome, so it counts as done.
            case .training: trainedToday || !isTrainingDay
            case .steps:    steps.map { StepGoalEngine.isMet(steps: $0, goal: stepGoal) } ?? false
            case .water:    waterProgress >= 1
            case .weight:   weightTodayKg != nil
            }
        }

        var completedCount: Int {
            items.filter(isDone).count
        }
    }

    /// Earliest usual minute first; rows without one, and ties, keep
    /// their fixed order.
    static func ordered(_ items: [Item], by minutes: [Item: Int]) -> [Item] {
        items.enumerated()
            .sorted { lhs, rhs in
                let left = minutes[lhs.element] ?? .max
                let right = minutes[rhs.element] ?? .max
                return left != right ? left < right : lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// When each row usually happens, from the Now card's plan: reminder
    /// times moved around work, learned times and a late wake. The meals
    /// row sits at the next meal still open, as the Now card reads its
    /// windows, so a skipped breakfast doesn't hold it at 8:30 by lunch.
    /// Steps and water run all day.
    static func usualMinutes(_ plan: NowActionEngine.Input, minute now: Int) -> [Item: Int] {
        let meals = countableMeals.filter(plan.countedMeals.contains)
        let unlogged = meals.filter { !plan.loggedMeals.contains($0) }
        let open = unlogged.first { meal in
            plan.mealMinutes[meal].map { now < NowActionEngine.windowEnd(meal, planned: $0) } ?? true
        }
        let meal = open ?? unlogged.first ?? meals.first
        var minutes: [Item: Int] = [.weight: plan.weighInMinute, .training: plan.workoutMinute]
        minutes[.meals] = meal.flatMap { plan.mealMinutes[$0] }
        return minutes
    }

    /// Whether a routine pause covers `day`. A pause ended early frees
    /// the day it was ended on.
    static func isPaused(_ day: Date, profile: UserProfile, calendar: Calendar) -> Bool {
        guard let pause = profile.routinePause else { return false }
        return pause.dayKeys.contains(DayKey.compact(day, calendar: calendar))
            && calendar.startOfDay(for: day) < calendar.startOfDay(for: pause.resumeAt)
    }

    static func state(
        profile: UserProfile,
        consumption: DailyConsumption,
        trainedToday: Bool,
        weekTrainedDays: Int = 0,
        steps: Double? = nil,
        plannedRestDay: Bool? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> State {
        State(
            loggedMeals: Set(profile.mealHistory
                .filter { calendar.isDate($0.date, inSameDayAs: now) }
                .map(\.category)),
            trainedToday: trainedToday,
            // A paused day (sick, travel, time off) is rest unless a session
            // was logged anyway; an injury placed on one area trains around
            // it. Else last night's close decides the day, and without one a
            // day whose work leaves no room for a session is rest.
            isTrainingDay: (trainedToday || !isPaused(now, profile: profile, calendar: calendar)
                || InjuryEngine.trainsAround(profile.routinePause))
                && (plannedRestDay.map { !$0 } ?? (isTrainingDay(
                preferences: profile.trainingPreferences,
                trainedToday: trainedToday,
                weekTrainedDays: weekTrainedDays,
                now: now,
                calendar: calendar
            ) && WorkScheduleEngine.hasRoomToTrain(on: now, schedule: profile.workSchedule?.planning(.training), calendar: calendar))),
            waterFluidOunces: consumption.waterFluidOunces,
            weightTodayKg: profile.weightHistory
                .filter { calendar.isDate($0.date, inSameDayAs: now) }
                .max { $0.date < $1.date }?
                .kg,
            currentMeal: MealCategory.auto(for: now, calendar: calendar),
            steps: steps,
            stepGoal: (profile.trainingPreferences ?? TrainingPreferences()).stepGoal,
            goals: profile.checklistGoalsOrDefault,
            tracksWater: tracksWater(profile: profile, now: now, calendar: calendar)
        )
    }

    /// Days back a water log keeps water among Today's goals.
    static let waterTrackingLookbackDays = 7

    /// True once the user set a water goal, or logged water on the day or
    /// in the week before it.
    static func tracksWater(profile: UserProfile, now: Date, calendar: Calendar) -> Bool {
        if profile.checklistGoals != nil { return true }
        let end = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -waterTrackingLookbackDays, to: end) else { return false }
        return profile.dailyConsumption.values.contains { day in
            let dayStart = calendar.startOfDay(for: day.date)
            return dayStart >= start && dayStart <= end && day.waterFluidOunces > 0
        }
    }

    /// A picked weekday is a training day. With no weekdays picked, the
    /// weekly target decides: until it's met every day is a training day,
    /// and once it is the remaining days are recovery. `weekTrainedDays`
    /// is the distinct days with a finished session in the day's week up
    /// to the end of it (`TrainingWeekEngine`).
    static func isTrainingDay(
        preferences: TrainingPreferences?,
        trainedToday: Bool,
        weekTrainedDays: Int,
        now: Date,
        calendar: Calendar
    ) -> Bool {
        let preferences = preferences ?? TrainingPreferences()
        guard preferences.preferredDays.isEmpty else {
            let weekday = calendar.component(.weekday, from: now)
            return preferences.preferredDays.contains { $0.calendarWeekdayValue == weekday }
        }
        return trainedToday || weekTrainedDays < TrainingPreferences.weeklyTargetDays(preferences)
    }

    /// One tap on the water row: a 250 mL glass in metric, 8 oz in
    /// imperial — the smallest quick-add chip on the Meals tab.
    static func glassFluidOunces(for unit: MeasurementUnit) -> Double {
        unit == .metric ? 250 / 29.5735 : 8
    }
}
