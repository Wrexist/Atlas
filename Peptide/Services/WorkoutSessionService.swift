import Foundation
import OSLog
import UIKit

/// Owns the user's single in-progress workout session. The invariant
/// enforced here: at most one `WorkoutSession` has `finishedAt == nil`
/// at any time. Mutations go through this service so the SwiftData
/// row, the in-memory observable state, and (in a later commit) the
/// Live Activity and Watch stay consistent.
@MainActor @Observable
final class WorkoutSessionService {
    static let shared = WorkoutSessionService()

    /// The session the user is currently working on, or `nil` when no
    /// workout is in progress. Mutations flow through the helper
    /// methods below so external code doesn't reach in and break the
    /// "one active session at a time" invariant.
    private(set) var activeSession: WorkoutSession?
    private(set) var lastFinishError: String?
    /// The finish time of a failed finish attempt, so a retry records the
    /// moment the user first tapped Finish.
    private var pendingFinish: (sessionID: UUID, end: Date)?
    /// Set when `closeIfStale` closed a forgotten workout, so the Train
    /// tab can say so once. Cleared by `acknowledgeStaleClosure`.
    private(set) var staleClosure: StaleClosure?
    /// The exercise list before the last swap, while nothing else has
    /// changed since, so a mistaken tap can be taken back exactly.
    @ObservationIgnored private var swapUndo: SwapUndo?
    /// The set the last delete removed, so a mistaken delete (a logged set
    /// included) can be put back where it was. Observed: it opens the
    /// workout's Undo toast.
    private(set) var removedSet: RemovedSet?
    /// The routine slot's reps for entries swapped to another lift, which
    /// no longer match their slot by exercise id.
    @ObservationIgnored private var swappedTargets: [UUID: Int] = [:]

    /// The workout around the last swap. Focus is kept on both sides so
    /// Undo restores it only while nothing else (a pause, a skipped rest)
    /// moved it since.
    private struct SwapUndo {
        let focusBefore: WorkoutFocusState?
        let focusAfter: WorkoutFocusState?
        let before: [WorkoutExerciseEntry]
        let after: [WorkoutExerciseEntry]
        let replacedEntryID: UUID
        let newEntryID: UUID
    }

    struct RemovedSet: Equatable {
        let id = UUID()
        let entryID: UUID
        /// A swap with no logged sets keeps the entry id, so Undo checks
        /// the lift too and never files the set under the new one.
        let exerciseID: String
        let set: SetEntry
        let position: Int
        let sessionID: UUID
        /// Focus around the delete: deleting a just-logged set drops its
        /// rest, which Undo brings back while nothing else moved focus.
        let focusBefore: WorkoutFocusState?
        let focusAfter: WorkoutFocusState?
    }

    enum StaleClosure: Equatable {
        case discarded, finished
    }

    /// Today's readiness from Health, read when a workout starts. Normal
    /// until then, and whenever Health has nothing to say.
    private(set) var readiness = ReadinessEngine.Assessment.unknown
    /// Why today is a lighter day, readiness included: the same answer the
    /// Now card and the session builder read. Re-read with readiness.
    private(set) var lighterDay: LighterDayEngine.Reason?
    /// The last readiness read from real Health data. Saved so a relaunch
    /// in the background — where the locked device answers every Health
    /// read with nothing — keeps today's low-recovery adjustment.
    @ObservationIgnored private var lastReadiness: ReadinessEngine.Reading? = WorkoutSessionService.loadLastReadiness() {
        didSet { Self.saveLastReadiness(lastReadiness) }
    }
    private nonisolated static let lastReadinessKey = "workout.lastReadiness.v1"
    /// Why this week calls for a deload, read from finished workouts when
    /// a workout starts.
    private(set) var deload: DeloadEngine.Reason?
    /// Health's nights from about the last two weeks, for the deload's
    /// look at last week's sleep, and the week they were read in. Read
    /// once a week: last week's nights have all ended by Monday.
    @ObservationIgnored private var deloadNights: (weekStart: Date, nights: [SleepScoreEngine.Night])?
    /// The first weeks back after a break from lifting, read from finished
    /// workouts when a workout starts. Kept readable for a "Welcome back"
    /// line.
    private(set) var returnRamp: ReturnRampEngine.Ramp?
    /// The workout the user switched back to normal suggestions for.
    private(set) var normalSuggestionsSessionID: UUID? = UserDefaults.standard
        .string(forKey: WorkoutSessionService.normalSuggestionsKey).flatMap(UUID.init(uuidString:))

    private static let normalSuggestionsKey = "workout.normalSuggestionsSessionID"
    static let deloadDeclineKey = "workout.deloadDecline.v1"
    /// The week the user turned the deload down, so later workouts that
    /// week start at normal loads instead of asking again.
    private var deloadDecline: DeloadEngine.Decline? {
        get {
            UserDefaults.standard.data(forKey: Self.deloadDeclineKey)
                .flatMap { try? JSONDecoder().decode(DeloadEngine.Decline.self, from: $0) }
        }
        set {
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else {
                UserDefaults.standard.removeObject(forKey: Self.deloadDeclineKey)
                return
            }
            UserDefaults.standard.set(data, forKey: Self.deloadDeclineKey)
        }
    }
    /// The routine the active workout was started from, for its targets
    /// when the session links no stored routine (a builder session, a
    /// template, or one deleted mid-workout). Saved so a relaunch mid-workout
    /// keeps its targets and in-workout adaptation.
    @ObservationIgnored private var seedRoutine: SeedRoutine? = SeedRoutine.load() {
        didSet { SeedRoutine.save(seedRoutine) }
    }

    /// What the most recent set completion did to its exercise's pending
    /// sets, so editing or unchecking that set can take it back. Saved so a
    /// correction after a relaunch mid-rest still re-decides the lowered sets.
    /// Entry ids are unique per workout, so a stale record never matches.
    @ObservationIgnored private var lastCompletion: SetCompletionEffect? = SetCompletionEffect.load() {
        didSet { SetCompletionEffect.save(lastCompletion) }
    }

    /// How recently a session must have started for a second `startWorkout`
    /// to be treated as a duplicate tap rather than a fresh workout. Roughly
    /// the SwiftUI re-render window.
    static let duplicateStartWindow: TimeInterval = 2

    private init() {
        // Re-hydrate the session this device was running when the process
        // was suspended so the user picks up where they left off. An
        // unfinished row synced in from another device stays that device's.
        // Open the repository before reading the claim: its first open can
        // record one (the UI-test fixture does), and a claim read earlier
        // would miss it.
        let unfinished = SwiftDataRepository.shared.loadUnfinishedWorkoutSessions()
        activeSession = WorkoutSessionClaim.load().adoptable(from: unfinished)
        // The restored workout's sets already carry this adjustment, so it is
        // set directly rather than through a reseed.
        readiness = ReadinessEngine.retained(fresh: .unknown, last: lastReadiness, now: Date(), calendar: .current)
        // DataStore isn't ready yet, so the lighter day can't be read. A
        // restored workout keeps the one its sets were lowered for; the next
        // readiness refresh (Today, or the restore below) reads it properly.
        lighterDay = activeSession?.adjustment == .lowRecovery
            ? LighterDayEngine.reason(yesterday: nil, commuteMinutes: 0, asleepMinutes: nil, readiness: readiness) ?? .lowRecovery
            : nil
        // A background relaunch on a locked device couldn't read Health.
        NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.activeSession != nil else { return }
                await self.refreshReadiness()
            }
        }
        // Deferred: clearing an expired rest and closing both reach
        // DataStore, which reads `.shared` — still mid-initialisation here.
        Task { [weak self] in
            // The Live Activity and the Watch name the current exercise,
            // which reads "Unknown exercise" until the library has loaded.
            await ExerciseLibrary.shared.load()
            guard let self else { return }
            // An activity outlives the process, so a relaunch can inherit
            // one whose workout is long gone — or lose one whose workout isn't.
            WorkoutLiveActivityService.shared.reconcile(active: self.activeSession)
            DataStore.current?.pushWorkoutToWatch()
            DataStore.current?.pushTrainingCatalogToWatch()
            self.reconcileRest()
            self.closeIfStale()
            self.closeStaleOrphans()
            if let session = self.activeSession {
                self.deload = self.dueDeload(now: session.startedAt, sessionID: session.id)
                self.returnRamp = self.dueReturnRamp(now: session.startedAt, excluding: session.id)
                await self.refreshReadiness()
            }
        }
    }

    // MARK: - Lifecycle

    /// Begin a new session, optionally seeded from a routine.
    ///
    /// Idempotent under rapid double-tap and concurrent UI surfaces:
    /// if a session was started within the last 2 seconds (typical
    /// SwiftUI re-render window), the existing one is returned
    /// instead of being replaced. The destructive "discard the old
    /// workout to start a new one" path is reserved for the explicit
    /// UI alert that confirms the action.
    ///
    /// `linksRoutine` is false when `routine` is only a template built for
    /// the occasion (repeating an ad-hoc workout), so the session doesn't
    /// point at a routine that isn't in the library.
    ///
    /// `now` is the start instant, injectable so the duplicate window can
    /// be tested without waiting it out.
    @discardableResult
    func startWorkout(routine: Routine? = nil, linksRoutine: Bool = true, now: Date = Date()) -> WorkoutSession {
        if let existing = activeSession {
            if existing.startedAt.timeIntervalSince(now) > -Self.duplicateStartWindow {
                // Recently-started session — collapse the duplicate
                // start (deep link + tab tap, two finger taps on the
                // CTA, etc.) into the existing session instead of
                // discarding the user's data.
                return existing
            }
            discardWorkout()
        }
        // Cleared before seeding so the seed — and every "previous" hint for
        // the rest of this workout — reads history as it stands right now.
        cancelFinishAttempt()
        invalidatePreviousSetCache()
        deload = dueDeload(now: now, sessionID: nil)
        returnRamp = dueReturnRamp(now: now, excluding: nil)
        // Today's shift, sleep and check-in, in case the last read was
        // yesterday's; the readiness refresh after the start re-reads Health.
        lighterDay = DataStore.current.flatMap { NowInputReader.lighterDay(dataStore: $0, readiness: readiness, now: now) }
        // Seed from the routine before the session exists, so the weight
        // lookup below still sees the *previous* workout as the newest one.
        let exercises: [WorkoutExerciseEntry] = routine.map { routine in
            RoutineSeedEngine.sessionExercises(
                for: routine,
                isHold: { ExerciseLibrary.shared.lookup(id: $0)?.isHold == true }
            ) { exerciseID in
                lastCompletedSet(forExerciseID: exerciseID)
            }
            .map { entry in
                var entry = entry
                // The routine's own note for the slot wins: it is what the
                // user wrote into the plan. Otherwise the last workout's note.
                entry.note = entry.note ?? previousNote(forExerciseID: entry.exerciseID)
                return seeded(entry, routine: routine, adjustment: proposedAdjustment)
            }
        } ?? []

        let session = WorkoutSession(
            name: routine?.name,
            routineID: linksRoutine ? routine?.id : nil,
            startedAt: now,
            exercises: exercises,
            focus: WorkoutFocusState(
                selectedEntryID: exercises.first?.id,
                adjustment: appliedAdjustment(proposedAdjustment, to: exercises, routine: routine)
            )
        )
        activeSession = session
        WorkoutSessionClaim.save(.session(session.id))
        seedRoutine = routine.map { SeedRoutine(sessionID: session.id, routine: $0) }
        SwiftDataRepository.shared.upsertWorkoutSession(session)
        WorkoutLiveActivityService.shared.start(session)
        DataStore.current?.refreshTrainingGlanceables()
        // Drops today's "Training day" reminder before the phone locks.
        replanRemindersInBackground()
        AppLog.training.info("Workout started (id: \(session.id, privacy: .public))")
        Task { await refreshReadiness() }
        return session
    }

    /// Finish-result bundle so the WorkoutFinishView can render PR
    /// detections without re-calling PRDetectionService.ingest (which
    /// mutates the records on first call and returns [] on every
    /// subsequent call against the same session — audit Train H4:
    /// "PR celebrations never fire on the finish screen").
    struct FinishedWorkout {
        let session: WorkoutSession
        let detectedPRs: [PRDetectionService.DetectedPR]
    }

    /// Mark the session complete. Returns the finished session for
    /// the finish-screen render path; the service drops its
    /// `activeSession` so the next `startWorkout` is unambiguous.
    /// `end` is the recorded finish time — earlier than now only when a
    /// forgotten workout is closed after the fact.
    @discardableResult
    func finishWorkout(perceivedEffort: Int? = nil, note: String? = nil, at end: Date = Date()) -> FinishedWorkout? {
        guard var session = activeSession else { return nil }
        guard session.completedSetCount > 0 else {
            lastFinishError = String(localized: "Complete at least one working set before finishing.")
            return nil
        }
        // Everything but the end time comes from the live session: sets
        // logged from the Watch or Live Activity while the error showed
        // must reach the saved workout.
        let finishedAt = pendingFinish.flatMap { $0.sessionID == session.id ? $0.end : nil } ?? end
        pendingFinish = (session.id, finishedAt)
        session.focus?.resume(at: finishedAt)
        session.focus?.rest = nil
        session.finishedAt = finishedAt
        session.perceivedEffort = perceivedEffort
        session.note = note
        do { try SwiftDataRepository.shared.saveWorkoutDurably(session) }
        catch {
            lastFinishError = error.localizedDescription
            return nil
        }
        lastFinishError = nil
        pendingFinish = nil
        NotificationService.cancelOneShot(id: restNotificationID(for: session.id))
        let detections = PRDetectionService.shared.ingest(session: session)
        activeSession = nil
        removedSet = nil
        WorkoutSessionClaim.save(.idle)
        lastCompletion = nil
        seedRoutine = nil
        invalidatePreviousSetCache()
        WorkoutLiveActivityService.shared.finish(session)
        if HealthSyncSettings.isEnabled {
            Task { await HealthKitService.shared.writeWorkout(session) }
        }
        // Reward training (and any new PR). Both this service and the
        // store are @MainActor, so the call is a direct hop.
        DataStore.current?.recordWorkoutFinished(detectedPRCount: detections.count)
        DataStore.current?.refreshTrainingGlanceables()
        AppLog.training.info("Workout finished (id: \(session.id, privacy: .public), sets: \(session.completedSetCount, privacy: .public), PRs: \(detections.count, privacy: .public))")
        return FinishedWorkout(session: session, detectedPRs: detections)
    }

    func cancelFinishAttempt() {
        pendingFinish = nil
        lastFinishError = nil
    }

    /// Drop the in-progress session without recording it. Called when
    /// the user taps Discard on the finish-confirmation alert.
    func discardWorkout() {
        cancelFinishAttempt()
        guard let session = activeSession else { return }
        NotificationService.cancelOneShot(id: restNotificationID(for: session.id))
        SwiftDataRepository.shared.deleteWorkoutSession(id: session.id)
        activeSession = nil
        removedSet = nil
        WorkoutSessionClaim.save(.idle)
        lastCompletion = nil
        seedRoutine = nil
        invalidatePreviousSetCache()
        WorkoutLiveActivityService.shared.endAll()
        DataStore.current?.refreshTrainingGlanceables()
        AppLog.training.info("Workout discarded (id: \(session.id, privacy: .public))")
    }

    /// Closes a workout left open for hours (see `WorkoutStalenessEngine`)
    /// through the normal finish / discard paths, so HealthKit, PRs, the
    /// Watch and widgets all hear about it. Runs on relaunch and whenever
    /// the app returns to the foreground.
    @discardableResult
    func closeIfStale(now: Date = Date()) -> StaleClosure? {
        // Finishing a copy that another device already finished would
        // overwrite that finish.
        reconcileWithStore()
        guard let session = activeSession else { return nil }
        let closure: StaleClosure
        switch WorkoutStalenessEngine.verdict(for: session, now: now) {
        case .keep:
            return nil
        case .discard:
            discardWorkout()
            closure = .discarded
        case .finish(let end):
            // A failed finish attempt's snapshot would override `end`.
            cancelFinishAttempt()
            guard finishWorkout(at: end) != nil else {
                cancelFinishAttempt()
                return nil
            }
            // Skip the Live Activity's summary beat: it celebrates a
            // workout that ended hours ago.
            WorkoutLiveActivityService.shared.endAll()
            closure = .finished
        }
        staleClosure = closure
        AppLog.training.info("Stale workout closed (id: \(session.id, privacy: .public), \(String(describing: closure), privacy: .public))")
        return closure
    }

    /// Closes in-progress rows other than `activeSession` — left by a crash
    /// or synced in from another device — with the same verdicts as
    /// `closeIfStale`. A fresh one may be live on the other device, so it
    /// stays until it idles out. No HealthKit write: the device that ran
    /// the workout owns that.
    func closeStaleOrphans(now: Date = Date()) {
        let repo = SwiftDataRepository.shared
        let orphans = repo.loadUnfinishedWorkoutSessions().filter { $0.id != activeSession?.id }
        var changed = false
        for var orphan in orphans {
            switch WorkoutStalenessEngine.verdict(for: orphan, now: now) {
            case .keep:
                continue
            case .discard:
                repo.deleteWorkoutSession(id: orphan.id)
            case .finish(let end):
                orphan.focus?.resume(at: end)
                orphan.focus?.rest = nil
                orphan.finishedAt = end
                repo.upsertWorkoutSession(orphan)
                PRDetectionService.shared.ingest(session: orphan)
            }
            changed = true
            AppLog.training.info("Orphaned workout closed (id: \(orphan.id, privacy: .public))")
        }
        if changed {
            invalidatePreviousSetCache()
            DataStore.current?.workoutHistoryDidChange()
            DataStore.current?.refreshTrainingGlanceables()
        }
    }

    /// Files a workout the Watch ran on its own while the phone was out of
    /// reach, through the same durable save, PR detection, HealthKit write
    /// and reward as a phone finish. Keyed by the Watch's id, so a copy
    /// delivered twice is filed once. True once the workout is on file
    /// (or had nothing worth filing), so the Watch can let it go; false
    /// when the save failed and the Watch should send it again.
    func importWatchWorkout(_ workout: WatchOfflineWorkout) -> Bool {
        let repo = SwiftDataRepository.shared
        guard repo.loadWorkoutSession(id: workout.id) == nil else { return true }
        guard let session = WatchWorkoutImportEngine.session(from: workout) else { return true }
        do { try repo.saveWorkoutDurably(session) }
        catch {
            AppLog.training.error("Watch workout import failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        let detections = PRDetectionService.shared.ingest(session: session)
        invalidatePreviousSetCache()
        if HealthSyncSettings.isEnabled {
            Task { await HealthKitService.shared.writeWorkout(session) }
        }
        DataStore.current?.recordWorkoutFinished(detectedPRCount: detections.count)
        DataStore.current?.refreshTrainingGlanceables()
        replanRemindersInBackground()
        AppLog.training.info("Watch workout imported (id: \(session.id, privacy: .public), sets: \(session.completedSetCount, privacy: .public))")
        return true
    }

    /// A Watch workout is usually filed while the app sleeps in the
    /// background, where no scene change re-plans the daily reminders, so
    /// today's "Time to train" would still fire after the workout.
    private func replanRemindersInBackground() {
        guard !ProcessInfo.processInfo.isRunningUnitTests, let dataStore = DataStore.current else { return }
        let backgroundTask = BackgroundTaskHandle(name: "Reminder reconcile")
        Task { @MainActor in
            await DailyReminderScheduler.reconcile(dataStore: dataStore)
            backgroundTask.end()
        }
    }

    /// Re-reads the in-progress session after an iCloud account switch,
    /// so the previous account's workout doesn't stay on screen.
    /// The memoised history and this week's deload belonged to the previous
    /// account too, so both are re-read from the new one.
    func reloadActiveSession() {
        activeSession = WorkoutSessionClaim.load().adoptable(
            from: SwiftDataRepository.shared.loadUnfinishedWorkoutSessions()
        )
        invalidatePreviousSetCache()
        // Every history-derived adjustment is re-read, as at launch, so none
        // lingers from the account signed out of.
        deload = activeSession.flatMap { dueDeload(now: $0.startedAt, sessionID: $0.id) }
        returnRamp = activeSession.flatMap { dueReturnRamp(now: $0.startedAt, excluding: $0.id) }
        Task { await refreshReadiness() }
        WorkoutLiveActivityService.shared.reconcile(active: activeSession)
    }

    /// Lets go of the active workout, without writing it, once a sync has
    /// brought its row back finished — by another device on this iCloud
    /// account. Saving the in-memory copy (any set tap, a Watch tap, a stale
    /// close) would otherwise reopen it or overwrite that device's sets, RPE,
    /// note and finish time, and file it in Health a second time.
    func reconcileWithStore() {
        guard let session = activeSession,
              SwiftDataRepository.shared.loadWorkoutSession(id: session.id)?.finishedAt != nil
        else { return }
        cancelFinishAttempt()
        NotificationService.cancelOneShot(id: restNotificationID(for: session.id))
        activeSession = nil
        removedSet = nil
        WorkoutSessionClaim.save(.idle)
        lastCompletion = nil
        seedRoutine = nil
        invalidatePreviousSetCache()
        WorkoutLiveActivityService.shared.endAll()
        DataStore.current?.pushWorkoutToWatch()
        DataStore.current?.refreshTrainingGlanceables()
        AppLog.training.info("Workout finished on another device (id: \(session.id, privacy: .public))")
    }

    func acknowledgeStaleClosure() {
        staleClosure = nil
    }

    // MARK: - Mutations

    func addExercise(_ exercise: Exercise) {
        guard var session = activeSession else { return }
        let nextIndex = session.exercises.count
        // Seed the first set with the user's last working weight /
        // reps for this exercise so they aren't staring at a 0kg
        // placeholder every time (audit Train M4). Default to a
        // conservative 8 reps when no history exists. A hold opens timed.
        let seed = lastCompletedSet(forExerciseID: exercise.id)
        let first = exercise.isHold || seed?.isTimed == true
            ? SetEntry.hold(index: 1, seconds: lastHoldSeconds(forExerciseID: exercise.id))
            : SetEntry(index: 1, weightKg: seed?.weightKg ?? 0, reps: seed?.reps ?? 8, measurement: seed?.measurement)
        let entry = progressed(WorkoutExerciseEntry(
            exerciseID: exercise.id,
            index: nextIndex,
            sets: [first],
            note: previousNote(forExerciseID: exercise.id)
        ), routine: nil, adjustment: activeAdjustment)
        session.exercises.append(entry)
        session.adjustment = appliedAdjustment(activeAdjustment, to: session.exercises, routine: activeRoutine)
        if session.focus == nil { session.focus = WorkoutFocusState() }
        session.focus?.selectedEntryID = entry.id
        persist(session)
    }

    func removeExercise(id: UUID) {
        guard var session = activeSession else { return }
        session.exercises.removeAll { $0.id == id }
        // Re-index so the display order stays contiguous.
        for i in session.exercises.indices {
            session.exercises[i].index = i
        }
        session.dissolveLoneSupersets()
        persist(session)
    }

    /// Swaps an exercise for another that does the same job. Logged sets
    /// stay with the lift they were done on, so history stays true; the
    /// working sets still to do move to the new lift, seeded from its own
    /// history at the slot's target reps. Untouched, it swaps in place.
    func swapExercise(entryID: UUID, to exercise: Exercise) {
        guard var session = activeSession,
              let idx = session.exercises.firstIndex(where: { $0.id == entryID }) else { return }
        let before = session.exercises
        let old = before[idx]
        let pending = old.sets.filter { !$0.completed && !$0.isWarmup }
        guard !pending.isEmpty, old.exerciseID != exercise.id else { return }
        let hasLogged = old.sets.contains(where: \.completed)
        let target = targetReps(for: old, in: activeRoutine)
        let seed = lastCompletedSet(forExerciseID: exercise.id)
        let holds = exercise.isHold || seed?.isTimed == true
        let holdSeconds = lastHoldSeconds(forExerciseID: exercise.id)
        // Without history, the new lift starts from the load the old one was
        // set to, carried over to its kit, rather than an empty bar.
        let fallbackKg = ExerciseLibrary.shared.lookup(id: old.exerciseID).flatMap { oldExercise in
            ProgressionEngine.swappedLoadKg(
                pending[0].weightKg, from: oldExercise.equipmentKind, to: exercise.equipmentKind,
                stepKg: incrementKg(for: exercise.equipmentKind)
            )
        } ?? 0
        var entry = WorkoutExerciseEntry(
            id: hasLogged ? UUID() : old.id,
            exerciseID: exercise.id,
            index: idx,
            // The pending sets keep their ids, so a running rest still
            // points at the set it counts down to.
            sets: pending.indices.map { offset in
                holds
                    ? SetEntry.hold(id: pending[offset].id, index: offset + 1, seconds: holdSeconds)
                    : SetEntry(id: pending[offset].id, index: offset + 1, weightKg: seed?.weightKg ?? fallbackKg,
                               reps: target ?? seed?.reps ?? pending[offset].reps, measurement: seed?.measurement)
            },
            note: previousNote(forExerciseID: exercise.id),
            restSeconds: old.restSeconds,
            // The logged sets were done in the superset and the rest of
            // its rounds go on with the new lift, so both stay in it.
            supersetGroup: old.supersetGroup
        )
        if autoProgression, let suggestion = progression(for: exercise.id, targetReps: target, adjustment: activeAdjustment) {
            entry.sets = ProgressionEngine.apply(suggestion, to: entry.sets)
        }
        if hasLogged {
            entry.swappedFromEntryID = old.id
            session.exercises[idx].sets = old.sets.filter(\.completed)
            session.exercises.insert(entry, at: idx + 1)
            for i in session.exercises.indices { session.exercises[i].index = i }
        } else {
            session.exercises[idx] = entry
        }
        if let target { swappedTargets[entry.id] = target }
        session.adjustment = appliedAdjustment(activeAdjustment, to: session.exercises, routine: activeRoutine)
        if lastCompletion?.entryID == entryID { lastCompletion = nil }
        let focusBefore = session.focus
        if session.focus == nil { session.focus = WorkoutFocusState() }
        session.focus?.selectedEntryID = entry.id
        if session.focus?.rest?.targetEntryID == entryID { session.focus?.rest?.targetEntryID = entry.id }
        persist(session)
        swapUndo = SwapUndo(focusBefore: focusBefore, focusAfter: activeSession?.focus, before: before,
                            after: session.exercises, replacedEntryID: entryID, newEntryID: entry.id)
    }

    /// Whether the last swap can still be taken back: nothing in the
    /// workout has changed since.
    var canUndoSwap: Bool {
        guard let swapUndo, let session = activeSession else { return false }
        return session.exercises == swapUndo.after
    }

    /// The lift the last swap replaced and the entry it went to, while
    /// Undo can still bring it back. Lives on the service, so it outlasts
    /// the workout screen being closed and reopened.
    var undoableSwap: (entryID: UUID, replacedExerciseID: String)? {
        guard canUndoSwap, let swapUndo,
              let replaced = swapUndo.before.first(where: { $0.id == swapUndo.replacedEntryID }) else { return nil }
        return (swapUndo.newEntryID, replaced.exerciseID)
    }

    func undoSwap() {
        guard canUndoSwap, var session = activeSession, let swapUndo else { return }
        session.exercises = swapUndo.before
        if session.focus == swapUndo.focusAfter {
            session.focus = swapUndo.focusBefore
        } else {
            // A pause or a skipped rest since the swap stands; only what
            // points at the new lift goes back to the replaced one.
            session.adjustment = swapUndo.focusBefore?.adjustment
            if session.focus?.selectedEntryID == swapUndo.newEntryID {
                session.focus?.selectedEntryID = swapUndo.focusBefore?.selectedEntryID ?? swapUndo.replacedEntryID
            }
            if session.focus?.rest?.targetEntryID == swapUndo.newEntryID {
                session.focus?.rest?.targetEntryID = swapUndo.replacedEntryID
            }
        }
        self.swapUndo = nil
        persist(session)
    }

    /// Supersets `entryID` with the exercise below it.
    func supersetWithNext(_ entryID: UUID) {
        guard var session = activeSession else { return }
        session.linkSupersetWithNext(entryID)
        persist(session)
    }

    func removeFromSuperset(_ entryID: UUID) {
        guard var session = activeSession else { return }
        session.unlinkSuperset(entryID)
        persist(session)
    }

    /// `id` is supplied by the Watch, which names the set it added so it
    /// can log it before this side answers.
    func addSet(toExerciseID exerciseEntryID: UUID, id: UUID = UUID()) {
        guard var session = activeSession,
              let idx = session.exercises.firstIndex(where: { $0.id == exerciseEntryID }),
              !session.exercises[idx].sets.contains(where: { $0.id == id })
        else { return }
        let prev = session.exercises[idx].sets.last
        let nextIndex = (session.exercises[idx].sets.last?.index ?? 0) + 1
        let exerciseID = session.exercises[idx].exerciseID
        // Pre-fill from previous set so two-tap logging works; a hold's
        // first set opens at its last logged length.
        let next = prev == nil && ExerciseLibrary.shared.lookup(id: exerciseID)?.isHold == true
            ? SetEntry.hold(id: id, index: nextIndex, seconds: lastHoldSeconds(forExerciseID: exerciseID))
            : SetEntry(
                id: id,
                index: nextIndex,
                weightKg: prev?.weightKg ?? 0,
                reps: prev?.reps ?? 8,
                measurement: prev?.measurement
            )
        // The effort answer was about the last set. Adding one after it
        // makes the answer stale, so the strip asks again at the new end.
        if let last = session.exercises[idx].sets.indices.last, !session.exercises[idx].sets[last].isWarmup {
            session.exercises[idx].sets[last].rpe = nil
        }
        session.exercises[idx].sets.append(next)
        persist(session)
    }

    func removeSet(setID: UUID, fromExerciseEntryID entryID: UUID) {
        guard var session = activeSession,
              let exIdx = session.exercises.firstIndex(where: { $0.id == entryID })
        else { return }
        guard let position = session.exercises[exIdx].sets.firstIndex(where: { $0.id == setID }) else { return }
        let removed = session.exercises[exIdx].sets.remove(at: position)
        reindexSets(of: &session.exercises[exIdx])
        let focusBefore = session.focus
        persist(session)
        removedSet = RemovedSet(entryID: entryID, exerciseID: session.exercises[exIdx].exerciseID, set: removed, position: position, sessionID: session.id,
                                focusBefore: focusBefore, focusAfter: activeSession?.focus)
    }

    /// Puts the last deleted set back in its place, values and tick
    /// intact. A no-op once its exercise or workout is gone.
    func undoRemoveSet() {
        guard let removedSet, var session = activeSession, session.id == removedSet.sessionID,
              let exIdx = session.exercises.firstIndex(where: { $0.id == removedSet.entryID }),
              session.exercises[exIdx].exerciseID == removedSet.exerciseID,
              !session.exercises[exIdx].sets.contains(where: { $0.id == removedSet.set.id })
        else { return }
        let position = min(removedSet.position, session.exercises[exIdx].sets.count)
        session.exercises[exIdx].sets.insert(removedSet.set, at: position)
        reindexSets(of: &session.exercises[exIdx])
        if session.focus == removedSet.focusAfter { session.focus = removedSet.focusBefore }
        self.removedSet = nil
        persist(session)
    }

    /// Re-index so the display reads 1, 2, 3, …
    private func reindexSets(of entry: inout WorkoutExerciseEntry) {
        for i in entry.sets.indices {
            entry.sets[i].index = i + 1
        }
    }

    /// Saves the exercise's note (a seat height, a backrest, a grip). Empty
    /// clears it and marks it cleared, so it doesn't come back from an older
    /// workout. Finished workouts carry it into the next session of the
    /// same exercise; see `previousNote`.
    func updateNote(_ note: String, inExerciseEntryID entryID: UUID) {
        guard var session = activeSession,
              let idx = session.exercises.firstIndex(where: { $0.id == entryID })
        else { return }
        let trimmed = String(note.prefix(Self.exerciseNoteLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = trimmed.isEmpty ? nil : trimmed
        guard session.exercises[idx].note != stored else { return }
        session.exercises[idx].note = stored
        session.exercises[idx].noteCleared = stored == nil ? true : nil
        persist(session)
    }

    /// The exercise note's cap, matching the model's documented ~280.
    static let exerciseNoteLimit = 280

    /// The set as the session holds it now. Row bindings read through
    /// this rather than a render-time copy: a weight committed on focus
    /// loss right after the check is tapped would otherwise write back
    /// the copy's stale `completed == false`.
    func currentSet(id setID: UUID, inExerciseEntryID entryID: UUID) -> SetEntry? {
        activeSession?.exercises.first { $0.id == entryID }?.sets.first { $0.id == setID }
    }

    /// Update a single set in place. Used by the inline weight / rep
    /// pickers and by the "complete set" toggle.
    func updateSet(_ set: SetEntry, inExerciseEntryID entryID: UUID, now: Date = Date()) {
        guard var session = activeSession,
              let exIdx = session.exercises.firstIndex(where: { $0.id == entryID }),
              let setIdx = session.exercises[exIdx].sets.firstIndex(where: { $0.id == set.id })
        else { return }
        let prior = session.exercises[exIdx].sets[setIdx]
        if session.isPaused && prior.completed != set.completed { return }
        var updated = set
        // The service is the persistence boundary for set values — the
        // decimal-pad keyboard hint is bypassable (paste, hardware
        // keyboard), so clamp here rather than trusting the UI.
        updated.weightKg = SetEntryLimits.clampWeightKg(updated.weightKg)
        updated.reps = SetEntryLimits.clampReps(updated.reps)
        // Stamp completedAt when transitioning to completed; clear on un-check.
        if set.completed && session.exercises[exIdx].sets[setIdx].completedAt == nil {
            updated.completedAt = now
        } else if !set.completed {
            // The effort answer belongs to the logged set; an unticked set
            // must not hand it to the next completion.
            updated.completedAt = nil
            updated.rpe = nil
        }
        session.exercises[exIdx].sets[setIdx] = updated
        // Completing a set moves the pending sets (carry-forward, in-session
        // retune). An edit to that set afterwards — the typed value that
        // commits on focus loss just after the check, a correction during
        // rest, or an uncheck — first takes those moves back, so the pending
        // sets follow what was actually logged.
        // A save that changes none of the logged values (a note, a commit of
        // unchanged text) re-decides nothing, so a pending set the user
        // moved by hand since is left alone.
        let effect = Self.changesLoggedValues(prior, updated)
            ? lastCompletion.flatMap { $0.entryID == entryID && $0.setID == updated.id ? $0 : nil }
            : nil
        if prior.completed, let effect {
            session.exercises[exIdx].sets = effect.reverted(session.exercises[exIdx].sets)
            lastCompletion = nil
        }
        let reapplies = !prior.completed || (effect != nil && updated.completed)
        let fromKg = effect?.fromKg ?? prior.weightKg
        let beforeEffects = session.exercises[exIdx].sets
        // An uncheck keeps the carry-forward (the typed load is still the
        // load to do) and drops only the retune.
        if (!prior.completed || effect != nil) && !updated.isWarmup && abs(fromKg - updated.weightKg) >= 0.01 {
            session.exercises[exIdx].sets = SetCarryEngine.carryingWeight(
                session.exercises[exIdx].sets, after: updated, fromKg: fromKg
            )
        }
        if reapplies && updated.completed && !updated.isWarmup {
            session.exercises[exIdx].sets = retunedSets(after: updated, in: session.exercises[exIdx])
            lastCompletion = SetCompletionEffect(
                entryID: entryID, setID: updated.id, fromKg: fromKg,
                before: beforeEffects, after: session.exercises[exIdx].sets
            )
        }
        if session.focus == nil { session.focus = WorkoutFocusState(selectedEntryID: entryID) }
        if !prior.completed && updated.completed && !updated.isWarmup {
            session.focus?.rest = nil
            let seconds = session.exercises[exIdx].restSeconds
                ?? DataStore.current?.profile.trainingPreferences?.restTimerDefault ?? 90
            if let target = session.nextPendingSet(after: entryID),
               session.continuesSuperset(from: entryID, to: target.entry) {
                session.focus?.selectedEntryID = target.entry
            } else if seconds > 0, let target = session.nextPendingSet(after: entryID) {
                session.focus?.rest = WorkoutRestContext(
                    sourceEntryID: entryID, sourceSetID: updated.id,
                    targetEntryID: target.entry, targetSetID: target.set,
                    endsAt: now.addingTimeInterval(TimeInterval(seconds)),
                    totalSeconds: TimeInterval(seconds)
                )
            }
        }
        persist(session)
    }

    private static func changesLoggedValues(_ old: SetEntry, _ new: SetEntry) -> Bool {
        abs(old.weightKg - new.weightKg) >= 0.01 || old.reps != new.reps || old.rpe != new.rpe
            || old.completed != new.completed || old.isWarmup != new.isWarmup
    }

    /// Undo only the set responsible for the currently displayed rest. Resolve
    /// the live record so edits to load/reps made during rest are preserved.
    func undoRestSourceSet() {
        guard let session = activeSession, !session.isPaused,
              let rest = session.focus?.rest,
              let entry = session.exercises.first(where: { $0.id == rest.sourceEntryID }),
              var set = entry.sets.first(where: { $0.id == rest.sourceSetID }), set.completed
        else { return }
        set.completed = false
        updateSet(set, inExerciseEntryID: entry.id)
        selectExercise(entry.id)
    }

    /// Rest between sets for one exercise in the active session. `nil`
    /// falls back to the user's training-preferences default.
    func setRestSeconds(_ seconds: Int?, forExerciseEntryID entryID: UUID) {
        guard var session = activeSession,
              let idx = session.exercises.firstIndex(where: { $0.id == entryID })
        else { return }
        session.exercises[idx].restSeconds = seconds
        persist(session)
    }

    func renameWorkout(_ name: String) {
        guard var session = activeSession else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        session.name = trimmed.isEmpty ? nil : trimmed
        persist(session)
    }

    /// Returns the last completed set the user logged for the given
    /// exercise in any prior workout session. Seeds new sets with the
    /// user's last working weight. Returns nil when the user hasn't ever
    /// logged this exercise.
    func lastCompletedSet(forExerciseID id: String) -> SetEntry? {
        previousSessionSets(forExerciseID: id).last
    }

    /// Seconds a new hold opens at: the last hold logged for the exercise,
    /// or `SetEntry.defaultHoldSeconds` without one.
    func lastHoldSeconds(forExerciseID id: String) -> Double {
        let held = previousSessionSets(forExerciseID: id).last(where: \.isTimed)?.heldSeconds ?? 0
        return held > 0 ? Double(held) : SetEntry.defaultHoldSeconds
    }

    /// The completed sets, in order, from the most recent prior session
    /// that logged this exercise — the source of each row's "previous"
    /// hint (see `PreviousSetEngine`). Empty when there is no history.
    ///
    /// Read from a memo of every exercise built in one pass over the recent
    /// history window: a lookup deserializes the stored workouts, and
    /// seeding a routine plus the exercise stack's re-renders ask once per
    /// exercise. Only finished sessions count — not the active one, nor one
    /// still open on another device — so editing sets can't change the
    /// answer; only a start, finish, discard, orphan closure or history
    /// edit can, and those clear the memo. A lift missing from the window
    /// is looked up once in the rest of the history, decoding only the
    /// workouts that log it, so one last done hundreds of workouts ago
    /// still has a previous without decoding every workout at start. An
    /// exercise logged twice in one session contributes both entries'
    /// sets, in entry order.
    func previousSessionSets(forExerciseID id: String) -> [SetEntry] {
        if let sets = previousSetsByExercise()[id] { return sets }
        let older = SwiftDataRepository.shared.loadFinishedWorkoutSessions(touching: [id])
            .reversed()
            .lazy
            .map { Self.completedSets(of: id, in: $0) }
            .first { !$0.isEmpty } ?? []
        previousSetCache?[id] = older
        return older
    }

    /// The completed sets progression builds on: those of the newest prior
    /// session that ran at normal suggestions, so a deload week's or a
    /// low-recovery day's lighter loads don't become the next target. Falls
    /// back to the newest session when every one that logged the lift was
    /// adjusted. Memoised alongside `previousSessionSets`.
    func progressionBaselineSets(forExerciseID id: String) -> [SetEntry] {
        _ = previousSetsByExercise()
        if let sets = baselineSetCache?[id] { return sets }
        let older = SwiftDataRepository.shared.loadFinishedWorkoutSessions(touching: [id])
            .reversed()
            .lazy
            .filter { $0.adjustment == nil }
            .map { Self.completedSets(of: id, in: $0) }
            .first { !$0.isEmpty }
        let sets = older ?? previousSessionSets(forExerciseID: id)
        baselineSetCache?[id] = sets
        return sets
    }

    /// The note on an exercise in the newest finished workout that left
    /// one: a seat height, a backrest or a grip, so it is there again next
    /// time without retyping. Entries without a note (Watch imports, lifts
    /// added after the fact) are skipped; one the user cleared stops the
    /// search, so a cleared note stays cleared. Filled in the same pass as
    /// `previousSessionSets`; a lift without a note in the window is looked
    /// up once in the rest of the history.
    func previousNote(forExerciseID id: String) -> String? {
        _ = previousSetsByExercise()
        if let note = previousNoteCache?[id] { return note.isEmpty ? nil : note }
        let note = SwiftDataRepository.shared.loadFinishedWorkoutSessions(touching: [id])
            .reversed()
            .lazy
            .compactMap { Self.note(of: id, in: $0) }
            .first ?? ""
        previousNoteCache?[id] = note
        return note.isEmpty ? nil : note
    }

    /// Each exercise's `previousNote`, for the builders' rows; exercises
    /// without one are left out.
    func previousNotes(forExerciseIDs ids: [String]) -> [String: String] {
        #if DEBUG
        if DayPlanFixture.isBuilderNoteRequested, let first = ids.first { return [first: DayPlanFixture.machineNote] }
        #endif
        var notes: [String: String] = [:]
        for id in ids {
            notes[id] = previousNote(forExerciseID: id)
        }
        return notes
    }

    /// The trimmed note on the session's first entry of this exercise,
    /// empty when the user cleared it; nil when the session didn't log the
    /// exercise or left no note, so an older session decides.
    nonisolated private static func note(of exerciseID: String, in session: WorkoutSession) -> String? {
        guard let entry = session.exercises.filter({ $0.exerciseID == exerciseID }).min(by: { $0.index < $1.index })
        else { return nil }
        if entry.noteCleared == true { return "" }
        let note = entry.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return note.isEmpty ? nil : note
    }

    private func previousSetsByExercise() -> [String: [SetEntry]] {
        if let cached = previousSetCache { return cached }
        var byExercise: [String: [SetEntry]] = [:]
        var baseline: [String: [SetEntry]] = [:]
        var notes: [String: String] = [:]
        // Newest first, so each exercise keeps its most recent session.
        for session in SwiftDataRepository.shared.loadWorkoutSessions() where session.finishedAt != nil {
            for exerciseID in Set(session.exercises.map(\.exerciseID)) {
                if notes[exerciseID] == nil { notes[exerciseID] = Self.note(of: exerciseID, in: session) }
                let completed = Self.completedSets(of: exerciseID, in: session)
                guard !completed.isEmpty else { continue }
                if byExercise[exerciseID] == nil { byExercise[exerciseID] = completed }
                if session.adjustment == nil, baseline[exerciseID] == nil { baseline[exerciseID] = completed }
            }
        }
        previousSetCache = byExercise
        baselineSetCache = baseline
        previousNoteCache = notes
        return byExercise
    }

    nonisolated private static func completedSets(of exerciseID: String, in session: WorkoutSession) -> [SetEntry] {
        session.exercises
            .filter { $0.exerciseID == exerciseID }
            .sorted { $0.index < $1.index }
            .flatMap { $0.sets.filter { $0.completed && ($0.supportsRepLogging || $0.isTimed) } }
    }

    // MARK: - Progression

    /// The next step for an exercise in the active workout, read from the
    /// last session that logged it, lowered when today calls for it. Nil
    /// without history or comparable load.
    func progression(for entry: WorkoutExerciseEntry) -> ProgressionEngine.Suggestion? {
        progression(for: entry.exerciseID, targetReps: targetReps(for: entry, in: activeRoutine), adjustment: activeAdjustment)
    }

    /// Fills the exercise's unchecked working sets with its suggestion.
    func applyProgression(toExerciseEntryID entryID: UUID) {
        guard var session = activeSession,
              let idx = session.exercises.firstIndex(where: { $0.id == entryID }),
              let suggestion = progression(for: session.exercises[idx])
        else { return }
        session.exercises[idx].sets = ProgressionEngine.apply(suggestion, to: session.exercises[idx].sets)
        persist(session)
    }

    private var activeRoutine: Routine? {
        guard let session = activeSession else { return nil }
        if let id = session.routineID, let stored = RoutineStore.shared.routines.first(where: { $0.id == id }) {
            return stored
        }
        return seedRoutine?.sessionID == session.id ? seedRoutine?.routine : nil
    }

    /// The target reps of the entry's slot, or of the lift it was swapped from.
    private func targetReps(for entry: WorkoutExerciseEntry, in routine: Routine?) -> Int? {
        guard routine != nil else { return nil }
        return swappedTargets[entry.id] ?? slot(for: entry, in: routine)?.targetReps
    }

    /// The slot this entry was seeded from. Entries take their slot's
    /// position, so a routine listing one exercise twice keeps each slot's
    /// own target; an entry moved since falls back to the first match.
    private func slot(for entry: WorkoutExerciseEntry, in routine: Routine?) -> RoutineExercise? {
        guard let slots = routine?.exercises.sorted(by: { $0.index < $1.index }) else { return nil }
        if slots.indices.contains(entry.index), slots[entry.index].exerciseID == entry.exerciseID {
            return slots[entry.index]
        }
        return slots.first(where: { $0.exerciseID == entry.exerciseID })
    }

    private func progression(
        for id: String, targetReps target: Int?, adjustment: ProgressionEngine.Adjustment?
    ) -> ProgressionEngine.Suggestion? {
        let exercise = ExerciseLibrary.shared.lookup(id: id)
        let increment = incrementKg(forExerciseID: id)
        let previous = progressionBaselineSets(forExerciseID: id)
        guard let suggestion = ProgressionEngine.suggestion(
            previous: previous,
            repRange: ProgressionEngine.repRange(targetReps: target, mechanic: exercise?.mechanic),
            incrementKg: increment,
            snapsToStep: exercise?.equipmentKind.loadStepKind != nil,
            grindRPE: ProgressionEngine.grindRPE(for: exercise?.mechanic),
            allowsDoubleStep: ProgressionEngine.allowsDoubleStep(for: exercise?.mechanic, adjustment: adjustment),
            allowsRepJump: ProgressionEngine.allowsRepJump(for: exercise?.mechanic, adjustment: adjustment)
        ) else { return nil }
        guard let adjustment, let increment, let lastKg = ProgressionEngine.topWorkingKg(previous) else { return suggestion }
        return ProgressionEngine.adjusted(suggestion, for: adjustment, incrementKg: increment, lastKg: lastKg)
    }

    /// The exercise's smallest load jump in kilograms, from its equipment,
    /// the user's lightest plates and their dumbbell and stack steps; nil
    /// where load isn't comparable.
    func incrementKg(forExerciseID id: String) -> Double? {
        incrementKg(for: ExerciseLibrary.shared.lookup(id: id)?.equipmentKind ?? .other)
    }

    private func incrementKg(for equipment: EquipmentKind) -> Double? {
        let profile = DataStore.current?.profile
        let unit = profile?.bodyMetrics.unit ?? .metric
        let preferences = profile?.trainingPreferences ?? TrainingPreferences()
        return ProgressionEngine.incrementKg(
            for: equipment, unit: unit, plates: preferences.plates(for: unit),
            loadStep: equipment.loadStepKind.map { preferences.loadStep($0, unit: unit) }
        )
    }

    /// A planned set missed or beaten by two reps moves the exercise's
    /// untouched sets one load step, so the rest of the workout fits today.
    /// The target is what the next set still prescribes, so a deload or
    /// today's suggestion counts, not the routine's usual reps.
    private func retunedSets(after set: SetEntry, in entry: WorkoutExerciseEntry) -> [SetEntry] {
        let exercise = ExerciseLibrary.shared.lookup(id: entry.exerciseID)
        guard autoProgression, activeRoutine != nil,
              let next = entry.sets.first(where: { !$0.completed && !$0.isWarmup && $0.supportsRepLogging
                      && abs($0.weightKg - set.weightKg) < 0.01 }),
              let increment = incrementKg(forExerciseID: entry.exerciseID),
              let load = ProgressionEngine.nextSetLoad(
                  after: set, targetReps: next.reps, incrementKg: increment,
                  snapsToStep: exercise?.equipmentKind.loadStepKind != nil,
                  grindRPE: ProgressionEngine.grindRPE(for: exercise?.mechanic)
              )
        else { return entry.sets }
        return ProgressionEngine.retuned(entry.sets, fromKg: set.weightKg, toKg: load)
    }

    private var autoProgression: Bool {
        DataStore.current?.profile.trainingPreferences?.autoProgression ?? true
    }

    /// Seeds a new entry at its suggested load when auto-progression is on
    /// (the default), so the workout opens at the weight to beat.
    private func progressed(
        _ entry: WorkoutExerciseEntry, routine: Routine?, adjustment: ProgressionEngine.Adjustment?
    ) -> WorkoutExerciseEntry {
        guard autoProgression, !keepsLadderPrescription(entry, routine: routine),
              let suggestion = progression(for: entry.exerciseID, targetReps: targetReps(for: entry, in: routine), adjustment: adjustment)
        else { return entry }
        var seeded = entry
        seeded.sets = ProgressionEngine.apply(suggestion, to: entry.sets)
        return seeded
    }

    /// A calisthenics slot without load is set by its skill ladder, which
    /// already grew it from the last session; adding a rep on top would
    /// count the same progress twice. Loaded work (a weighted pull-up or
    /// dip) still gains its plate here.
    private func keepsLadderPrescription(_ entry: WorkoutExerciseEntry, routine: Routine?) -> Bool {
        guard routine?.calisthenics == true else { return false }
        return (ProgressionEngine.topWorkingKg(progressionBaselineSets(forExerciseID: entry.exerciseID)) ?? 0) <= 0
    }

    /// `entry`, seeded from the user's last sets, as `startWorkout` opens
    /// it: at today's suggested load, lowered for `adjustment`, with the
    /// first week back's sets trimmed. The Watch's offline catalog seeds
    /// through this too, so a workout started there opens at the same loads.
    func seeded(
        _ entry: WorkoutExerciseEntry, routine: Routine?, adjustment: ProgressionEngine.Adjustment?
    ) -> WorkoutExerciseEntry {
        returnTrimmed(progressed(entry, routine: routine, adjustment: adjustment), routine: routine, adjustment: adjustment)
    }

    /// The first week back runs two thirds of the sets, on exercises the
    /// ramp lowers (auto-progression on, with history to seed from).
    private func returnTrimmed(
        _ entry: WorkoutExerciseEntry, routine: Routine?, adjustment: ProgressionEngine.Adjustment?
    ) -> WorkoutExerciseEntry {
        guard adjustment == .returnFirstWeek, autoProgression,
              progression(for: entry.exerciseID, targetReps: targetReps(for: entry, in: routine), adjustment: nil) != nil
        else { return entry }
        var trimmed = entry
        trimmed.sets = ReturnRampEngine.trimmed(entry.sets)
        return trimmed
    }

    /// The adjustment to record on a session: only one that lowered its
    /// seeded sets. With auto-progression off, or no exercise with history
    /// to seed from, the user lifts their own loads, so history mustn't
    /// skip the workout as deliberately light or start a deload cooldown.
    private func appliedAdjustment(
        _ adjustment: ProgressionEngine.Adjustment?, to exercises: [WorkoutExerciseEntry], routine: Routine?
    ) -> ProgressionEngine.Adjustment? {
        guard let adjustment, autoProgression else { return nil }
        let lowersASet = exercises.contains { entry in
            let target = targetReps(for: entry, in: routine)
            guard let adjusted = progression(for: entry.exerciseID, targetReps: target, adjustment: adjustment),
                  let normal = progression(for: entry.exerciseID, targetReps: target, adjustment: nil)
            else { return false }
            return adjusted.weightKg < normal.weightKg - 0.01 || adjusted.reps < normal.reps
        }
        return lowersASet ? adjustment : nil
    }

    // MARK: - Readiness and deload

    /// This week's deload, unless the user turned it down in another
    /// workout this week. `sessionID` is the workout it's for, nil for one
    /// about to start.
    private func dueDeload(now: Date, sessionID: UUID?) -> DeloadEngine.Reason? {
        let calendar = Calendar.current
        guard !DeloadEngine.isDeclined(deloadDecline, for: sessionID, now: now, calendar: calendar) else { return nil }
        return DeloadEngine.reason(
            history: SwiftDataRepository.shared.loadWorkoutSessions(),
            now: now,
            calendar: calendar,
            plan: DataStore.current?.profile.program,
            week: DataStore.current.map { deloadWeek(dataStore: $0, now: now) } ?? .none
        )
    }

    /// Last week's sleep and counted intake, as every deload reader
    /// passes them to `DeloadEngine.reason`. Empty for a look-ahead into
    /// next week, whose last week is still running. Reads only last
    /// week's days, and asks for maintenance only when enough of them
    /// are logged to be judged.
    func deloadWeek(dataStore: DataStore, now: Date) -> DeloadEngine.Week {
        let calendar = Calendar.current
        guard let lastWeek = DeloadEngine.lastWeekInterval(before: now, today: Date(), calendar: calendar)
        else { return .none }
        let profile = dataStore.profile
        let uncounted = UncountedDaysEngine.intakeDayKeys(of: profile)
        let intake = profile.dailyConsumption.values.filter {
            lastWeek.contains($0.date) && !UncountedDaysEngine.contains(uncounted, $0.date, calendar: calendar)
        }
        let judged = intake.filter(DeloadEngine.isLogged).count >= DeloadEngine.minimumLoggedDays
        return DeloadEngine.Week(
            // Nights read in another week cover another last week.
            nights: deloadNights.flatMap { $0.weekStart == lastWeek.upperBound ? $0.nights : nil } ?? [],
            intake: intake,
            maintenanceKcal: judged ? dataStore.expenditureEstimate(asOf: now)?.kcal : nil,
            proteinTargetG: profile.nutritionTargets?.proteinG,
            weightKg: profile.bodyMetrics.weightKg
        )
    }

    /// Reads the nights `deloadNights` holds, once a week. An empty read
    /// (no sleep in Health, or no access) is tried again next time. The
    /// workout's deload was read before the nights landed, so it is read
    /// again with them: the first workout of a week after short nights
    /// still gets its lighter sets.
    private func refreshDeloadNights(now: Date) async {
        let calendar = Calendar.current
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now),
              deloadNights?.weekStart != week.start else { return }
        // Two weeks back reaches the bedtime before last Monday's wake.
        let segments = await HealthKitService.shared.sleepSegments(nights: 14)
        let nights = SleepScoreEngine.nights(from: segments, calendar: calendar)
        guard !nights.isEmpty else { return }
        deloadNights = (week.start, nights)
        guard let session = activeSession else { return }
        let due = dueDeload(now: session.startedAt, sessionID: session.id)
        guard due != deload else { return }
        let before = activeAdjustment
        deload = due
        reseedUntouchedSets(from: before)
    }

    /// The return ramp a workout at `now` falls in, after a break or a
    /// sick pause. `excluding` leaves out the workout it is for, so its own
    /// sets never end the break.
    private func dueReturnRamp(now: Date, excluding sessionID: UUID?) -> ReturnRampEngine.Ramp? {
        let days = SwiftDataRepository.shared.loadWorkoutSessions()
            .filter { $0.finishedAt != nil && $0.id != sessionID }
            .map(\.dayAnchor)
        return ReturnRampEngine.ramp(workoutDays: days, pause: DataStore.current?.profile.routinePause, now: now, calendar: .current)
    }

    /// The deload the next workout started would apply, after a decline.
    func upcomingDeload(now: Date = Date()) -> DeloadEngine.Reason? {
        dueDeload(now: now, sessionID: nil)
    }

    /// Whether the user turned this week's deload down in a workout.
    var isDeloadDeclined: Bool {
        DeloadEngine.isDeclined(deloadDecline, for: nil, now: Date(), calendar: .current)
    }

    /// What today's suggestions would be lowered for: the lightest of a due
    /// deload, a lighter day and the return ramp, so they never stack. A
    /// lighter day covers low readiness too, so the loads drop on the same
    /// days the Now card and the session builder go short, and not when
    /// "Adapt to recovery" is off.
    var proposedAdjustment: ProgressionEngine.Adjustment? {
        Self.adjustment(deload: deload, lighterDay: lighterDay, returnRamp: returnRamp)
    }

    /// What a workout started at `now` would lower its seed for, read the
    /// way `startWorkout` reads it, so the Watch can start one offline at
    /// the same loads. Nil with auto-progression off: the user lifts their
    /// own loads.
    func upcomingAdjustment(now: Date = Date()) -> ProgressionEngine.Adjustment? {
        guard autoProgression else { return nil }
        return Self.adjustment(
            deload: dueDeload(now: now, sessionID: nil),
            lighterDay: DataStore.current.flatMap { NowInputReader.lighterDay(dataStore: $0, readiness: readiness, now: now) },
            returnRamp: dueReturnRamp(now: now, excluding: nil)
        )
    }

    private static func adjustment(
        deload: DeloadEngine.Reason?, lighterDay: LighterDayEngine.Reason?, returnRamp: ReturnRampEngine.Ramp?
    ) -> ProgressionEngine.Adjustment? {
        ProgressionEngine.lightest([
            deload == nil ? nil : ProgressionEngine.Adjustment.deload,
            // Stress shortens the session but keeps the weights.
            lighterDay == nil || lighterDay == .highStress ? nil : ProgressionEngine.Adjustment.lowRecovery,
            returnRamp?.step.adjustment,
        ])
    }

    /// The adjustment the active workout's suggestions carry, after the
    /// user's choice.
    var activeAdjustment: ProgressionEngine.Adjustment? {
        guard let id = activeSession?.id, id != normalSuggestionsSessionID else { return nil }
        return proposedAdjustment
    }

    /// Whether today's adjustment would lower any set in the workout, so
    /// the banner doesn't claim lighter suggestions over sets it can't move.
    /// Reads the proposed adjustment, so the banner stays after "Use normal".
    var adjustmentAffectsSession: Bool {
        guard let session = activeSession else { return false }
        return appliedAdjustment(proposedAdjustment, to: session.exercises, routine: activeRoutine) != nil
    }

    /// The banner's toggle. Only suggestions move: logged sets and sets the
    /// user edited keep their values.
    func useNormalSuggestions(_ normal: Bool) {
        guard let session = activeSession else { return }
        let id = session.id
        let before = activeAdjustment
        if proposedAdjustment == .deload {
            deloadDecline = normal
                ? Calendar.current.dateInterval(of: .weekOfYear, for: session.startedAt)
                    .map { DeloadEngine.Decline(weekStart: $0.start, sessionID: id) }
                : nil
        }
        normalSuggestionsSessionID = normal ? id : nil
        UserDefaults.standard.set(normalSuggestionsSessionID?.uuidString, forKey: Self.normalSuggestionsKey)
        reseedUntouchedSets(from: before)
    }

    func refreshReadiness() async {
        guard DataStore.current?.profile.healthConnected ?? false else {
            lastReadiness = nil
            setReadiness(.unknown)
            return
        }
        // Health refuses reads while the device is locked; the
        // protected-data observer re-runs this once it unlocks.
        // The shift and check-in parts still re-read meanwhile.
        guard UIApplication.shared.isProtectedDataAvailable else {
            setReadiness(readiness)
            return
        }
        let target = RecoveryScoreEngine.sleepTargetHours(DataStore.current?.profile.workSchedule)
        let fresh = await Self.todaysReadiness(sleepTargetHours: target)
        let now = Date()
        if fresh.reason != .noData {
            lastReadiness = ReadinessEngine.Reading(assessment: fresh, measuredAt: now)
        }
        setReadiness(ReadinessEngine.retained(fresh: fresh, last: lastReadiness, now: now, calendar: .current))
        // Yesterday's stress and recent stressed moods can lighten the day
        // too (`LighterDayEngine.Reason.highStress`). Read on the side so
        // the stress baseline never delays readiness or the session
        // builder, then plan again once it lands.
        Task {
            await StressService.shared.refreshLighterDayInputs(now: now)
            setReadiness(readiness)
        }
        Task { await refreshDeloadNights(now: now) }
    }

    /// Re-reads the lighter day too: the check-in's energy or last night's
    /// sleep may have changed even when readiness didn't. A workout reads
    /// the day it started on, so one running past midnight keeps its loads.
    private func setReadiness(_ assessment: ReadinessEngine.Assessment) {
        let day = activeSession?.startedAt ?? Date()
        let lighter = DataStore.current.flatMap { NowInputReader.lighterDay(dataStore: $0, readiness: assessment, now: day) }
        guard assessment != readiness || lighter != lighterDay else { return }
        let before = activeAdjustment
        let restChanged = (lighter?.advisesRest ?? false) != (lighterDay?.advisesRest ?? false)
        readiness = assessment
        lighterDay = lighter
        reseedUntouchedSets(from: before)
        DataStore.current?.refreshWatchDayForm()
        // A rest or walk day quiets today's workout reminder; one that
        // starts or ends re-plans it.
        if restChanged, let store = DataStore.current {
            Task { await DailyReminderScheduler.reconcile(dataStore: store) }
        }
    }

    private nonisolated static func loadLastReadiness(from defaults: UserDefaults = .standard) -> ReadinessEngine.Reading? {
        defaults.data(forKey: lastReadinessKey)
            .flatMap { try? JSONDecoder().decode(ReadinessEngine.Reading.self, from: $0) }
    }

    private nonisolated static func saveLastReadiness(_ reading: ReadinessEngine.Reading?, to defaults: UserDefaults = .standard) {
        guard let reading, let data = try? JSONEncoder().encode(reading) else {
            defaults.removeObject(forKey: lastReadinessKey)
            return
        }
        defaults.set(data, forKey: lastReadinessKey)
    }

    /// Same windows and sleep target as the Today screen's Recovery %, so
    /// both agree.
    private static func todaysReadiness(sleepTargetHours: Double) async -> ReadinessEngine.Assessment {
        let kit = HealthKitService.shared
        async let recentHRV = kit.averageHRV(days: 3)
        async let baseHRV = kit.averageHRV(days: 30)
        async let recentRHR = kit.averageRestingHeartRate(days: 3)
        async let baseRHR = kit.averageRestingHeartRate(days: 30)
        async let sleepHours = kit.lastNightSleepHours()
        async let vitals = kit.nightlyVitals()
        let nightly = await vitals
        var assessment = ReadinessEngine.assess(RecoveryScoreEngine.Inputs(
            recentHRV: await recentHRV,
            baselineHRV: await baseHRV,
            recentRHR: await recentRHR,
            baselineRHR: await baseRHR,
            lastSleepHours: await sleepHours,
            sleepTargetHours: sleepTargetHours,
            strainSignals: nightly?.strainSignals ?? []
        ))
        assessment.illness = IllnessWatchEngine.nights(nightly)
        return assessment
    }

    /// Moves sets still at the old suggestion to the new one when the
    /// adjustment changes, the way starting the workout seeded them.
    /// Leaving the first week back puts its dropped sets back on the
    /// exercises still as trimmed, and coming back to it trims them again.
    /// The new adjustment is recorded on the session when it lowered a set,
    /// so history knows which workouts were deliberately light.
    private func reseedUntouchedSets(from old: ProgressionEngine.Adjustment?) {
        let new = activeAdjustment
        guard old != new, var session = activeSession else { return }
        let routine = activeRoutine
        session.adjustment = appliedAdjustment(new, to: session.exercises, routine: routine)
        let reseeds = autoProgression
        for idx in session.exercises.indices where reseeds {
            let entry = session.exercises[idx]
            let target = targetReps(for: entry, in: routine)
            guard let before = progression(for: entry.exerciseID, targetReps: target, adjustment: old),
                  let after = progression(for: entry.exerciseID, targetReps: target, adjustment: new)
            else { continue }
            var sets = entry.sets
            if let routineSlot = slot(for: entry, in: routine) {
                let target = RoutineSeedEngine.clampedSets(routineSlot)
                if old == .returnFirstWeek, new == nil {
                    sets = ReturnRampEngine.restored(sets, to: target, seeded: before)
                } else if new == .returnFirstWeek, old != .returnFirstWeek {
                    sets = ReturnRampEngine.retrimmed(sets, from: target, seeded: before)
                }
            }
            session.exercises[idx].sets = ProgressionEngine.reseed(from: before, to: after, in: sets)
        }
        persist(session)
    }

    // MARK: - Focus and session clocks

    func selectExercise(_ id: UUID) {
        guard var session = activeSession, session.exercises.contains(where: { $0.id == id }) else { return }
        if session.focus == nil { session.focus = WorkoutFocusState() }
        session.focus?.selectedEntryID = id
        persist(session)
    }

    func togglePause(now: Date = Date()) {
        guard var session = activeSession else { return }
        if session.focus == nil { session.focus = WorkoutFocusState(selectedEntryID: session.selectedExercise?.id) }
        if session.isPaused { session.focus?.resume(at: now) }
        else { session.focus?.pause(at: now) }
        persist(session)
        // The widget's timer ticks on its own, so it only learns about a
        // pause from a fresh payload.
        DataStore.current?.refreshTrainingGlanceables()
    }

    func skipRest() {
        guard var session = activeSession, let rest = session.focus?.rest else { return }
        if session.selectedExercise?.id == rest.sourceEntryID {
            session.focus?.selectedEntryID = rest.targetEntryID
        }
        session.focus?.rest = nil
        persist(session)
    }

    /// The Live Activity's "Complete set": ticks the set the rest is
    /// counting down to, or else the current exercise's next set, exactly
    /// as checking it off in the app would. A warm-up still to do leads
    /// either way, as it does on the workout screen.
    func completeNextSet(now: Date = Date()) {
        guard let session = activeSession, !session.isPaused else { return }
        let target: (entry: UUID, set: UUID)?
        if let rest = session.focus?.rest {
            let next = session.exercises.first(where: { $0.id == rest.targetEntryID })?.nextSetToDo
            let warmupID = next?.isWarmup == true ? next?.id : nil
            target = (entry: rest.targetEntryID, set: warmupID ?? rest.targetSetID)
        } else if let selected = session.selectedExercise {
            target = selected.nextSetToDo.map { (entry: selected.id, set: $0.id) }
                ?? session.nextPendingSet(after: selected.id)
        } else {
            target = nil
        }
        guard let target,
              var set = session.exercises.first(where: { $0.id == target.entry })?
                .sets.first(where: { $0.id == target.set }),
              !set.completed
        else { return }
        // Focus follows the set, as on the Watch, so the rest it starts
        // ends on the exercise being worked rather than the finished one.
        selectExercise(target.entry)
        set.completed = true
        updateSet(set, inExerciseEntryID: target.entry, now: now)
    }

    func adjustRest(by seconds: TimeInterval, now: Date = Date()) {
        guard var session = activeSession, var rest = session.focus?.rest else { return }
        let remaining = max(0, rest.remaining(at: now) + seconds)
        if remaining == 0 { skipRest(); return }
        // The ring draws remaining / total, so the total only grows when
        // the rest is extended past it; resetting it would refill the ring.
        rest.totalSeconds = max(rest.totalSeconds, remaining)
        if session.isPaused { rest.frozenSeconds = remaining }
        else { rest.endsAt = now.addingTimeInterval(remaining) }
        session.focus?.rest = rest
        persist(session)
    }

    /// Ends a rest that has run out without moving to the exercise it was
    /// counting down to. It runs out most often while the app is in the
    /// background, and coming back must reopen the exercise the user left
    /// on; only an explicit skip or "Next exercise" moves on.
    func reconcileRest(now: Date = Date()) {
        guard var session = activeSession, !session.isPaused,
              let rest = session.focus?.rest, rest.remaining(at: now) <= 0 else { return }
        session.focus?.rest = nil
        persist(session)
    }

    // MARK: - Watch

    /// Applies a tap from the Watch through the same mutations the phone's
    /// own controls use. A request for a workout that has since finished
    /// or been replaced is dropped.
    func apply(_ request: WatchWorkoutRequest, now: Date = Date()) {
        reconcileWithStore()
        guard let session = activeSession, session.id == request.sessionId else { return }
        // A tap queued while the phone was away still starts its rest from
        // the tap; a watch clock running ahead can't start one in the future.
        let tappedAt = min(request.issuedAt, now)
        switch request.command {
        case let .completeSet(entryID, setID, weightKg, reps):
            guard var set = session.exercises.first(where: { $0.id == entryID })?
                    .sets.first(where: { $0.id == setID }),
                  !set.completed
            else { return }
            selectExercise(entryID)
            if set.supportsRepLogging {
                set.weightKg = weightKg
                set.reps = reps
            }
            set.completed = true
            updateSet(set, inExerciseEntryID: entryID, now: tappedAt)
        case .skipRest:
            guard session.restWasRunning(at: tappedAt) else { return }
            skipRest()
        case let .extendRest(seconds):
            guard session.restWasRunning(at: tappedAt) else { return }
            adjustRest(by: TimeInterval(seconds), now: tappedAt)
        case let .selectExercise(entryID):
            selectExercise(entryID)
        case let .addSet(entryID, setID):
            addSet(toExerciseID: entryID, id: setID)
            selectExercise(entryID)
        case let .setPaused(paused):
            if session.isPaused != paused { togglePause(now: tappedAt) }
        }
    }

    /// Rest-end request IDs, under `NotificationService.adHocIDPrefix`.
    /// `NotificationDelegate` reads it to keep the system banner off the
    /// workout screen, which already signals rest end itself.
    nonisolated static let restNotificationPrefix = "atlas.workout.rest."

    private func restNotificationID(for sessionID: UUID) -> String {
        "\(Self.restNotificationPrefix)\(sessionID.uuidString)"
    }

    private func syncRestNotification(for session: WorkoutSession) {
        let id = restNotificationID(for: session.id)
        NotificationService.cancelOneShot(id: id)
        guard !session.isPaused, let rest = session.focus?.rest,
              rest.remaining(at: Date()) > 0 else { return }
        NotificationService.scheduleOneShot(
            id: id, title: String(localized: "Time to lift"),
            body: String(localized: "Rest is over. Your next set is ready."),
            after: rest.remaining(at: Date())
        )
    }

    // MARK: - Internals

    /// `[exerciseID: previous session's completed sets]`; nil until first
    /// read. Ignored by observation: it's filled from inside view bodies,
    /// and a tracked write there would re-render the reader for no visible
    /// change.
    @ObservationIgnored private var previousSetCache: [String: [SetEntry]]?
    /// `[exerciseID: sets progression builds on]`, filled with
    /// `previousSetCache`; see `progressionBaselineSets`.
    @ObservationIgnored private var baselineSetCache: [String: [SetEntry]]?
    /// `[exerciseID: newest session's note]`, filled with
    /// `previousSetCache`; empty for a lift looked up with no note, missing
    /// for one not looked up yet. See `previousNote`.
    @ObservationIgnored private var previousNoteCache: [String: String]?

    /// Called whenever stored history changes under an active workout.
    func invalidatePreviousSetCache() {
        previousSetCache = nil
        baselineSetCache = nil
        previousNoteCache = nil
    }

    private func persist(_ value: WorkoutSession) {
        var session = value
        session.repairFocus()
        let previousRest = activeSession?.focus?.rest
        activeSession = session
        if previousRest != session.focus?.rest {
            syncRestNotification(for: session)
        }
        SwiftDataRepository.shared.upsertWorkoutSession(session)
        WorkoutLiveActivityService.shared.update(session)
        DataStore.current?.pushWorkoutToWatch()
    }
}

/// Pairs each set in the active workout with the set it should echo from
/// the previous session, so row 3's hint reads last time's third set
/// rather than every row repeating the final one.
enum PreviousSetEngine {
    /// `[current set id: previous set]`. Working sets pair by position
    /// among working sets, so a warm-up added or dropped this time doesn't
    /// shift every hint below it; rows past the end of last session's list
    /// fall back to its final set. Warm-up rows get no hint.
    static func hints(for current: [SetEntry], previous: [SetEntry]) -> [UUID: SetEntry] {
        let ordered = previous.sorted { $0.index < $1.index }
        let working = ordered.filter { !$0.isWarmup }
        let candidates = working.isEmpty ? ordered : working
        guard let fallback = candidates.last else { return [:] }

        var hints: [UUID: SetEntry] = [:]
        var position = 0
        for set in current.sorted(by: { $0.index < $1.index }) where !set.isWarmup {
            hints[set.id] = candidates.indices.contains(position) ? candidates[position] : fallback
            position += 1
        }
        return hints
    }
}

/// What completing one set did to the pending sets of its exercise, so a
/// later edit or uncheck of that set can take it back. Only sets still at
/// the moved load are restored; a set the user changed since keeps its value.
/// One slot: it covers the most recent completion, which is the set a
/// focus-loss commit, a correction during rest or "Undo set" targets.
struct SetCompletionEffect: Codable, Equatable {
    let entryID: UUID
    let setID: UUID
    /// The completed set's load before it was logged — what the carry-forward
    /// moved the pending sets away from.
    let fromKg: Double
    let moves: [UUID: Move]

    struct Move: Codable, Equatable {
        let fromKg: Double
        let toKg: Double
    }

    init(entryID: UUID, setID: UUID, fromKg: Double, before: [SetEntry], after: [SetEntry]) {
        self.entryID = entryID
        self.setID = setID
        self.fromKg = fromKg
        let old = Dictionary(before.map { ($0.id, $0.weightKg) }, uniquingKeysWith: { first, _ in first })
        var moves: [UUID: Move] = [:]
        for set in after where !set.completed {
            if let was = old[set.id], abs(was - set.weightKg) >= 0.01 {
                moves[set.id] = Move(fromKg: was, toKg: set.weightKg)
            }
        }
        self.moves = moves
    }

    func reverted(_ sets: [SetEntry]) -> [SetEntry] {
        sets.map { set in
            guard !set.completed, let move = moves[set.id], abs(set.weightKg - move.toKg) < 0.01
            else { return set }
            var restored = set
            restored.weightKg = move.fromKg
            return restored
        }
    }
}

/// Typing a weight into one set fills the working sets still to do below
/// it that still hold the old value, so a new lift typed once doesn't leave
/// every later set at 0 kg. Sets the user already changed keep their value.
enum SetCarryEngine {
    static func carryingWeight(_ sets: [SetEntry], after edited: SetEntry, fromKg: Double) -> [SetEntry] {
        sets.map { set in
            guard set.index > edited.index, !set.completed, !set.isWarmup,
                  abs(set.weightKg - fromKg) < 0.01
            else { return set }
            var updated = set
            updated.weightKg = edited.weightKg
            return updated
        }
    }
}

/// The rest durations offered by the active workout and routine editor.
enum RestTimeOptions {
    static let seconds = [30, 60, 90, 120, 180, 240]

    /// The standard options plus `current` when it's a value set elsewhere
    /// (an older build, a backup) — a picker whose selection has no
    /// matching row renders blank.
    static func choices(including current: Int?) -> [Int] {
        guard let current, current > 0, !seconds.contains(current) else { return seconds }
        return (seconds + [current]).sorted()
    }

    /// "30 sec", "1 min", "1:30 min".
    static func label(for seconds: Int) -> String {
        if seconds < 60 { return String(localized: "\(seconds) sec") }
        if seconds % 60 == 0 { return String(localized: "\(seconds / 60) min") }
        let minutesSeconds = Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
        return String(localized: "\(minutesSeconds) min")
    }
}

/// Which in-progress workout this device started, so a relaunch or an
/// account reload resumes only its own. Device-local like `SeedRoutine`:
/// the same rows reach every device on the iCloud account, and adopting
/// another device's live workout lets this one later overwrite its finish.
enum WorkoutSessionClaim: Equatable {
    /// Nothing recorded — a build from before claims were kept. The newest
    /// unfinished row is adopted, as those builds did.
    case unknown
    /// This device has no workout in progress.
    case idle
    case session(UUID)

    static let defaultsKey = "workout.activeSessionID.v1"

    static func load(from defaults: UserDefaults = .standard) -> WorkoutSessionClaim {
        guard let raw = defaults.string(forKey: defaultsKey) else { return .unknown }
        guard let id = UUID(uuidString: raw) else { return .idle }
        return .session(id)
    }

    static func save(_ claim: WorkoutSessionClaim, to defaults: UserDefaults = .standard) {
        switch claim {
        case .unknown: defaults.removeObject(forKey: defaultsKey)
        case .idle: defaults.set("", forKey: defaultsKey)
        case .session(let id): defaults.set(id.uuidString, forKey: defaultsKey)
        }
    }

    /// The unfinished row (newest first) this device should resume.
    func adoptable(from unfinished: [WorkoutSession]) -> WorkoutSession? {
        switch self {
        case .unknown: return unfinished.first
        case .idle: return nil
        case .session(let id): return unfinished.first { $0.id == id }
        }
    }
}

/// The routine a workout was started from, kept on this device so its
/// targets outlive a relaunch. Device-local like the active session itself.
struct SeedRoutine: Codable, Equatable {
    let sessionID: UUID
    let routine: Routine

    static let defaultsKey = "workout.seedRoutine.v1"

    static func load(from defaults: UserDefaults = .standard) -> SeedRoutine? {
        DeviceSessionMemory.load(SeedRoutine.self, key: defaultsKey, from: defaults)
    }

    static func save(_ seed: SeedRoutine?, to defaults: UserDefaults = .standard) {
        DeviceSessionMemory.save(seed, key: defaultsKey, to: defaults)
    }
}

extension SetCompletionEffect {
    static let defaultsKey = "workout.lastCompletion.v1"

    static func load(from defaults: UserDefaults = .standard) -> SetCompletionEffect? {
        DeviceSessionMemory.load(SetCompletionEffect.self, key: defaultsKey, from: defaults)
    }

    static func save(_ effect: SetCompletionEffect?, to defaults: UserDefaults = .standard) {
        DeviceSessionMemory.save(effect, key: defaultsKey, to: defaults)
    }
}

/// JSON in UserDefaults for in-workout state that must outlive the process
/// but not leave the device. Nil removes the key.
enum DeviceSessionMemory {
    static func load<Value: Decodable>(_ type: Value.Type, key: String, from defaults: UserDefaults) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    static func save<Value: Encodable>(_ value: Value?, key: String, to defaults: UserDefaults) {
        guard let value, let data = try? JSONEncoder().encode(value) else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(data, forKey: key)
    }
}
