import Foundation

/// Gathers `SupplementAdviceEngine.Signals` from the meal log, finished
/// workouts and Health, and remembers on this device which suggestions
/// the user turned down.
@MainActor
enum SupplementAdviceCollector {

    static let windowDays = 14

    static func signals(dataStore: DataStore, now: Date = Date(), calendar: Calendar = .current) async -> SupplementAdviceEngine.Signals {
        var signals = SupplementAdviceEngine.Signals(month: calendar.component(.month, from: now))
        let today = calendar.startOfDay(for: now)
        // Completed days only: today's log is still filling up.
        let days = (1...windowDays).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map { dataStore.mealEntries(for: $0) }
        }
        SupplementAdviceEngine.dietSignals(days, into: &signals)
        signals.proteinTargetG = dataStore.profile.nutritionTargets.map { Double($0.proteinG) }
        let labs = dataStore.profile.labHistory
        signals.latestVitaminD = SupplementAdviceEngine.latest(.vitaminD, in: labs, now: now, calendar: calendar)
        signals.latestFerritin = SupplementAdviceEngine.latest(.ferritin, in: labs, now: now, calendar: calendar)

        if let since = calendar.date(byAdding: .day, value: -28, to: today) {
            signals.strengthSessionsLast28Days = dataStore.finishedWorkoutHistory()
                .filter { $0.startedAt >= since && $0.completedSetCount > 0 }
                .count
        }

        let health = HealthKitService.shared
        signals.averageSleepHours = await health.averageSleepHours(days: windowDays)
        // One extra day, so the window still spans windowDays once today is left out.
        signals.averageDaylightMinutes = HealthKitService.averageOfCompletedDays(
            await health.dailyDaylightMinutes(days: windowDays + 1), startOfToday: today
        )
        return signals
    }

    // MARK: - Dismissals

    private static let dismissedKey = "atlas.supplementAdvice.dismissed.v1"

    static func dismissed(defaults: UserDefaults = .standard) -> [String: Date] {
        guard let data = defaults.data(forKey: dismissedKey),
              let decoded = try? JSONDecoder().decode([String: Date].self, from: data)
        else { return [:] }
        return decoded
    }

    // MARK: - Kept reminder times

    private static let keptKey = "atlas.supplementRhythm.kept.v1"

    /// Supplement ids whose reminder the user kept, with when.
    static func keptTimes(defaults: UserDefaults = .standard) -> [String: Date] {
        guard let data = defaults.data(forKey: keptKey),
              let decoded = try? JSONDecoder().decode([String: Date].self, from: data)
        else { return [:] }
        return decoded
    }

    static func keepTime(_ supplementID: UUID, now: Date = Date(), defaults: UserDefaults = .standard) {
        var current = keptTimes(defaults: defaults)
        current[supplementID.uuidString] = now
        guard let data = try? JSONEncoder().encode(current) else { return }
        defaults.set(data, forKey: keptKey)
    }

    static func dismiss(_ catalogID: String, now: Date = Date(), defaults: UserDefaults = .standard) {
        var current = dismissed(defaults: defaults)
        current[catalogID] = now
        guard let data = try? JSONEncoder().encode(current) else { return }
        defaults.set(data, forKey: dismissedKey)
    }
}
