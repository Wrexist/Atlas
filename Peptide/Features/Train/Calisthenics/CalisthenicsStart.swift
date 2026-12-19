import Foundation

/// Starts today's calisthenics session from the ladders, lightened by the
/// same signals the gym workout uses: a lighter day (sleep, recovery,
/// shift, illness) and a deload week. The Train card's Start and the Now
/// card's calisthenics row both start it here.
@MainActor
enum CalisthenicsStart {
    static func start(_ preferences: CalisthenicsPreferences, history: [WorkoutSession], dataStore: DataStore, now: Date = .now) {
        let service = WorkoutSessionService.shared
        let logs = CalisthenicsSessionEngine.logs(from: history)
        // Stress shortens the session but keeps the usual work.
        let reason = NowInputReader.lighterDay(dataStore: dataStore, readiness: service.readiness, now: now)
        let lighterDay = reason != nil && reason != .highStress
        let deload = !service.isDeloadDeclined
            && DeloadEngine.reason(
                history: history,
                now: now,
                calendar: .current,
                plan: dataStore.profile.program,
                week: service.deloadWeek(dataStore: dataStore, now: now)
            ) != nil
        let routine = CalisthenicsSessionEngine.routine(
            statuses: CalisthenicsSessionEngine.statuses(preferences, logs: logs, now: now),
            logs: logs,
            lighterDay: lighterDay,
            deload: deload,
            now: now
        )
        service.startWorkout(routine: routine, linksRoutine: false, now: now)
    }
}
