import Foundation

@MainActor @Observable
final class WorkoutRecapStore {
    private(set) var session: WorkoutSession
    private(set) var summary: WorkoutRecapEngine.Summary?
    private(set) var week: WorkoutRecapEngine.Week?
    private(set) var metadataUnavailable = false
    private(set) var historyUnavailable = false
    /// XP and level this workout earned. Only for a fresh save: a recap
    /// reopened from history doesn't replay the level-up.
    private(set) var levelGain: TrainingLevelEngine.Gain?
    /// Calisthenics ladders this workout moved up. Only for a fresh save,
    /// with calisthenics on.
    private(set) var unlocks: [SkillLadderEngine.Status] = []
    /// The session `levelGain` was worked out for, so a scene or day
    /// refresh that changed nothing doesn't recount the XP.
    @ObservationIgnored private var levelGainSession: WorkoutSession?
    /// Set once the user saves an edit, so the summary stops celebrating
    /// records the edit may have removed.
    private(set) var wasEdited = false
    /// A recap reopened from history doesn't replay the level gain.
    private let isReopened: Bool

    init(session: WorkoutSession, isReopened: Bool = false) {
        self.session = session
        self.isReopened = isReopened
    }

    func load(now: Date = Date(), calendar: Calendar = .current) async {
        let library = ExerciseLibrary.shared
        await library.load()
        refresh(now: now, calendar: calendar)
    }

    private func refresh(now: Date = Date(), calendar: Calendar = .current) {
        let library = ExerciseLibrary.shared
        let repo = SwiftDataRepository.shared
        library.attachCustomExercises(repo.loadCustomExercises())
        if let saved = repo.loadWorkoutSession(id: session.id) { session = saved }
        var history: [WorkoutSession] = []
        historyUnavailable = false
        // The workout's own week, as History files it: a session that ran
        // past midnight into a new week still counts in the week it began.
        let anchor = session.dayAnchor
        if let interval = calendar.dateInterval(of: .weekOfYear, for: anchor) {
            do { history = try repo.loadWorkoutRecapWeek(in: interval.start..<interval.end) }
            catch { historyUnavailable = true }
        } else { historyUnavailable = true }
        var catalog: [String: Exercise] = [:]
        for id in Set((history + [session]).flatMap { $0.exercises.map(\.exerciseID) }) {
            catalog[id] = library.lookup(id: id)
        }
        metadataUnavailable = !library.isLoaded
        summary = WorkoutRecapEngine.derive(session, catalog: catalog)
        week = historyUnavailable ? nil : WorkoutRecapEngine.week(
            sessions: history, catalog: catalog, anchor: anchor, now: now, calendar: calendar)
        if !isReopened, levelGainSession != session {
            // The revision-cached history, not a fresh full decode on the
            // main actor while the ring animates. A cache from before this
            // save still works: `gain` counts only earlier sessions.
            let history = DataStore.current?.finishedWorkoutHistory() ?? repo.loadAllWorkoutSessions()
            levelGain = TrainingLevelEngine.gain(for: session, history: history)
            unlocks = Self.ladderUnlocks(for: session, history: history, now: now, calendar: calendar)
            levelGainSession = session
        }
    }

    /// The ladders' steps without this workout against with it. The
    /// history cache may already hold the save, so it's taken out first.
    private static func ladderUnlocks(
        for session: WorkoutSession, history: [WorkoutSession], now: Date, calendar: Calendar
    ) -> [SkillLadderEngine.Status] {
        guard let preferences = DataStore.current?.profile.trainingPreferences?.calisthenics,
              preferences.enabled else { return [] }
        let earlier = history.filter { $0.id != session.id }
        let earlierLogs = CalisthenicsSessionEngine.logs(from: earlier)
        let before = CalisthenicsSessionEngine.statuses(preferences, logs: earlierLogs, now: now, calendar: calendar)
        let after = CalisthenicsSessionEngine.statuses(
            preferences, logs: CalisthenicsSessionEngine.logs(from: earlier + [session]), now: now, calendar: calendar)
        return CalisthenicsSessionEngine.unlocks(before: before, after: after, earlierLogs: earlierLogs)
    }

    func saveEdits(_ edited: WorkoutSession) throws {
        try WorkoutEditValidation.validate(edited, original: session)
        try SwiftDataRepository.shared.saveWorkoutDurably(edited)
        let affected = Set((session.exercises + edited.exercises).map(\.exerciseID))
        session = edited
        wasEdited = true
        DataStore.current?.workoutWasEdited(exerciseIDs: affected)
        refresh()
    }
}
