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
        // Only the morning shows a line; skip the reads the rest of the day.
        guard SelfCompassionEngine.isMorning(hour: calendar.component(.hour, from: now)),
              let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))
        else { return nil }
        return SelfCompassionEngine.trigger(
            yesterday: day(yesterday, dataStore: dataStore, now: now, calendar: calendar, defaults: defaults),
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

    private static func day(_ day: Date, dataStore: DataStore, now: Date, calendar: Calendar, defaults: UserDefaults) -> SelfCompassionEngine.Yesterday {
        let profile = dataStore.profile
        let plannedRest = EveningClose.plannedRest(for: day, calendar: calendar, defaults: defaults)
        let evidence = SelfCompassionEngine.WorkoutEvidence(
            closePlannedRest: plannedRest,
            paused: TodayChecklistEngine.isPaused(day, profile: profile, calendar: calendar),
            trainedInAtlas: dataStore.hasTrained(on: day, calendar: calendar),
            healthConnected: profile.healthConnected,
            healthRead: dataStore.externalWorkoutRead
        )
        var yesterday = SelfCompassionEngine.Yesterday()
        yesterday.plannedRest = plannedRest == true
        yesterday.workoutMissed = SelfCompassionEngine.missedPlannedWorkout(evidence, yesterday: day, now: now, calendar: calendar)
            && !weeklyTargetMet(through: day, dataStore: dataStore, calendar: calendar)
        yesterday.habitLetGo = profile.habitEntries.contains { $0.isSkipped && calendar.isDate($0.date, inSameDayAs: day) }
        yesterday.proteinEatenG = dataStore.consumption(for: day).proteinG
        yesterday.proteinTargetG = profile.nutritionTargets?.proteinG
        yesterday.mealsLogged = profile.mealHistory.filter { calendar.isDate($0.date, inSameDayAs: day) }.count
        return yesterday
    }

    /// Whether `day`'s week already had its target's worth of training
    /// days by the end of it, in Atlas or in Health. A missed session in
    /// a week that's already done isn't one to soften.
    private static func weeklyTargetMet(through day: Date, dataStore: DataStore, calendar: Calendar) -> Bool {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: day),
              let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))
        else { return false }
        let range = week.start..<min(week.end, dayEnd)
        let atlas = SwiftDataRepository.shared.loadWorkoutSessions(startedBetween: range)
            .filter { !$0.isActive }
            .map(\.dayAnchor)
        let health = Array(dataStore.externalWorkoutRead?.days ?? [])
        let trained = TrainingWeekEngine.trainedDays(dates: atlas + health, in: range, calendar: calendar)
        return trained >= TrainingPreferences.weeklyTargetDays(dataStore.profile.trainingPreferences)
    }
}
