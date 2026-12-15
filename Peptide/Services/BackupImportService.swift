import Foundation

/// Restores a previously-exported `AppBackup` JSON back into the live
/// `DataStore`. Plan E closing the loop on `ExportService.exportFullBackup`.
///
/// Design constraints:
/// - **Validate before write.** A malformed backup can't be allowed to
///   partial-apply; the user's current data must survive a bad import.
///   `validate(_:)` returns a preview without mutating anything.
/// - **All-or-nothing.** `apply(...)` constructs the new state in
///   memory first, snapshots the current state to a recovery file,
///   then commits in one go.
/// - **Three strategies.** Replace wipes the current state and lands
///   the backup verbatim. Merge keeps existing rows on ID conflict
///   and inserts everything else. DryRun validates without writing.
/// - **Schema-version aware.** Backups carry a `version` string; an
///   import refuses anything whose major version is unknown.
@MainActor
enum BackupImportService {

    /// Soft cap on the raw JSON size. A 50 MB blob is plenty for
    /// years of dose history + meal logs; anything larger is almost
    /// certainly a corrupt file or a different app's export.
    nonisolated static let maxBackupBytes: Int = 50 * 1024 * 1024

    /// Supported `AppBackup.version` major prefixes. A backup whose
    /// version doesn't match one of these is rejected. Update when a
    /// breaking schema change ships.
    nonisolated static let supportedMajorVersions: Set<String> = ["1", "2"]

    /// Controls how the import interacts with the user's current data.
    enum Strategy: Hashable, Sendable {
        /// Wipe current protocols/entries/profile and restore from the
        /// backup wholesale. The dangerous one — used after a fresh
        /// install or when the user explicitly wants to overwrite.
        case replace
        /// Keep existing rows where the ID conflicts with the backup;
        /// insert everything else. Profile fields are kept from the
        /// current state; only newly-encountered IDs in protocols /
        /// entries land. The safe default.
        case merge
        /// Validate only — return the preview without writing.
        case dryRun
    }

    enum ImportError: Error, LocalizedError {
        case fileTooLarge(bytes: Int)
        case invalidJSON(String)
        case unsupportedVersion(String)
        case decodeFailure(String)
        case bounds(String)
        case applyFailed(String)

        /// What the user reads. The associated detail is for the log
        /// (`RestoreBackupSheet` records it); it names fields and limits
        /// that mean nothing to someone restoring their data.
        var errorDescription: String? {
            switch self {
            case .fileTooLarge(let bytes):
                return String(localized: "This backup is unusually large (\(bytes / 1024 / 1024) MB) and was rejected to avoid accidentally importing a different app's export.")
            case .invalidJSON:
                return String(localized: "Couldn't read that file. Make sure it's a Winday backup and try again.")
            case .unsupportedVersion(let v):
                return String(localized: "This backup was created by a version of Winday that this build can't read (\(v)). Update the app and try again.")
            case .decodeFailure, .bounds:
                return String(localized: "This backup looks damaged, so nothing was imported. Try a different backup file.")
            case .applyFailed:
                return String(localized: "The backup checked out but couldn't be restored. Try again.")
            }
        }
    }

    /// Lightweight summary surfaced before the user confirms an import.
    /// Counts are derived from the backup, not the current state.
    struct Preview: Equatable, Sendable {
        let exportDate: Date
        let version: String
        let protocolsCount: Int
        let entriesCount: Int
        let profileName: String
        let hasMealHistory: Bool
        let hasLabHistory: Bool
        let hasWeightHistory: Bool
        /// v2 payloads. Zero/false for a v1 backup — the preview sheet
        /// uses that to say training data is NOT in this backup rather
        /// than implying a "full backup" restores it.
        var workoutSessionsCount: Int = 0
        var routinesCount: Int = 0
        var customPeptidesCount: Int = 0
        /// True when the backup carries any v2 training key, so a Replace
        /// rewrites workouts (to none, when the counts are zero). False
        /// for a v1 backup, which leaves training untouched.
        var hasTrainingData: Bool = false
        /// Set on the realized preview `apply` returns: true only when
        /// the pre-apply safety copy was actually written, so the sheet
        /// never promises one that a full disk prevented.
        var safetyCopySaved: Bool = false
    }

    /// The one place a `Preview` is built. Three call sites summarise
    /// three different states — the backup as it arrived, the backup
    /// under a dry run, and the state that resulted from applying it —
    /// but the fields are identical, and three hand-written copies of
    /// the same eight-field initializer is three chances for one of
    /// them to drift.
    private nonisolated static func preview(
        exportDate: Date,
        version: String,
        protocols: [PeptideProtocol],
        entries: [ProtocolEntry],
        profile: UserProfile,
        workoutSessionsCount: Int = 0,
        routinesCount: Int = 0,
        customPeptidesCount: Int = 0,
        hasTrainingData: Bool = false
    ) -> Preview {
        Preview(
            exportDate: exportDate,
            version: version,
            protocolsCount: protocols.count,
            entriesCount: entries.count,
            profileName: profile.name.isEmpty ? "—" : profile.name,
            hasMealHistory: !profile.mealHistory.isEmpty,
            hasLabHistory: !profile.labHistory.isEmpty,
            hasWeightHistory: !profile.weightHistory.isEmpty,
            workoutSessionsCount: workoutSessionsCount,
            routinesCount: routinesCount,
            customPeptidesCount: customPeptidesCount,
            hasTrainingData: hasTrainingData
        )
    }

    /// The backup summarised as it arrived — nothing applied.
    private nonisolated static func preview(of backup: AppBackup) -> Preview {
        preview(
            exportDate: backup.exportDate,
            version: backup.version,
            protocols: backup.protocols,
            entries: backup.entries,
            profile: backup.profile,
            workoutSessionsCount: backup.workoutSessions?.count ?? 0,
            routinesCount: backup.routines?.count ?? 0,
            customPeptidesCount: backup.customPeptides?.count ?? 0,
            hasTrainingData: backup.carriesTrainingData
        )
    }

    // MARK: - Validate

    /// Parses + structurally validates the backup. Doesn't write
    /// anything. Errors thrown here are user-actionable strings the
    /// UI can render directly. Nonisolated so the restore sheet can
    /// decode a large backup off the main actor.
    nonisolated static func validate(_ data: Data) throws -> (backup: AppBackup, preview: Preview) {
        guard data.count <= maxBackupBytes else {
            throw ImportError.fileTooLarge(bytes: data.count)
        }

        // Step 1: parse as JSON to confirm structure before attempting
        // a typed decode. Surfaces a clearer error for "this isn't
        // JSON" vs "JSON shape doesn't match AppBackup".
        do {
            _ = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ImportError.invalidJSON(error.localizedDescription)
        }

        // Step 2: typed decode.
        let backup: AppBackup
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            backup = try decoder.decode(AppBackup.self, from: data)
        } catch {
            throw ImportError.decodeFailure(error.localizedDescription)
        }

        // Step 3: version gate. Reject unknown major versions so a
        // backup from a future build doesn't apply against this app's
        // older schema and lose fields silently.
        let majorVersion = String(backup.version.split(separator: ".").first ?? "")
        guard supportedMajorVersions.contains(majorVersion) else {
            throw ImportError.unsupportedVersion(backup.version)
        }

        // Step 4: sanity bounds. Catch malformed exports that decode
        // OK but carry nonsensical values (e.g. negative dates, NaN
        // sized arrays).
        try sanityCheck(backup)

        return (backup, preview(of: backup))
    }

    private nonisolated static func sanityCheck(_ backup: AppBackup) throws {
        // Anchor the upper bound at "a power user's lifetime of data" —
        // 10 years of 5 active protocols × 365 daily entries = 18,250.
        // 100k is a 5× safety margin.
        if backup.entries.count > 100_000 {
            throw ImportError.bounds("entries count (\(backup.entries.count)) exceeds the plausible maximum (100,000)")
        }
        if backup.protocols.count > 500 {
            throw ImportError.bounds("protocols count (\(backup.protocols.count)) exceeds the plausible maximum (500)")
        }
        // A daily lifter logs ~365 sessions a year; 50k is a decade at
        // 13/day — beyond any plausible human, so it's a corruption
        // signal, same reasoning as the entry cap above.
        if let sessions = backup.workoutSessions, sessions.count > 50_000 {
            throw ImportError.bounds("workout sessions count (\(sessions.count)) exceeds the plausible maximum (50,000)")
        }
        // Reject obviously-corrupt timestamps.
        let now = Date()
        if backup.exportDate > now.addingTimeInterval(24 * 60 * 60) {
            throw ImportError.bounds("export date is more than a day in the future")
        }
        // A hand-edited or merged backup can repeat an id. Neither copy is
        // in the live store yet, so the upserts would insert both rows.
        try rejectDuplicateIDs(in: backup.protocols, label: "protocols", id: \.id)
        try rejectDuplicateIDs(in: backup.entries, label: "entries", id: \.id)
        try rejectDuplicateIDs(in: backup.workoutSessions ?? [], label: "workout sessions", id: \.id)
        try rejectDuplicateIDs(in: backup.routines ?? [], label: "routines", id: \.id)
        try rejectDuplicateIDs(in: backup.customExercises ?? [], label: "custom exercises", id: \.id)
        try rejectDuplicateIDs(in: backup.personalRecords ?? [], label: "personal records", id: \.exerciseID)
        try rejectDuplicateIDs(in: backup.fasts ?? [], label: "fasts", id: \.id)
    }

    private nonisolated static func rejectDuplicateIDs<T, ID: Hashable>(
        in items: [T],
        label: String,
        id: (T) -> ID
    ) throws {
        guard Set(items.map(id)).count != items.count else { return }
        throw ImportError.bounds("\(label) repeat the same id")
    }

    // MARK: - Apply

    /// Applies a previously-validated backup. The caller is expected
    /// to have already shown the preview to the user and gotten an
    /// explicit Replace / Merge confirmation. Returns the realized
    /// preview (counts after the apply) so the caller can render
    /// "X protocols restored · Y entries restored".
    @discardableResult
    static func apply(
        _ backup: AppBackup,
        strategy: Strategy,
        into dataStore: DataStore
    ) async throws -> Preview {
        guard strategy != .dryRun else {
            // Re-derive the preview from the backup — same shape the
            // validate path produced; nothing committed.
            return preview(of: backup)
        }

        // Snapshot first so a worst-case "everything goes wrong" still
        // has a recovery path, offered back from the restore sheet.
        let snapshot = await BackupSnapshotService.snapshotCurrentState(dataStore: dataStore)
        if let snapshot {
            AppLog.persistence.info(
                "BackupImport: pre-apply snapshot at \(snapshot.lastPathComponent, privacy: .public)"
            )
        }

        // Build the new state in memory, then hand off to DataStore as
        // a single transactional apply. DataStore.applyImport handles
        // the actual write + repo upserts + widget reload.
        let resolvedProtocols: [PeptideProtocol]
        let resolvedEntries: [ProtocolEntry]
        let resolvedProfile: UserProfile

        switch strategy {
        case .replace:
            resolvedProtocols = backup.protocols
            resolvedEntries = backup.entries
            // A backup taken from a pre-Plan-C build has
            // `workoutLegacyMigrationCompleted == false` (decoded
            // via decodeIfPresent) AND a non-empty
            // `profile.workoutHistory`. If we restore that wholesale,
            // the next launch re-runs WorkoutLogMigrationService and
            // creates duplicate StoredWorkoutSession rows for entries
            // already migrated on the original device. Force the
            // marker on so the migration stays skipped. Any genuine
            // legacy entries the backup carries are already in the
            // StoredWorkoutSession stream via the source device's
            // earlier migration; the array on the profile is
            // redundant residue.
            var profile = backup.profile
            profile.workoutLegacyMigrationCompleted = true
            profile.workoutHistory = []
            // Health permission and the biometric lock belong to this
            // device: another phone's backup can't grant HealthKit here or
            // switch on a lock nobody proved they can pass on it.
            profile.healthConnected = dataStore.profile.healthConnected
            profile.biometricLockEnabled = dataStore.profile.biometricLockEnabled
            resolvedProfile = profile
        case .merge:
            // Merge logic: take the current state as the base, then
            // insert any ID not present from the backup. Existing IDs
            // are kept as-is (favours the user's most-recent edits
            // over the backup's possibly-older values).
            let existingProtocolIDs = Set(dataStore.protocols.map(\.id))
            let existingEntryIDs = Set(dataStore.entries.map(\.id))
            resolvedProtocols = dataStore.protocols + backup.protocols.filter {
                !existingProtocolIDs.contains($0.id)
            }
            resolvedEntries = dataStore.entries + backup.entries.filter {
                !existingEntryIDs.contains($0.id)
            }
            // Profile merge: current wins on conflict; every history
            // collection unions in what only the backup holds.
            resolvedProfile = mergeProfile(current: dataStore.profile, incoming: backup.profile)
        case .dryRun:
            // The guard above already returned. Reaching here would
            // mean a future edit removed it — in which case summarising
            // the backup and writing nothing is the behaviour that
            // cannot lose the user's data. A `fatalError` on the
            // restore path could.
            return preview(of: backup)
        }

        // Training + custom-peptide payloads (v2). `nil` on the backup
        // means it predates them — leave the live stores untouched
        // rather than treating "key absent" as "user had none".
        // Replace hands the arrays through verbatim with delete-of-
        // uncarried semantics; Merge keeps current rows on ID conflict,
        // mirroring the protocol/entry strategy above.
        let training = TrainingImport(
            backup: backup,
            strategy: strategy,
            dataStore: dataStore
        )

        do {
            try dataStore.applyImport(
                protocols: resolvedProtocols,
                entries: resolvedEntries,
                profile: keepingHealthWeightsLocal(resolvedProfile, ids: backup.healthWeightIDs),
                training: training
            )
        } catch {
            throw ImportError.applyFailed(error.localizedDescription)
        }
        restoreFasts(backup.fasts, strategy: strategy)
        backup.deviceLocal?.restore(replacing: strategy == .replace)
        // Restored reminder switches only take effect once re-planned.
        Task { await DailyReminderScheduler.reconcile(dataStore: dataStore) }

        var realized = preview(
            exportDate: backup.exportDate,
            version: backup.version,
            protocols: resolvedProtocols,
            entries: resolvedEntries,
            profile: resolvedProfile,
            workoutSessionsCount: training?.workoutSessions.count ?? 0,
            routinesCount: training?.routines.count ?? 0,
            customPeptidesCount: training?.customPeptides.count ?? 0,
            hasTrainingData: training != nil
        )
        realized.safetyCopySaved = snapshot != nil
        return realized
    }

    /// Resolved v2 payload handed to `DataStore.applyImport`. Built
    /// here (not inside DataStore) so the merge strategy lives next to
    /// the protocol/entry merge it mirrors. `nil` = the backup carried
    /// no v2 data at all → training and custom peptides stay untouched.
    struct TrainingImport: Sendable {
        var workoutSessions: [WorkoutSession]
        var routines: [Routine]
        var customExercises: [CustomExercise]
        var personalRecords: [PersonalRecord]
        var customPeptides: [Peptide]
        /// Replace deletes live rows the import didn't carry; Merge
        /// never deletes.
        var deletesUncarried: Bool

        // Nested types don't inherit the enclosing enum's @MainActor —
        // the init reads DataStore, so it must claim isolation itself
        // (CI run 422: "call to main actor-isolated instance method
        // in a synchronous nonisolated context"). apply() is the only
        // caller and is already on the main actor.
        @MainActor
        init?(backup: AppBackup, strategy: Strategy, dataStore: DataStore) {
            // All-nil means a v1 backup: nothing to do.
            guard backup.carriesTrainingData else { return nil }

            let incomingSessions = backup.workoutSessions ?? []
            let incomingRoutines = backup.routines ?? []
            let incomingExercises = backup.customExercises ?? []
            let incomingRecords = backup.personalRecords ?? []
            let incomingPeptides = backup.customPeptides ?? []

            switch strategy {
            case .replace, .dryRun:
                workoutSessions = incomingSessions
                routines = incomingRoutines
                customExercises = incomingExercises
                personalRecords = incomingRecords
                customPeptides = incomingPeptides
                deletesUncarried = true
            case .merge:
                let currentSessions = dataStore.allWorkoutSessionsForBackup()
                let sessionIDs = Set(currentSessions.map(\.id))
                workoutSessions = currentSessions
                    + incomingSessions.filter { !sessionIDs.contains($0.id) }

                let currentRoutines = dataStore.routinesForBackup()
                let routineIDs = Set(currentRoutines.map(\.id))
                routines = currentRoutines
                    + incomingRoutines.filter { !routineIDs.contains($0.id) }

                let currentExercises = dataStore.customExercisesForBackup()
                let exerciseIDs = Set(currentExercises.map(\.id))
                customExercises = currentExercises
                    + incomingExercises.filter { !exerciseIDs.contains($0.id) }

                // PRs key on exerciseID; the repo upserts by it, so a
                // conflicting incoming record would overwrite the
                // current one — filter those out to keep current-wins.
                let currentRecords = dataStore.personalRecordsForBackup()
                let recordIDs = Set(currentRecords.map(\.exerciseID))
                personalRecords = currentRecords
                    + incomingRecords.filter { !recordIDs.contains($0.exerciseID) }

                let currentPeptides = dataStore.customPeptides
                let peptideIDs = Set(currentPeptides.map(\.id))
                customPeptides = currentPeptides
                    + incomingPeptides.filter { !peptideIDs.contains($0.id) }

                deletesUncarried = false
            }
        }
    }

    /// Records the backup's Apple Health weigh-ins as this device's
    /// imports, so the save keeps them off iCloud and deleting one
    /// dismisses its sample. One that can't be recorded is left out, as
    /// an import pass does; Health brings it back.
    private static func keepingHealthWeightsLocal(_ profile: UserProfile, ids: [UUID]?) -> UserProfile {
        let repository = SwiftDataRepository.shared
        let healthIDs = Set(ids ?? [])
        let unrecorded = profile.weightHistory.filter {
            healthIDs.contains($0.id) && !repository.isHealthWeightImport($0.id)
        }
        guard !unrecorded.isEmpty, !repository.recordHealthWeightImports(unrecorded) else { return profile }
        let unrecordedIDs = Set(unrecorded.map(\.id))
        var kept = profile
        kept.weightHistory.removeAll { unrecordedIDs.contains($0.id) }
        return kept
    }

    /// Fasting history lives in its own store, outside `applyImport`.
    /// `nil` is a backup from before fasts were carried: the live fasts
    /// stay as they are. Replace deletes the fasts the backup does not
    /// carry and writes every carried one, so a live fast cannot survive
    /// next to the backup's; Merge keeps the current one on an id
    /// conflict, like every other collection.
    private static func restoreFasts(_ fasts: [FastSession]?, strategy: Strategy) {
        guard let fasts else { return }
        let repository = SwiftDataRepository.shared
        let currentIDs = Set(repository.loadFasts().map(\.id))
        if strategy == .replace {
            let carriedIDs = Set(fasts.map(\.id))
            for id in currentIDs.subtracting(carriedIDs) {
                repository.deleteFast(id: id)
            }
        }
        for fast in fasts where strategy == .replace || !currentIDs.contains(fast.id) {
            repository.upsertFast(fast)
        }
        FastingStore.shared.load()
    }

    /// Field-level merge for `UserProfile`: the same union sync uses, so
    /// every logged record (habits, notes, meals and their day totals,
    /// momentum) comes back, and current state wins on conflict. Weekly
    /// recaps are the one collection sync leaves alone, so they're
    /// unioned here by week, current winning.
    private static func mergeProfile(current: UserProfile, incoming: UserProfile) -> UserProfile {
        var merged = ProfileMergeEngine.reconcile(current, with: incoming)
        merged.weeklySummaries.merge(incoming.weeklySummaries) { currentRecap, _ in currentRecap }
        return merged
    }
}

extension AppBackup {
    /// Any v2 key present. A v1 backup has none, and restoring it leaves
    /// the live workouts, routines, records and custom compounds alone.
    var carriesTrainingData: Bool {
        workoutSessions != nil
            || routines != nil
            || customExercises != nil
            || personalRecords != nil
            || customPeptides != nil
    }
}
