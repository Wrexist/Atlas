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
        return NowInputEngine.input(NowInputEngine.Sources(
            checklist: checklist,
            reminders: reminders,
            proteinTargetG: profile.nutritionTargets?.proteinG,
            proteinEatenG: dataStore.consumption(for: now).proteinG,
            checkedIn: dataStore.outcome(for: now) != nil,
            workoutActive: WorkoutSessionService.shared.activeSession != nil,
            // The rotation reads the whole history: only on a training day.
            routine: checklist.isTrainingDay ? todaysRoutine(planned: plan?.routineID, dataStore: dataStore) : nil,
            openDoses: dataStore.todayEntries.filter { !$0.completed }.map {
                NowActionEngine.Dose(name: $0.peptide.name, entryID: $0.id, minute: NowActionEngine.minuteOfDay($0.date))
            },
            box: box,
            useFirst: FridgeStore.shared.useFirstName(now: now),
            plan: plan,
            tonight: EveningClose.closed(on: now),
            work: WorkScheduleEngine.blocks(on: now, schedule: profile.workSchedule?.planning(.reminders), calendar: .current),
            trainingWork: WorkScheduleEngine.blocks(on: now, schedule: profile.workSchedule?.planning(.training), calendar: .current),
            tuning: Dictionary(uniqueKeysWithValues: DailyReminderKind.allCases.map { kind in
                let area: WorkSchedule.Area = kind == .workout ? .training : .reminders
                let slot = reminders.slot(kind)
                return (kind, profile.workSchedule?.planning(area)?.tuning(kind, planned: slot.hour * 60 + slot.minute) ?? WorkScheduleEngine.Tuning())
            }),
            deloadAheadWeek: deloadAheadWeek(dataStore: dataStore, checklist: checklist, now: now),
            wakeMinute: dataStore.todayWake.flatMap { wake in
                Calendar.current.isDate(wake, inSameDayAs: now) ? NowActionEngine.minuteOfDay(wake) : nil
            },
            lighterDay: lighterDay(dataStore: dataStore, now: now),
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
            fastWindow: FastingEngine.fastingWindowToday(FastingStore.shared.active, now: now, calendar: .current)
        ))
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
    /// ran late, last night was short, Health says recovery is low, or
    /// today's check-in says low energy. The Now card, the session builder
    /// and the workout's lowered loads all read it here. Nil when the user
    /// turned "Adapt to recovery" off.
    static func lighterDay(
        dataStore: DataStore,
        readiness: ReadinessEngine.Assessment? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> LighterDayEngine.Reason? {
        guard dataStore.profile.trainingPreferences?.adaptsToRecovery ?? true else { return nil }
        let work = dataStore.profile.workSchedule?.planning(.training)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let night = dataStore.todayNight.flatMap { calendar.isDate($0.end, inSameDayAs: now) ? $0 : nil }
        return LighterDayEngine.reason(
            yesterday: work?.shift(on: yesterday, calendar: calendar),
            commuteMinutes: work?.commuteMinutes ?? 0,
            asleepMinutes: night.map { Int($0.asleep / 60) },
            energy: dataStore.outcome(for: now)?.energy,
            readiness: readiness ?? WorkoutSessionService.shared.readiness
        )
    }

    /// What the input reads from stores that don't bump the DataStore
    /// revision: the fridge's boxes, the startable routines, today's
    /// readiness from Health and the open fast. A change
    /// re-plans the card and the widget.
    struct SourcesKey: Equatable {
        let boxes: [PrepBoxBatch]
        let routines: [UUID: String]
        let readiness: ReadinessEngine.Assessment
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
            consumption: dataStore.consumption(for: day),
            trainedToday: trained.trainedToday || dataStore.trainedInHealth(on: day, calendar: calendar),
            weekTrainedDays: trained.weekTrainedDays,
            // Last night's "Rest day" or "Train" is today's plan.
            plannedRestDay: EveningClose.plan(for: now, calendar: calendar)?.isRestDay,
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
    /// started, else the rotation's next.
    private static func todaysRoutine(planned id: UUID?, dataStore: DataStore) -> NowActionEngine.Routine? {
        TrainOverviewView.todaysRoutine(
            planned: id,
            from: RoutineStore.shared.routines,
            history: dataStore.finishedWorkoutHistory()
        )
        .map { NowActionEngine.Routine(id: $0.id, name: $0.name, isPlanned: $0.id == id) }
    }
}
