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
    }

    static func input(_ sources: Sources) -> NowActionEngine.Input {
        let checklist = sources.checklist
        // A time at work moves as its reminder does; one with no room
        // left keeps its time, and the checklist already rests the workout.
        func minute(_ kind: DailyReminderKind) -> Int {
            let slot = sources.reminders.slot(kind)
            let planned = slot.hour * 60 + slot.minute
            return WorkScheduleEngine.minute(for: planned, rule: WorkScheduleEngine.rule(for: kind), blocks: kind == .workout ? sources.trainingWork : sources.work, tuning: sources.tuning[kind] ?? WorkScheduleEngine.Tuning()) ?? planned
        }
        return NowActionEngine.Input(
            checkedIn: sources.checkedIn,
            weighedIn: checklist.weightTodayKg != nil,
            loggedMeals: checklist.loggedMeals,
            countedMeals: checklist.goals.meals,
            mealMinutes: [
                .breakfast: minute(.breakfast),
                .lunch: minute(.lunch),
                .dinner: minute(.dinner),
            ],
            weighInMinute: minute(.weighIn),
            isTrainingDay: checklist.isTrainingDay,
            trainedToday: checklist.trainedToday,
            workoutActive: sources.workoutActive,
            workoutMinute: minute(.workout),
            nextRoutine: checklist.isTrainingDay ? sources.routine : nil,
            proteinRemainingG: sources.proteinTargetG.map { max(0, $0 - sources.proteinEatenG) },
            waterDone: !checklist.tracksWater || checklist.waterProgress >= 1,
            openDoses: sources.openDoses,
            box: sources.box,
            needsClose: sources.tonight == nil,
            bedtimeMinute: bedtimeMinute(tonight: sources.tonight, plan: sources.plan),
            deloadAheadWeek: checklist.isTrainingDay ? sources.deloadAheadWeek : nil
        )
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
}
