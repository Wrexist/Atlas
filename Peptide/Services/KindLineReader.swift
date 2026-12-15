import Foundation

/// Reads yesterday and the mood logs from the store for the kind lines on
/// Today. The engines stay pure; this is where they meet the data.
@MainActor
enum KindLineReader {

    /// This morning's self-compassion line, if yesterday calls for one.
    static func selfCompassion(
        dataStore: DataStore,
        now: Date = Date(),
        calendar: Calendar = .current,
        defaults: UserDefaults = .standard
    ) -> SelfCompassionEngine.Trigger? {
        #if DEBUG
        if KindFixture.isRequested { return .workout }
        #endif
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) else { return nil }
        return SelfCompassionEngine.trigger(
            yesterday: day(yesterday, dataStore: dataStore, calendar: calendar, defaults: defaults),
            now: now,
            calendar: calendar,
            dismissedDay: defaults.string(forKey: SelfCompassionEngine.dismissedDayKey)
        )
    }

    /// Puts this morning's line away until tomorrow.
    static func dismissSelfCompassion(now: Date = Date(), calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        defaults.set(DayKey.dashed(now, calendar: calendar), forKey: SelfCompassionEngine.dismissedDayKey)
    }

    /// The daily check-in's moods, as the safety check reads them.
    static func moodLogs(dataStore: DataStore) -> [LowMoodSafetyEngine.MoodLog] {
        dataStore.profile.outcomeHistory.map { LowMoodSafetyEngine.MoodLog(date: $0.date, mood: $0.mood) }
    }

    private static func day(_ day: Date, dataStore: DataStore, calendar: Calendar, defaults: UserDefaults) -> SelfCompassionEngine.Yesterday {
        let profile = dataStore.profile
        let plannedRest = EveningClose.plannedRest(for: day, calendar: calendar, defaults: defaults)
        var yesterday = SelfCompassionEngine.Yesterday()
        yesterday.plannedRest = plannedRest == true
        yesterday.workoutPlanned = !TodayChecklistEngine.isPaused(day, profile: profile, calendar: calendar)
            && (plannedRest == false || (plannedRest == nil && isPreferredTrainingDay(day, profile: profile, calendar: calendar)))
        yesterday.workoutDone = dataStore.hasTrained(on: day, calendar: calendar)
            || ((dataStore.recentRunsAndRides ?? []) + dataStore.recentDives).contains { calendar.isDate($0.end, inSameDayAs: day) }
        yesterday.habitLetGo = profile.habitEntries.contains { $0.isSkipped && calendar.isDate($0.date, inSameDayAs: day) }
        yesterday.proteinEatenG = dataStore.consumption(for: day).proteinG
        yesterday.proteinTargetG = profile.nutritionTargets?.proteinG
        yesterday.mealsLogged = profile.mealHistory.filter { calendar.isDate($0.date, inSameDayAs: day) }.count
        return yesterday
    }

    /// Only weekdays the user picked count as planned without a close:
    /// the weekly-target fallback can't say which day was meant.
    private static func isPreferredTrainingDay(_ day: Date, profile: UserProfile, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: day)
        guard profile.trainingPreferences?.preferredDays.contains(where: { $0.calendarWeekdayValue == weekday }) == true else { return false }
        return WorkScheduleEngine.hasRoomToTrain(on: day, schedule: profile.workSchedule?.planning(.training), calendar: calendar)
    }
}
