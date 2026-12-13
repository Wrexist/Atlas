import Foundation

/// One exercise within a `WorkoutSession`. Holds the foreign key into
/// the exercise library plus the set list. The exercise itself isn't
/// embedded — the library is a single source of truth and the JSON
/// blob would grow without bound if we duplicated instructions and
/// images on every session.
struct WorkoutExerciseEntry: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    /// `Exercise.id` from the bundled library, or `CustomExercise.id`
    /// for a user-created exercise. Resolved against
    /// `ExerciseLibrary.lookup(id:)` at read time.
    var exerciseID: String
    /// Position within the parent session — drives display order.
    var index: Int
    var sets: [SetEntry]
    /// Per-exercise note (e.g. "switch to wide grip next week"). Caps
    /// at ~280 chars in the UI.
    var note: String?
    /// True when the user emptied the note, so the next workout of this
    /// exercise starts without one. A nil `note` alone only means none was
    /// logged (a Watch import, an exercise added after the fact), which
    /// leaves an older workout's note in place. Never shown.
    var noteCleared: Bool?
    /// User-configured rest seconds between sets for this exercise.
    /// Defaults to `TrainingPreferences.restTimerDefault` when nil so
    /// the timer can flex per-exercise without per-set rows getting
    /// noisy.
    var restSeconds: Int?
    /// Shared by every entry in the same superset; nil for a standalone
    /// exercise. Members are worked in rounds, one set each, before resting.
    var supersetGroup: UUID?
    /// The entry this lift was swapped in from when that entry kept its
    /// logged sets. Those sets were done in the same superset rounds, so
    /// they count toward this entry's round progress.
    var swappedFromEntryID: UUID?

    init(
        id: UUID = UUID(),
        exerciseID: String,
        index: Int,
        sets: [SetEntry] = [],
        note: String? = nil,
        restSeconds: Int? = nil,
        supersetGroup: UUID? = nil
    ) {
        self.id = id
        self.exerciseID = exerciseID
        self.index = index
        self.sets = sets
        self.note = note
        self.restSeconds = restSeconds
        self.supersetGroup = supersetGroup
    }

    /// Working-set volume for this exercise (warm-ups + incomplete sets
    /// excluded). Drives the per-exercise volume row on the finish
    /// screen.
    var workingVolumeKg: Double {
        sets.reduce(0) { $0 + $1.volumeKg }
    }

    /// Canonical inclusion rule for training maps and exercise history.
    var completedWorkingSets: [SetEntry] {
        sets.filter { $0.completed && !$0.isWarmup }
    }

    /// Top working set's estimated 1RM, used for PR detection. Returns
    /// `nil` when no set is eligible.
    var topEstimatedOneRepMaxKg: Double? {
        sets.compactMap(\.estimatedOneRepMaxKg).max()
    }

    /// The set the lifter loads the bar for next: the next set to do, or
    /// the last set once all are done.
    var setToLoad: SetEntry? {
        nextSetToDo ?? sets.last
    }

    /// The set to do next. Warm-ups lead only until the first working set
    /// is logged; after that a skipped warm-up no longer holds the
    /// exercise open, so this is the first unchecked working set.
    var nextSetToDo: SetEntry? {
        let workingStarted = sets.contains { !$0.isWarmup && $0.completed }
        return sets.first { !$0.completed && !(workingStarted && $0.isWarmup) }
    }

    /// Every working set is logged. Warm-ups don't count either way.
    var workingSetsDone: Bool {
        let working = sets.filter { !$0.isWarmup }
        return !working.isEmpty && working.allSatisfy(\.completed)
    }

    /// The number a set is shown and spoken with: its 1-based position
    /// among the working sets, so warm-ups never shift it. Nil for a
    /// warm-up.
    func workingNumber(of set: SetEntry) -> Int? {
        guard !set.isWarmup else { return nil }
        return sets.filter { !$0.isWarmup }.firstIndex { $0.id == set.id }.map { $0 + 1 }
    }
}

/// One workout — the canonical unit of training. Created when the user
/// taps Start on a routine (or "Empty workout"); receives sets as the
/// user checks them off; sealed on Finish, which also writes an
/// `HKWorkout` sample when HealthKit is wired (deferred to a later
/// commit).
///
/// Persisted as a SwiftData `@Model` via `StoredWorkoutSession` —
/// the value type is the in-memory shape passed around by services
/// and views; the `@Model` is the on-disk shell that JSON-encodes
/// the `exercises` array.
struct WorkoutSession: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    /// Optional display name. Defaults to the routine name when one is
    /// active, otherwise nil (the UI shows "Workout · Mon May 15").
    var name: String?
    /// Foreign key into the user's routine library when this session
    /// was started from a saved template. Nil for empty workouts.
    var routineID: UUID?
    /// Reserved for structured programs, which don't exist yet; always
    /// nil. Kept so the stored schema stays stable.
    var programID: UUID?
    /// Wall-clock start time. Drives the calendar dot and the in-app
    /// elapsed-timer fallback when scenePhase background-restoration
    /// can't trust an Activity timestamp.
    var startedAt: Date
    /// Set on Finish. Nil while the workout is active; presence of a
    /// finishedAt is the source of truth for "is this still in
    /// progress?".
    var finishedAt: Date?
    var exercises: [WorkoutExerciseEntry]
    /// Free-form per-session note. Optional.
    var note: String?
    /// User's "How did it go?" rating 1–5, captured on the finish
    /// screen. Optional.
    var perceivedEffort: Int?
    var focus: WorkoutFocusState?

    init(
        id: UUID = UUID(),
        name: String? = nil,
        routineID: UUID? = nil,
        programID: UUID? = nil,
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        exercises: [WorkoutExerciseEntry] = [],
        note: String? = nil,
        perceivedEffort: Int? = nil,
        focus: WorkoutFocusState? = nil
    ) {
        self.id = id
        self.name = name
        self.routineID = routineID
        self.programID = programID
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.exercises = exercises
        self.note = note
        self.perceivedEffort = perceivedEffort
        self.focus = focus
    }

    /// `true` while the user is mid-workout — exactly one session per
    /// user should ever be in this state. `WorkoutSessionService`
    /// enforces the invariant on start.
    var isActive: Bool { finishedAt == nil }

    /// The name to show, falling back to "Workout" when the user left
    /// it nil, empty or whitespace.
    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? String(localized: "Workout") : trimmed
    }

    /// Total elapsed seconds. Snapshots wall-clock against `Date()`
    /// while active so the UI can render a live duration without the
    /// service pumping a publisher.
    func elapsedSeconds(now: Date = Date()) -> Int {
        let end = finishedAt ?? focus?.pausedAt ?? now
        return max(0, Int(end.timeIntervalSince(startedAt) - (focus?.pausedSeconds ?? 0)))
    }

    /// Total working volume across every exercise, in kilograms. Drives
    /// the finish-screen hero stat and the weekly Insights chart.
    var totalVolumeKg: Double {
        exercises.reduce(0) { $0 + $1.workingVolumeKg }
    }

    /// Exercises with at least one completed working set — the count the
    /// recap shows, so detail, history and summary agree.
    var loggedExerciseCount: Int {
        exercises.filter { !$0.completedWorkingSets.isEmpty }.count
    }

    /// Total completed working sets — warm-ups and unchecked sets
    /// excluded. Drives the "X sets" pill on the history row.
    var completedSetCount: Int {
        exercises.reduce(0) { acc, ex in
            acc + ex.completedWorkingSets.count
        }
    }
}

// MARK: - Day assignment

extension WorkoutSession {
    /// The instant that decides which day and week a workout counts
    /// toward. A session that runs past midnight belongs to the day it
    /// started, on every surface: history, calendar, streaks, weekly
    /// totals and widgets. The repository's date-window fetches filter on
    /// `startedAt` too, so a windowed read and this rule always agree.
    var dayAnchor: Date { startedAt }

    /// Start of the calendar day this workout belongs to.
    func day(in calendar: Calendar) -> Date {
        calendar.startOfDay(for: dayAnchor)
    }
}

extension WorkoutSession {
    /// `WorkoutExerciseEntry.workingNumber(of:)` for a set handed over
    /// without its entry, as the recap's filtered lists do.
    func workingNumber(of set: SetEntry, inEntry entryID: UUID) -> Int? {
        exercises.first { $0.id == entryID }?.workingNumber(of: set)
    }
}
