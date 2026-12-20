import SwiftUI
import WidgetKit

@MainActor @Observable
final class DataStore {
    var protocols: [PeptideProtocol] {
        didSet {
            cacheVersion &+= 1
            revision &+= 1
            protocolsNeedSave = true
        }
    }
    var entries: [ProtocolEntry] {
        didSet {
            cacheVersion &+= 1
            revision &+= 1
            entriesNeedSave = true
        }
    }
    var profile: UserProfile {
        didSet {
            revision &+= 1
            profileNeedsSave = true
        }
    }
    var customPeptides: [Peptide] {
        didSet { peptideDatabaseCache = nil }
    }

    /// False while custom-peptides.json exists but couldn't be read.
    /// Saving then would replace the unread library with only what this
    /// session added.
    @ObservationIgnored private var customPeptidesReadable = true
    /// When the work hours last learned from the user's logs.
    @ObservationIgnored private var lastWorkLearning: Date?
    /// The night that ended today, from Health's sleep: the Now card's
    /// morning follows a late wake, and a short night lightens the
    /// workout. Moving it re-plans Today and the widget.
    private(set) var todayNight: SleepScoreEngine.Night? {
        didSet { revision &+= 1 }
    }

    /// When the user woke today.
    var todayWake: Date? { todayNight?.end }

    /// The last workdays didn't look like the work hours: Today asks once
    /// whether the shifts changed.
    private(set) var asksShiftChange = false

    /// The user answered the shift question either way; it stays away
    /// for two weeks.
    func answerShiftChange() {
        ShiftChangeEngine.markAsked()
        asksShiftChange = false
    }

    /// The day a gym workout recorded only in Health (the Watch Workout
    /// app, another app) was last seen on, so a day trained there keeps
    /// the workout reminder and Today's workout row quiet too.
    private(set) var healthTrainedDay: Date? {
        didSet { revision &+= 1 }
    }

    /// Runs and rides from Apple Health over `RunPlanEngine`'s window,
    /// with the types the user picked laid over them, so Today's plan can
    /// size an easy run and count them as leg work. In memory only: Health
    /// stays the only copy. Nil until the first read; empty without Health.
    private(set) var recentRunsAndRides: [ImportedCardioWorkout]? {
        didSet { revision &+= 1 }
    }
    /// What Health's workouts say the user's group classes are like, by
    /// class: how many it found, the usual length and active energy. In
    /// memory only; empty without Health or classes.
    private(set) var groupClassLearning: [UUID: GroupClassEngine.Learned] = [:] {
        didSet { revision &+= 1 }
    }
    /// Dives from Apple Health over the same window, kept apart from the
    /// runs: a dive isn't leg work, but one that ended today keeps heavy
    /// lifting off today's plan. In memory only; empty without Health.
    private(set) var recentDives: [ImportedCardioWorkout] = [] {
        didSet { revision &+= 1 }
    }
    /// The days Health had any workout on over the same window, as of
    /// the last read that worked. Nil before the first one, without
    /// Health, or after Health couldn't be read on every try so far.
    private(set) var externalWorkoutRead: ExternalWorkoutRead? {
        didSet { revision &+= 1 }
    }
    /// One read at a time: an older read finishing last would put back
    /// runs a newer one had already replaced.
    @ObservationIgnored private var recentRunsTask: Task<Void, Never>?

    /// Whether `day` has a gym workout that lives only in Health.
    func trainedInHealth(on day: Date, calendar: Calendar = .current) -> Bool {
        healthTrainedDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
    }

    /// A finished session in Atlas, or a gym workout only Health has.
    func hasTrained(on day: Date, calendar: Calendar = .current) -> Bool {
        workoutSummary(for: day).count > 0 || trainedInHealth(on: day, calendar: calendar)
    }

    /// Observable counterpart to the private `cacheVersion`. Views key
    /// `.task(id:)` / `.onChange(of:)` off this to recompute a derived
    /// snapshot exactly once per mutation, instead of doing the work inline
    /// in `body` where it re-runs on every render pass.
    ///
    /// It's deliberately *not* `@ObservationIgnored` — that's the whole point.
    private(set) var revision: Int = 0

    /// Bumps only when stored workout history may have changed (finish,
    /// edit, delete, restore, a pull from another device). Views that
    /// derive from the full history key their `.task(id:)` off this, not
    /// `revision`, so logging a meal or a dose doesn't re-decode years of
    /// workouts.
    private(set) var trainingRevision: Int = 0

    /// `finishedWorkoutHistory()`'s result for one `trainingRevision`.
    @ObservationIgnored private var finishedHistoryCache: (revision: Int, sessions: [WorkoutSession])?

    /// Non-fatal banner message for the UI. Set when persistence falls back to
    /// in-memory storage so the user knows changes won't survive relaunch.
    var lastError: String?

    /// True when data is being synced to iCloud via CloudKit.
    var isCloudSyncEnabled: Bool { repo.isCloudSyncEnabled }

    /// True while the store is in App Store screenshot mode. All
    /// `performSaveNow()` calls short-circuit so demo data never
    /// touches disk. Real protocols / entries / profile sit
    /// untouched in the SwiftData store and on the JSON sidecars,
    /// ready to be restored the moment the user flips the toggle
    /// back off (see `ScreenshotMode.deactivate(in:)`).
    @ObservationIgnored
    var isEphemeral: Bool = false

    private let repo: SwiftDataRepository

    // MARK: - Cache (avoids recomputing expensive stats on every toggle)
    //
    // Each cached field stores the cacheVersion it was computed at. didSet on
    // `protocols`/`entries` increments cacheVersion automatically — readers
    // recompute when their stored version is stale. `bumpVersionIfDayChanged`
    // covers caches that depend on "today" (todayEntries, streaks) so they invalidate on midnight rollover.
    @ObservationIgnored private var cacheVersion: Int = 0
    @ObservationIgnored private var versionedDay: Date = Calendar.current.startOfDay(for: Date())
    /// The day `revision` last moved for a rollover. Separate from
    /// `versionedDay`, which any read of a cached stat advances quietly.
    @ObservationIgnored private var revisionDay: Date = Calendar.current.startOfDay(for: Date())

    /// When activation last pulled from HealthKit. A glance at Control
    /// Center or a Face ID prompt also re-activates the scene, and each
    /// pull republishes to the Watch and widgets.
    @ObservationIgnored private var lastHealthRefresh: Date?
    private static let healthRefreshInterval: TimeInterval = 5 * 60

    /// IDs scheduled for delete on the next save. Replaces the
    /// previous "bulk-replace and delete-missing" save path that
    /// silently dropped CloudKit-added records the local in-memory
    /// state hadn't picked up yet. Removal sites populate these;
    /// `performSaveNow` drains them.
    @ObservationIgnored private var pendingProtocolDeletions: Set<UUID> = []
    @ObservationIgnored private var pendingEntryDeletions: Set<UUID> = []

    // Per-collection dirty tracking. Every debounced save used to upsert
    // all protocols AND all entries AND re-encode the whole profile —
    // roughly ten JSON blobs, some of them unbounded (meal history, lab
    // values, weekly summaries) — for a single dose toggle. It also ran
    // in full on every background transition, whether or not anything
    // had changed.
    //
    // Set by the `didSet` observers above, cleared only once the batch
    // actually commits: if a save fails, the collection stays dirty and
    // the next save retries it, rather than the change being dropped.
    @ObservationIgnored private var protocolsNeedSave = false
    @ObservationIgnored private var entriesNeedSave = false
    @ObservationIgnored private var profileNeedsSave = false

    /// Entries as this device last read them from, or wrote them to, the
    /// store. A save upserts only the entries that differ from it, so one
    /// dose toggle doesn't fetch and rewrite the whole dose history.
    @ObservationIgnored private var persistedEntries: [UUID: ProtocolEntry] = [:]

    /// The profile as this device last read it from, or wrote it to, the
    /// store. Saves pass it as the baseline so a column this device
    /// didn't edit keeps whatever another device synced into it, rather
    /// than being reverted by in-memory state that predates the import.
    @ObservationIgnored private var persistedProfile: UserProfile?

    @ObservationIgnored private var _todayEntries: (version: Int, value: [ProtocolEntry])?
    @ObservationIgnored private var _currentStreak: (version: Int, value: Int)?
    @ObservationIgnored private var _doseDaysLogged: (version: Int, value: Int)?
    @ObservationIgnored private var _bestStreak: (version: Int, value: Int)?
    @ObservationIgnored private var _nextDose: (version: Int, value: ProtocolEntry?)?
    @ObservationIgnored private var _entriesByDay: (version: Int, value: [Date: [ProtocolEntry]])?
    @ObservationIgnored private var _activeEntriesByDay: (version: Int, value: [Date: [ProtocolEntry]])?
    @ObservationIgnored private var _stackPeptides: (version: Int, value: [Peptide])?
    @ObservationIgnored private var _stackWarnings: (version: Int, value: [ProtocolRecommendationEngine.Warning])?
    @ObservationIgnored private var _stackRecommendations: (version: Int, value: [ProtocolRecommendationEngine.Recommendation])?
    @ObservationIgnored private var _smartCycleSuggestions: (version: Int, value: [SmartCyclePlanner.Suggestion])?
    @ObservationIgnored private var _stackCompleteness: (version: Int, value: ProtocolRecommendationEngine.ProtocolCompleteness?)?
    @ObservationIgnored private var _cycleTransitions: (version: Int, value: [ProtocolRecommendationEngine.CycleTransition])?
    @ObservationIgnored private var _topInsightCategory: (version: Int, value: InsightEngine.InsightType?)?

    private func bumpVersionIfDayChanged() {
        let today = Calendar.current.startOfDay(for: Date())
        if today != versionedDay {
            versionedDay = today
            cacheVersion &+= 1
        }
    }

    /// Entries keyed by start-of-day. Cached against `cacheVersion`, so all
    /// the per-day stats (currentStreak, doseDaysLogged, bestStreak)
    /// share one O(n) group pass per mutation instead of re-filtering the
    /// entries array per day.
    var entriesByDay: [Date: [ProtocolEntry]] {
        if let cached = _entriesByDay, cached.version == cacheVersion { return cached.value }
        let grouped = entries.groupedByDay
        _entriesByDay = (cacheVersion, grouped)
        return grouped
    }

    /// `entriesByDay` filtered down to entries that belong to a currently
    /// active protocol. Streak math uses this so a user who paused a
    /// protocol mid-cycle isn't credited for days that no longer count,
    /// while historical counts keep using the full `entriesByDay`.
    var activeEntriesByDay: [Date: [ProtocolEntry]] {
        // Cached against cacheVersion like `entriesByDay` — both
        // `currentStreak` and `bestStreak` call this, and they're
        // reached from view bodies, so the unfiltered version re-ran
        // the group + filter on every body pass. Protocol status
        // changes bump cacheVersion (same invariant the stack caches
        // rely on), so the key stays correct.
        if let cached = _activeEntriesByDay, cached.version == cacheVersion { return cached.value }
        let activeIds = Set(activeProtocols.map(\.id))
        let filtered = entriesByDay.compactMapValues { dayEntries -> [ProtocolEntry]? in
            let dayFiltered = dayEntries.filter { activeIds.contains($0.protocolId) }
            return dayFiltered.isEmpty ? nil : dayFiltered
        }
        _activeEntriesByDay = (cacheVersion, filtered)
        return filtered
    }

    init(seedSampleData: Bool = false) {
        // Initialize ALL stored properties first so Swift's two-phase init
        // is satisfied before any method calls on self.
        self.repo      = SwiftDataRepository.shared
        self.protocols = []
        self.entries   = []
        self.profile   = .fresh
        let storedCustomPeptides = DataStore.readCustomPeptides()
        self.customPeptides = storedCustomPeptides ?? []
        self.customPeptidesReadable = storedCustomPeptides != nil

        // Phase 2: self is fully initialized — safe to call methods.
        if repo.isAwaitingAccountDecision {
            // Held closed by an account change (A116) — not broken. The
            // app root asks the user what to do with the data.
            self.isAwaitingCloudAccountDecision = true
        } else if repo.isInoperable {
            // Never advise reinstalling: deleting the app erases any data
            // that hasn't reached iCloud yet.
            self.lastError = String(localized: "Winday can't open its storage. Restart the app; if this keeps happening, contact support before deleting the app.")
        } else if repo.isUsingFallbackStore {
            self.lastError = String(localized: "Storage unavailable — changes won't be saved between launches.")
        }
        // Cold launch loads only the recent entry window synchronously —
        // every first-frame surface (Today, calendar month, 13-week
        // detail, streaks) reads inside it — and backfills the long
        // tail (exports, lifetime totals) right after, so a multi-year
        // history doesn't decode row-by-row before first frame.
        let entryWindowStart = Self.recentEntryWindowStart()
        let savedProtocols = repo.loadProtocols()
        let savedEntries   = repo.loadEntries(
            onOrAfter: entryWindowStart,
            resolvingFrom: Self.entryPeptideIndex(protocols: savedProtocols, customPeptides: customPeptides)
        )
        let savedProfile   = repo.loadProfile()
        let hasOlderEntries = repo.entryCount() > savedEntries.count

        let isReturningUser = !savedProtocols.isEmpty || !savedEntries.isEmpty || hasOlderEntries || savedProfile != nil
        if isReturningUser {
            // Returning user: recover what we can. Using || (not &&) so a single
            // corrupt record doesn't erase the user's entire dataset.
            self.protocols = savedProtocols
            self.entries   = savedEntries
            self.profile   = savedProfile ?? .fresh
            self.persistedProfile = savedProfile
            if let savedProfile {
                HealthSyncSettings.adoptSyncedNutritionFlag(savedProfile.healthKitNutritionEnabled)
                adoptDeviceHealthConnection()
            }
            if syncCustomPeptides(), savedProfile != nil {
                repo.saveProfile(profile, since: persistedProfile)
                persistedProfile = profile
            }
            // Everything above came off disk and is already persisted.
            // A synthesised `.fresh` profile is the exception: there's no
            // row for it yet, so it stays dirty until the first save
            // writes one.
            protocolsNeedSave = false
            markEntriesPersisted()
            profileNeedsSave = savedProfile == nil
            regenerateTodayEntries()
            stampLegacyPauses(fallbackStart: entryWindowStart)
            // Plan C — drain the legacy `profile.workoutHistory` array
            // into the structured `StoredWorkoutSession` store the
            // Train tab reads from. Idempotent; flips a marker on the
            // profile so the migration is a no-op on every subsequent
            // launch.
            //
            // Persist whenever the marker transitions to true — that
            // includes the "no legacy entries to migrate" path where
            // we still need the marker stamped so the service doesn't
            // re-evaluate the (always-empty) array on every launch
            // forever. The save-after path is the only place the
            // marker actually reaches disk.
            let markerWasFalse = !profile.workoutLegacyMigrationCompleted
            _ = WorkoutLogMigrationService.migrateIfNeeded(profile: &profile, repository: repo)
            if markerWasFalse && profile.workoutLegacyMigrationCompleted {
                repo.saveProfile(profile)
                persistedProfile = profile
            }
            let goals = LegacyGoalMigration.migrate(goals: profile.goals, primaryGoal: profile.primaryGoal)
            let freezeDays = StreakFreezeService.migratingLegacyKeys(profile.streakFreezeDays)
            if goals.goals != profile.goals || goals.primaryGoal != profile.primaryGoal
                || freezeDays != profile.streakFreezeDays {
                profile.goals = goals.goals
                profile.primaryGoal = goals.primaryGoal
                profile.streakFreezeDays = freezeDays
                repo.saveProfile(profile)
                persistedProfile = profile
            }
        } else if seedSampleData {
            // Tests/previews: seed mock data
            let sampleProtocols = MockProtocols.all
            self.protocols = sampleProtocols
            self.entries = Self.generateInitialEntries(for: sampleProtocols)
            self.profile = MockProfile.current
            regenerateTodayEntries()
            // Seed path is one-shot bulk data; flush synchronously so a second
            // DataStore (e.g. in tests) sees the persisted state immediately
            // instead of waiting on the save debounce.
            performSaveNow()
        }
        // else: clean slate — already set to [] and .fresh above

        if hasOlderEntries {
            scheduleEntryBackfill(before: entryWindowStart)
        }
        if isReturningUser {
            seedAchievementsIfNeeded()
        } else if !seedSampleData {
            AchievementService.shared.markSeeded()
        }

        // If screenshot mode is currently enabled (set in
        // UserDefaults from a previous session before this cold
        // boot), swap in the demo seed before anyone reads state.
        // Done last so the swap also overrides any data that
        // hydrated from the repo branches above.
        ScreenshotMode.shared.bootstrapIfActive(in: self)

        // Self-register the current instance so App Intents and
        // other extension-style entry points can reach the running
        // store from outside the View hierarchy. Setting at the end
        // of init means callers never see a half-initialised store.
        Self.current = self

        // Clear the in-memory cache + reload from disk if the user
        // switches iCloud accounts mid-session. Without this the
        // previous account's protocols + entries would remain visible
        // to the new account until the next app launch.
        NotificationCenter.default.addObserver(
            forName: .peptideXiCloudIdentityChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleIdentityChange()
            }
        }

        // A launch while the device was locked (notification action,
        // Siri intent) may not have been able to read the library.
        NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.retryUnreadableCustomPeptides()
                self?.refreshHealthIfDue()
            }
        }

        // New Health samples while the app runs: the Watch glance would
        // otherwise keep last night's missing sleep, and the workout reminder
        // a Watch-only workout, until the next activation.
        NotificationCenter.default.addObserver(
            forName: .healthSamplesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshWatchVitals()
                await self?.refreshTodayWake(now: Date())
                await self?.refreshHealthTraining(now: Date())
                self?.scheduleRecentRunsRefresh()
            }
        }

        // Ingest remote CloudKit changes. Before this observer existed,
        // rows written on another device reached memory only via one
        // pull-to-refresh or a relaunch — and the debounced save's
        // wholesale upsert of stale in-memory state could silently
        // revert the other device's writes in the meantime.
        NotificationCenter.default.addObserver(
            forName: .peptideXCloudKitImportCompleted,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleCloudImportRefresh()
            }
        }
    }

    /// Coalesces CloudKit-import notifications (they fire in bursts
    /// during a sync) into one `reloadFromDisk()`, deferred while a
    /// local change hasn't reached the store yet — the user's in-memory
    /// edits win locally and land via their own save; reloading over
    /// them mid-edit would drop keystrokes. If the store never goes
    /// quiet within the retry budget the refresh is skipped; the next
    /// import event catches up.
    @ObservationIgnored private var cloudImportRefreshTask: Task<Void, Never>?

    @MainActor
    private func scheduleCloudImportRefresh() {
        guard !isEphemeral else { return }
        cloudImportRefreshTask?.cancel()
        cloudImportRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            var attempts = 0
            while !Task.isCancelled, self?.hasUnsavedChanges == true, attempts < 10 {
                try? await Task.sleep(for: .seconds(1))
                attempts += 1
            }
            guard !Task.isCancelled,
                  let self,
                  !self.hasUnsavedChanges,
                  !self.isEphemeral
            else { return }
            AppLog.persistence.log("CloudKit import finished; refreshing in-memory state")
            self.reloadFromDisk()
            // Yesterday's meals may have just arrived: hand back a freeze
            // spent before they did.
            self.forgiveMissedDayIfNeeded()
        }
    }

    /// True while an in-memory change hasn't been committed: a debounced
    /// save is pending, or the last one failed and left state dirty.
    var hasUnsavedChanges: Bool {
        pendingSaveTask != nil || protocolsNeedSave || entriesNeedSave || profileNeedsSave
            || !pendingProtocolDeletions.isEmpty || !pendingEntryDeletions.isEmpty
    }

    @MainActor
    private func handleIdentityChange() {
        AppLog.persistence.error("iCloud identity changed; clearing + reloading from new store")
        // Cancel any debounced save still in flight — it captured the
        // previous identity's in-memory state and, if it fired after
        // the container swap, would either be dropped silently or
        // written against the new account's store.
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        // Drop pending writes — they belong to the previous identity
        // and the next save's diff would otherwise commit them against
        // the new container.
        pendingProtocolDeletions.removeAll()
        pendingEntryDeletions.removeAll()
        // Clear first so any UI binding that runs between the clear
        // and the reload doesn't see a mix of the two identities'
        // data. didSet on protocols/entries auto-bumps cacheVersion
        // so every derived metric (streaks, insights, etc.)
        // recomputes against the cleared state.
        protocols = []
        entries = []
        profile = .fresh
        // The blank profile is no edit of the user's. Left dirty with no
        // save pending, it would hold off every CloudKit import refresh
        // while the new account's rows arrive.
        profileNeedsSave = false
        persistedProfile = nil
        // The library file is gone when the previous account's
        // device-local records were removed with it.
        if let stored = Self.readCustomPeptides() {
            customPeptides = stored
            customPeptidesReadable = true
        }
        WorkoutSessionService.shared.reloadActiveSession()
        isAwaitingCloudAccountDecision = repo.isAwaitingAccountDecision
        // SwiftDataRepository's identity handler swaps the container
        // BEFORE posting the notification, so loadProtocols / etc.
        // here read from the new identity's store. If the new
        // account has synced data this surfaces it immediately
        // instead of forcing the user through a relaunch to see
        // their own records.
        reloadFromDisk()
    }

    /// True while the store is held closed after an iCloud sign-out or
    /// account switch left the previous account's data on the device
    /// (A116). The app root asks the user to keep or remove it.
    private(set) var isAwaitingCloudAccountDecision = false

    /// False while memory doesn't hold the user's real store: demo data,
    /// the account-change hold, or a store that couldn't open or fell
    /// back to memory. A restore point taken then would be empty, list
    /// first, and push good points out of their retention slots.
    var canTakeRestorePoint: Bool {
        !isEphemeral && !isAwaitingCloudAccountDecision && !repo.isInoperable && !repo.isUsingFallbackStore
    }

    /// Clears the prompt flag first, synchronously, so the alert can't
    /// flash back while the reload is pending. A failed removal keeps the
    /// store held (the hold persists, so the next launch asks again) and
    /// says so in the banner.
    func resolveCloudAccountChange(removingLocalData: Bool) {
        isAwaitingCloudAccountDecision = false
        // Nothing saved during the hold may land in the reopened store.
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        guard repo.resolveAccountChange(removingLocalData: removingLocalData) else {
            lastError = String(localized: "Winday couldn't remove the previous account's data. Restart Winday to try again.")
            return
        }
        // Reload now rather than after the notification's Task hop, so no
        // save can run against the reopened store with the cleared state.
        handleIdentityChange()
    }

    /// The currently-active `DataStore`, set by `init` and consumed
    /// by code that can't go through SwiftUI's `@Environment` —
    /// notably App Intents (Siri / Shortcuts / Action Button), which
    /// run in the app's process but outside the view tree.
    ///
    /// `Optional` rather than force-construct because intents can in
    /// theory fire before the SwiftUI scene's init completes the
    /// `_dataStore = State(...)` wrapping. Callers should fall
    /// through to "create a fresh one" (`DataStore()` reads from
    /// disk) on a nil read.
    @ObservationIgnored
    static var current: DataStore?

    // MARK: - Peptide Database

    /// The bundled catalog plus the user's own entries. Reads
    /// `PeptideDatabase.shared` lazily rather than caching it in a
    /// stored property — a stored one made `DataStore.init` decode
    /// ~930 KB of JSON on the main thread before the first frame.
    /// Merged once and reused until `customPeptides` changes; the
    /// catalog is 208 entries and this is read from list bodies.
    var peptideDatabase: [Peptide] {
        // Read before the cache check so observers still track
        // `customPeptides` on a cache hit.
        let custom = customPeptides
        if let cached = peptideDatabaseCache { return cached }
        let merged = PeptideDatabase.shared + custom
        peptideDatabaseCache = merged
        return merged
    }

    @ObservationIgnored private var peptideDatabaseCache: [Peptide]?

    /// Full records that stored dose snapshots resolve against (A379):
    /// the protocols' peptides — the records doses are generated from —
    /// then custom peptides. The bundled catalog is left out on purpose:
    /// this runs in `init`, and reading it there would put its ~930 KB
    /// decode back on the launch path.
    private var entryPeptideIndex: [UUID: Peptide] {
        Self.entryPeptideIndex(protocols: protocols, customPeptides: customPeptides)
    }

    private static func entryPeptideIndex(
        protocols: [PeptideProtocol], customPeptides: [Peptide]
    ) -> [UUID: Peptide] {
        EntryPeptideSnapshot.index(protocols.flatMap(\.peptides) + customPeptides)
    }

    func addCustomPeptide(_ peptide: Peptide) {
        customPeptides.append(peptide)
        profile.customPeptides.append(peptide)
        save()
        retryUnreadableCustomPeptides()
        guard customPeptidesReadable else {
            lastError = Self.saveFailureMessage
            return
        }
        PersistenceService.shared.saveCustomPeptides(customPeptides)
        Haptics.success()
    }

    /// The synced library first, then whatever only this device's cache
    /// holds. Custom peptides are never edited or deleted, so a union by
    /// id loses nothing.
    static func mergedCustomPeptides(synced: [Peptide], local: [Peptide]) -> [Peptide] {
        let syncedIDs = Set(synced.map(\.id))
        return synced + local.filter { !syncedIDs.contains($0.id) }
    }

    /// Brings the synced library and custom-peptides.json together: a
    /// compound added on another device reaches the library here, and
    /// one only this device had (saved before the library synced)
    /// reaches iCloud. True when the profile changed and needs a save.
    @discardableResult
    private func syncCustomPeptides() -> Bool {
        retryUnreadableCustomPeptides()
        let merged = Self.mergedCustomPeptides(synced: profile.customPeptides, local: customPeptides)
        if merged != customPeptides {
            customPeptides = merged
            // An unread file would be replaced by only what this session
            // holds; the next successful read merges it in instead.
            if customPeptidesReadable { PersistenceService.shared.saveCustomPeptides(merged) }
        }
        guard merged != profile.customPeptides else { return false }
        profile.customPeptides = merged
        return true
    }

    private static func readCustomPeptides() -> [Peptide]? {
        do {
            return try PersistenceService.shared.loadCustomPeptides()
        } catch {
            AppLog.persistence.error("Custom peptides unreadable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Re-reads a library that was unreadable at launch and keeps any
    /// peptide added since, writing the merge back.
    private func retryUnreadableCustomPeptides() {
        guard !customPeptidesReadable, let stored = Self.readCustomPeptides() else { return }
        let storedIDs = Set(stored.map(\.id))
        let addedSince = customPeptides.filter { !storedIDs.contains($0.id) }
        customPeptides = stored + addedSince
        customPeptidesReadable = true
        if !addedSince.isEmpty {
            PersistenceService.shared.saveCustomPeptides(customPeptides)
        }
    }

    // MARK: - Protocols

    var activeProtocols: [PeptideProtocol] {
        protocols.filter { $0.status == .active }
    }

    var pausedProtocols: [PeptideProtocol] {
        protocols.filter { $0.status == .paused }
    }

    var completedProtocols: [PeptideProtocol] {
        protocols.filter { $0.status == .completed }
    }

    func addProtocol(_ newProtocol: PeptideProtocol) {
        protocols.insert(newProtocol, at: 0)
        appendTodayEntries(for: newProtocol)
        save()
        rescheduleNotificationsIfEnabled()
        Haptics.success()
    }

    func deleteProtocol(id: UUID) {
        // Track the deletion explicitly so the save path can mirror
        // it through to SwiftData / CloudKit; the removeAll on the
        // arrays themselves is what the UI binds to.
        pendingProtocolDeletions.insert(id)
        let removedEntryIDs = entries.filter { $0.protocolId == id }.map(\.id)
        pendingEntryDeletions.formUnion(removedEntryIDs)
        protocols.removeAll { $0.id == id }
        entries.removeAll { $0.protocolId == id }
        // Its journal notes go too: the timeline that shows them is gone,
        // and they are the user's own words about their health.
        profile.protocolNotes.removeAll { $0.protocolID == id }
        save()
        rescheduleNotificationsIfEnabled()
        reconcileDoseLiveActivities()
    }

    /// Dates the pause of protocols paused before pauses were recorded,
    /// once, so their paused days stop counting as missed doses.
    private func stampLegacyPauses(fallbackStart: Date) {
        var stamped = protocols
        var changed = false
        for index in stamped.indices {
            let id = stamped[index].id
            let hasLoggedDose = entries.contains { $0.protocolId == id && $0.completed }
            guard stamped[index].stampLegacyPause(entries: entries, fallbackStart: fallbackStart) else { continue }
            changed = true
            // The launch window may not reach the last dose; re-date the
            // pause once older entries have loaded.
            if !hasLoggedDose { legacyPausesAwaitingBackfill.insert(id) }
        }
        guard changed else { return }
        protocols = stamped
        repo.upsertProtocols(protocols)
        protocolsNeedSave = false
    }

    /// Re-dates pauses that were stamped from the launch-window cutoff,
    /// now that dose history older than the window is in memory.
    private func restampLegacyPausesAfterBackfill(calendar: Calendar = .current) {
        guard !legacyPausesAwaitingBackfill.isEmpty else { return }
        var updated = protocols
        var changed = false
        for index in updated.indices where legacyPausesAwaitingBackfill.contains(updated[index].id) {
            let id = updated[index].id
            guard updated[index].status == .paused,
                  let pausedSince = updated[index].pausedSince,
                  let lastLogged = entries.filter({ $0.protocolId == id && $0.completed }).map(\.date).max(),
                  let dayAfter = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: lastLogged)),
                  dayAfter < pausedSince
            else { continue }
            updated[index].pausedSince = dayAfter
            changed = true
        }
        legacyPausesAwaitingBackfill.removeAll()
        guard changed else { return }
        protocols = updated
        repo.upsertProtocols(protocols)
    }

    /// Returns true on success, false when activating would exceed
    /// the free-tier 3-active-protocol cap. Callers should surface
    /// the paywall when this returns false on an .active transition.
    /// Was previously a `Void`-returning method with no gate, which
    /// let a free user stockpile paused protocols and resume them
    /// all to bypass the cap (audit Library P0.3).
    @discardableResult
    func updateProtocolStatus(id: UUID, to status: ProtocolStatus) -> Bool {
        guard let index = protocols.firstIndex(where: { $0.id == id }) else { return false }
        if status == .active, protocols[index].status != .active, activationExceedsFreeCap(id: id) {
            return false
        }
        let previous = protocols[index].status
        protocols[index].status = status
        protocols[index].recordStatusChange(from: previous)
        if status == .active, previous != .active {
            CycleCompletionService.shared.restartGraceWindow(for: protocols[index])
            // Regenerate rather than append: pausing dropped today's
            // upcoming doses, and a dose already logged today would
            // stop `appendTodayEntries` from bringing them back.
            regenerateTodayEntriesPreservingLogs(for: protocols[index])
            removeUnloggedEntriesInLastPause(for: protocols[index])
        } else if status == .active {
            appendTodayEntries(for: protocols[index])
        } else {
            removeUpcomingUnloggedEntries(for: id)
        }
        save()
        rescheduleNotificationsIfEnabled()
        reconcileDoseLiveActivities()
        return true
    }

    /// Extends the cycle length of an active protocol by `weeks`. Used
    /// by the cycle-completion prompt's "Extend" action so the
    /// existing cycle's `startDate` stays put — the user just gets a
    /// longer cycle window. The completion prompt will re-fire when
    /// the extended window also ends.
    func extendProtocol(id: UUID, byWeeks weeks: Int) {
        guard let index = protocols.firstIndex(where: { $0.id == id }) else { return }
        protocols[index].cycleLengthWeeks = max(1, protocols[index].cycleLengthWeeks + weeks)
        save()
        rescheduleNotificationsIfEnabled()
        reconcileDoseLiveActivities()
    }

    /// Starts a fresh cycle for an existing protocol — same compounds,
    /// same schedule, `startDate` reset to today, status flipped back
    /// to `.active`. Used by the cycle-completion prompt's "Start new
    /// cycle" action. CycleCompletionService keys on `startDate`, so the
    /// new cycle's end prompts afresh. Returns false, changing nothing, when
    /// re-activating an inactive protocol would exceed the free-tier cap
    /// — callers surface the paywall, as with `updateProtocolStatus`.
    @discardableResult
    func restartProtocol(id: UUID) -> Bool {
        guard let index = protocols.firstIndex(where: { $0.id == id }),
              protocols[index].status == .active || !activationExceedsFreeCap(id: id)
        else { return false }
        let start = Calendar.current.startOfDay(for: Date())
        // Every-N-days cadences count from the new start, so doses
        // really do start again today.
        let previous = protocols[index]
        protocols[index] = previous.with(
            schedule: previous.schedule.anchoringInterval(at: start),
            peptideSchedules: previous.peptideSchedules.mapValues { $0.anchoringInterval(at: start) }
        )
        protocols[index].startDate = start
        protocols[index].status = .active
        // A fresh cycle starts after any earlier pause, so the old
        // record can't excuse a day of it.
        protocols[index].pausedIntervals = []
        protocols[index].pausedSince = nil
        // Completing earlier today kept the logged doses, so appending
        // would see "already has today" and skip the rest of the day.
        regenerateTodayEntriesPreservingLogs(for: protocols[index])
        save()
        rescheduleNotificationsIfEnabled()
        reconcileDoseLiveActivities()
        return true
    }

    /// Drops today's doses for a protocol that stopped running before
    /// their time, so they don't linger as missed marks or count as due.
    /// Past-due ones stay: those were genuinely due before it stopped.
    private func removeUpcomingUnloggedEntries(for protocolId: UUID, now: Date = Date()) {
        let calendar = Calendar.current
        let isUpcoming: (ProtocolEntry) -> Bool = { entry in
            entry.protocolId == protocolId && !entry.isLogged
                && entry.date > now && calendar.isDate(entry.date, inSameDayAs: now)
        }
        pendingEntryDeletions.formUnion(entries.filter(isUpcoming).map(\.id))
        entries.removeAll(where: isUpcoming)
    }

    /// Regenerating on resume brings back today's slots that fell while the
    /// protocol sat paused; nothing was due then, so they'd read as missed.
    private func removeUnloggedEntriesInLastPause(for proto: PeptideProtocol) {
        guard let pause = proto.pausedIntervals.last else { return }
        let calendar = Calendar.current
        let fellInPause: (ProtocolEntry) -> Bool = { entry in
            entry.protocolId == proto.id && !entry.isLogged
                && calendar.isDateInToday(entry.date) && pause.contains(entry.date)
        }
        pendingEntryDeletions.formUnion(entries.filter(fellInPause).map(\.id))
        entries.removeAll(where: fellInPause)
    }

    /// A start moved later leaves pending doses generated under the old
    /// one; they were never due and would read as missed.
    private func removeUnloggedEntries(for protocolId: UUID, before start: Date) {
        let firstDay = Calendar.current.startOfDay(for: start)
        let isStale: (ProtocolEntry) -> Bool = { entry in
            entry.protocolId == protocolId && !entry.isLogged && entry.date < firstDay
        }
        pendingEntryDeletions.formUnion(entries.filter(isStale).map(\.id))
        entries.removeAll(where: isStale)
    }

    private func activationExceedsFreeCap(id: UUID) -> Bool {
        let currentActive = protocols.filter {
            $0.status == .active && $0.id != id
        }.count
        guard StoreService.shared.requiresPro(activeProtocolCount: currentActive) else { return false }
        AppLog.storeKit.warning(
            "Protocol activation blocked — would exceed free-tier cap (\(currentActive, privacy: .public) already active)"
        )
        return true
    }

    /// Sweep called from `handleAppActivation` so cycles past the
    /// dismiss-or-grace threshold flip to `.completed` without user
    /// interaction. Logged at error level so the auto-completion is
    /// auditable in Console.app.
    func performCycleAutoCompletion() {
        let due = CycleCompletionService.shared.protocolsDueForAutoCompletion(in: protocols)
        guard !due.isEmpty else { return }
        for proto in due {
            AppLog.persistence.error(
                "Auto-completing protocol \(proto.id.uuidString, privacy: .public) — cycle ended"
            )
            if let index = protocols.firstIndex(where: { $0.id == proto.id }) {
                protocols[index].status = .completed
            }
            CycleCompletionService.shared.markAutoCompleted(proto)
        }
        save()
        rescheduleNotificationsIfEnabled()
    }

    // MARK: - Entries

    var todayEntries: [ProtocolEntry] {
        bumpVersionIfDayChanged()
        if let cached = _todayEntries, cached.version == cacheVersion { return cached.value }
        let calendar = Calendar.current
        let activeIds = Set(activeProtocols.map(\.id))
        let result = entries
            .filter { calendar.isDateInToday($0.date) && activeIds.contains($0.protocolId) }
            .sorted { $0.date < $1.date }
        _todayEntries = (cacheVersion, result)
        return result
    }

    func toggleEntry(_ entryId: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == entryId }) else { return }
        let becoming = !entries[index].completed
        entries[index].completed.toggle()
        if !becoming { entries[index].actualTime = nil }
        save()
        if becoming {
            doseWasTaken(entries[index])
        } else {
            reconcileDoseLiveActivities()
            rescheduleNotificationsIfEnabled()
        }
    }

    /// A dose just became taken. One reminder and one lock-screen
    /// activity cover every peptide a protocol doses at that minute, so
    /// only once the whole slot is logged does the activity show its
    /// "Logged" badge before auto-dismiss, and are the reminder's
    /// snoozes, its copy in Notification Center and a reminder still to
    /// come today withdrawn.
    private func doseWasTaken(_ entry: ProtocolEntry) {
        let slotLogged = entries
            .filter {
                $0.protocolId == entry.protocolId
                    && Calendar.current.isDate($0.date, equalTo: entry.date, toGranularity: .minute)
            }
            .allSatisfy(\.completed)
        guard slotLogged else { return }
        DoseLiveActivityService.shared.markCompleted(entry.id)
        Task { await NotificationService.shared.clearReminders(for: entry) }
        rescheduleNotificationsIfEnabled()
    }

    /// `doseSlotKey`s of today's dose slots whose every entry is taken,
    /// so the dose scheduler skips their reminder for today.
    var loggedDoseSlots: Set<String> {
        let calendar = Calendar.current
        let bySlot = Dictionary(grouping: todayEntries) {
            NotificationService.doseSlotKey(protocolID: $0.protocolId, date: $0.date, calendar: calendar)
        }
        return Set(bySlot.filter { $0.value.allSatisfy(\.completed) }.keys)
    }

    /// Starts and ends lock-screen dose activities for active protocols
    /// only — the same set `todayEntries` shows — so a paused or
    /// completed protocol's dose never raises a "Time for X" activity.
    @discardableResult
    func reconcileDoseLiveActivities() -> [Task<Void, Never>] {
        let activeIds = Set(activeProtocols.map(\.id))
        return DoseLiveActivityService.shared.reconcile(
            entries: entries.filter { activeIds.contains($0.protocolId) }
        )
    }

    /// Idempotent completion setters for externally delivered commands
    /// (WatchConnectivity, widget intents). WCSession can deliver the same
    /// action twice — the Watch's `sendOrQueue` falls back to
    /// `transferUserInfo` when `sendMessage`'s error handler fires, which
    /// can happen after the phone already processed the message — so these
    /// only mutate when the entry is actually in the opposite state. A
    /// blind toggle would flip an already-completed dose back to
    /// incomplete on the duplicate delivery. Completion records when the
    /// dose was taken; undoing it clears that time.
    func markEntryComplete(_ entryId: UUID, at takenAt: Date) {
        guard let index = entries.firstIndex(where: { $0.id == entryId }),
              !entries[index].completed else { return }
        entries[index].actualTime = takenAt
        toggleEntry(entryId)
    }

    func markEntryIncomplete(_ entryId: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == entryId }),
              entries[index].completed else { return }
        toggleEntry(entryId)
    }

    func logDose(entryId: UUID, actualDose: String?, actualTime: Date?, injectionSite: String?, notes: String) {
        guard let index = entries.firstIndex(where: { $0.id == entryId }) else { return }
        let existing = entries[index]
        let wasCompleted = existing.completed
        entries[index] = ProtocolEntry(
            id: existing.id,
            protocolId: existing.protocolId,
            peptide: existing.peptide,
            date: existing.date,
            dose: existing.dose,
            notes: notes,
            completed: true,
            actualDose: actualDose?.nilIfEmpty,
            actualTime: actualTime,
            injectionSite: injectionSite
        )
        save()
        // The view that logged the dose plays its own haptic.
        if !wasCompleted { doseWasTaken(entries[index]) }
    }

    /// Removes a previously-logged dose — flips `completed` back to false
    /// AND clears the `actual*` capture fields so a future re-log starts
    /// from a clean slate. `toggleEntry` only flips completion and clears
    /// `actualTime`, which leaves stale `actualDose`/`injectionSite`/`notes`
    /// behind that the next render would have to ignore. Surfaces the
    /// Live Activity reconcile so a lock-screen dose that's now no
    /// longer logged returns to its pre-completion state.
    func unlogDose(entryId: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == entryId }) else { return }
        let existing = entries[index]
        entries[index] = ProtocolEntry(
            id: existing.id,
            protocolId: existing.protocolId,
            peptide: existing.peptide,
            date: existing.date,
            dose: existing.dose,
            notes: "",
            completed: false,
            actualDose: nil,
            actualTime: nil,
            injectionSite: nil
        )
        save()
        Haptics.warning()
        reconcileDoseLiveActivities()
        rescheduleNotificationsIfEnabled()
    }

    func protocolsContaining(peptideId: UUID) -> [PeptideProtocol] {
        protocols.filter { proto in
            proto.peptides.contains { $0.id == peptideId }
        }
    }

    /// `schedule` and `dose` keep a moved peptide's own times, cadence and
    /// dose; the schedule is stored as an override only when it differs
    /// from the destination's default.
    @discardableResult
    func addPeptide(
        _ peptide: Peptide,
        toProtocolId protocolId: UUID,
        schedule: ProtocolSchedule? = nil,
        dose: String = ""
    ) -> Bool {
        guard insertPeptide(peptide, toProtocolId: protocolId, schedule: schedule, dose: dose) else { return false }
        commitPeptideAddition()
        return true
    }

    /// Appends several peptides in one mutation, so the caller gets one
    /// save, one reminder reschedule and one success haptic rather than
    /// one per peptide. Returns how many were actually added.
    @discardableResult
    func addPeptides(_ peptides: [Peptide], toProtocolId protocolId: UUID) -> Int {
        var added = 0
        for peptide in peptides where insertPeptide(peptide, toProtocolId: protocolId, schedule: nil, dose: "") {
            added += 1
        }
        if added > 0 { commitPeptideAddition() }
        return added
    }

    private func commitPeptideAddition() {
        save()
        rescheduleNotificationsIfEnabled()
        reconcileDoseLiveActivities()
        Haptics.success()
    }

    private func insertPeptide(
        _ peptide: Peptide,
        toProtocolId protocolId: UUID,
        schedule: ProtocolSchedule?,
        dose: String
    ) -> Bool {
        guard let index = protocols.firstIndex(where: { $0.id == protocolId }) else { return false }
        if protocols[index].peptides.contains(where: { $0.id == peptide.id }) { return false }

        let existing = protocols[index]
        var overrides = existing.peptideSchedules
        if let schedule, schedule != existing.schedule {
            overrides[peptide.id] = schedule
        }
        var doses = existing.peptideDoses
        if !dose.isEmpty { doses[peptide.id] = dose }
        let updated = existing.with(
            peptides: existing.peptides + [peptide],
            peptideSchedules: overrides,
            peptideDoses: doses
        )
        protocols[index] = updated

        if updated.status == .active {
            let removed = entries.filter { entry in
                entry.protocolId == updated.id &&
                Calendar.current.isDateInToday(entry.date) &&
                entry.peptide.id == peptide.id
            }
            pendingEntryDeletions.formUnion(removed.map(\.id))
            entries.removeAll { entry in
                entry.protocolId == updated.id &&
                Calendar.current.isDateInToday(entry.date) &&
                entry.peptide.id == peptide.id
            }
            entries.append(contentsOf: droppingSlotsLoggedElsewhere(Self.todayEntries(for: peptide, in: updated)))
        }
        return true
    }

    func updateProtocol(
        id: UUID,
        name: String,
        peptides: [Peptide],
        schedule: ProtocolSchedule,
        peptideSchedules: [UUID: ProtocolSchedule] = [:],
        peptideDoses: [UUID: String]? = nil,
        cycleLengthWeeks: Int,
        washoutWeeks: Int = 0,
        startDate: Date? = nil,
        notes: String
    ) {
        guard let index = protocols.firstIndex(where: { $0.id == id }) else { return }

        // Drop overrides for peptides that are no longer in the protocol.
        let remainingIds = Set(peptides.map(\.id))
        let cleanedOverrides = peptideSchedules.filter { remainingIds.contains($0.key) }

        let existing = protocols[index]
        // Nil keeps the stored doses: callers that only reshape the
        // compounds must not wipe what the user entered.
        let cleanedDoses = (peptideDoses ?? existing.peptideDoses).filter { remainingIds.contains($0.key) }
        let updated = PeptideProtocol(
            id: id,
            name: name,
            peptides: peptides,
            schedule: schedule,
            peptideSchedules: cleanedOverrides,
            peptideDoses: cleanedDoses,
            cycleLengthWeeks: cycleLengthWeeks,
            washoutWeeks: washoutWeeks,
            startDate: startDate ?? existing.startDate,
            status: existing.status,
            notes: notes,
            authorName: existing.authorName,
            authorHandle: existing.authorHandle,
            forkedFromStackId: existing.forkedFromStackId,
            createdAt: existing.createdAt,
            pausedIntervals: existing.pausedIntervals,
            pausedSince: existing.pausedSince
        )
        protocols[index] = updated
        if updated.status == .active, updated.cycleEndDay != existing.cycleEndDay {
            CycleCompletionService.shared.restartGraceWindow(for: updated)
        }
        if startDate != nil {
            removeUnloggedEntries(for: id, before: updated.startDate)
        }

        // Regenerate today's entries, preserving any the user already
        // logged — see regenerateTodayEntriesPreservingLogs.
        regenerateTodayEntriesPreservingLogs(for: updated)

        save()
        rescheduleNotificationsIfEnabled()
        reconcileDoseLiveActivities()
    }

    /// Regenerates today's entries for `proto` after a schedule change,
    /// preserving any the user already completed or explicitly logged
    /// earlier today. Shared by `updateProtocol` and `setPeptideSchedule`.
    ///
    /// Without it, regenerating silently erased logged doses (completion,
    /// `actualDose`/`actualTime`, injection site, notes) AND added them to
    /// `pendingEntryDeletions` — so a CloudKit restore couldn't recover
    /// them either (Deep Audit III §1 + §11; `setPeptideSchedule` had the
    /// raw, unguarded version). Only the genuinely-discarded entries are
    /// marked for server-side deletion; the preserved ones are re-inserted
    /// and explicitly removed from the deletion set. A non-active protocol
    /// is left untouched — nothing to regenerate, nothing to delete.
    private func regenerateTodayEntriesPreservingLogs(for proto: PeptideProtocol) {
        guard proto.status == .active else { return }
        let id = proto.id
        let isToday: (ProtocolEntry) -> Bool = { entry in
            entry.protocolId == id && Calendar.current.isDateInToday(entry.date)
        }
        let toRemove = entries.filter(isToday)
        let completedToday = toRemove.filter(\.isLogged)
        let preservedIds = Set(completedToday.map(\.id))
        pendingEntryDeletions.formUnion(toRemove.filter { !preservedIds.contains($0.id) }.map(\.id))
        // A preserved entry is being kept in `entries`; it must never be
        // server-deleted, even if a prior pass queued its id.
        pendingEntryDeletions.subtract(preservedIds)
        entries.removeAll(where: isToday)

        // Append the regenerated schedule, then re-insert the user-logged
        // entries. When the new schedule already covers the same
        // (peptide, minute) slot, the user's logged entry wins.
        var merged = droppingSlotsLoggedElsewhere(Self.generateTodayEntries(for: proto))
        for logged in completedToday {
            if let dupeIdx = merged.firstIndex(where: {
                $0.peptide.id == logged.peptide.id
                    && Calendar.current.isDate($0.date, equalTo: logged.date, toGranularity: .minute)
            }) {
                merged[dupeIdx] = logged
            } else {
                merged.append(logged)
            }
        }
        entries.append(contentsOf: merged)
    }

    /// Sets a peptide's dose and schedule override. Pass a `nil` schedule to remove the
    /// override (peptide reverts to the protocol's default schedule) and an empty dose to
    /// clear it. Regenerates today's entries and notifications.
    func setPeptideSchedule(protocolId: UUID, peptideId: UUID, schedule: ProtocolSchedule?, dose: String) {
        guard let index = protocols.firstIndex(where: { $0.id == protocolId }) else { return }

        let existing = protocols[index]
        var overrides = existing.peptideSchedules
        if let schedule {
            overrides[peptideId] = schedule
        } else {
            overrides.removeValue(forKey: peptideId)
        }
        var doses = existing.peptideDoses
        let trimmedDose = dose.trimmingCharacters(in: .whitespacesAndNewlines)
        doses[peptideId] = trimmedDose.isEmpty ? nil : trimmedDose

        let updated = existing.with(peptideSchedules: overrides, peptideDoses: doses)
        protocols[index] = updated

        // Regenerate today's entries for this protocol so the change
        // takes effect immediately — preserving any the user already
        // logged (this path previously erased them, including from
        // CloudKit; Deep Audit III §1 + §11).
        regenerateTodayEntriesPreservingLogs(for: updated)

        save()
        rescheduleNotificationsIfEnabled()
        reconcileDoseLiveActivities()
    }

    func entriesFor(protocolId: UUID, days: Int = 14) -> [ProtocolEntry] {
        let calendar = Calendar.current
        let cutoff = calendar.startOfDay(
            for: calendar.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        )
        return entries
            .filter { $0.protocolId == protocolId && $0.date >= cutoff }
            .sorted { $0.date > $1.date }
    }

    // MARK: - Computed Stats

    var currentStreak: Int {
        bumpVersionIfDayChanged()
        if let cached = _currentStreak, cached.version == cacheVersion { return cached.value }
        let streak = StreakEngine.currentStreak(
            entriesByDay: activeEntriesByDay,
            frozenDayKeys: profile.streakFreezeDays,
            pausedDayKeys: pausedDayKeys,
            isDoseDay: StreakEngine.doseDays(protocols: protocols)
        )
        _currentStreak = (cacheVersion, streak)
        return streak
    }

    /// Days with a taken dose. Dose achievements count these; Profile's
    /// "Days logged" reads `daysLogged`, which counts any log.
    var doseDaysLogged: Int {
        if let cached = _doseDaysLogged, cached.version == cacheVersion { return cached.value }
        let result = entriesByDay.values.filter { dayEntries in
            dayEntries.contains(where: \.completed)
        }.count
        _doseDaysLogged = (cacheVersion, result)
        return result
    }

    /// Days with anything logged: a taken dose, a meal, a weigh-in, a
    /// habit tick, a finished workout, water or a finished fast (counted
    /// on the day it ended, when it was logged). Profile used to count dose days
    /// only, so someone who trains and logs food read 0. Reads the
    /// workout history (a SwiftData fetch on a cache miss), so views
    /// read it in a task, not in `body`.
    var daysLogged: Int {
        let doses = entries.filter(\.completed).map(\.date)
        let meals = profile.mealHistory.map(\.date)
        let weights = profile.weightHistory.map(\.date)
        let habits = profile.habitEntries.filter { $0.value > 0 }.map(\.date)
        let workouts = finishedWorkoutHistory().map(\.startedAt)
        let checkIns = profile.outcomeHistory.map(\.date)
        let water = profile.dailyConsumption.values.filter { $0.waterOz > 0 }.map(\.date)
        let fasts = FastingStore.shared.sessions.compactMap(\.endedAt)
        let supplementDays = profile.supplements.flatMap(\.takenDays)
        return LoggedDaysEngine.count(
            doses + meals + weights + habits + workouts + checkIns + water + fasts,
            dayKeys: supplementDays
        )
    }

    var totalDoses: Int {
        entries.filter(\.completed).count
    }

    var bestStreak: Int {
        if let cached = _bestStreak, cached.version == cacheVersion { return cached.value }
        let best = StreakEngine.bestStreak(
            entriesByDay: activeEntriesByDay,
            frozenDayKeys: profile.streakFreezeDays,
            pausedDayKeys: pausedDayKeys,
            isDoseDay: StreakEngine.doseDays(protocols: protocols)
        )
        _bestStreak = (cacheVersion, best)
        return best
    }

    /// Adherence (0…1) limited to a single protocol's entries. Used
    /// by the per-protocol share card so the "75%" figure on a
    /// shareable artifact reflects that protocol, not every stack.
    ///
    /// Same definition as the protocol screen (`PeptideProtocol.adherence`),
    /// over the whole run since the protocol's start.
    func adherence(forProtocol id: UUID) -> Double {
        guard let proto = protocols.first(where: { $0.id == id }) else { return 0 }
        let calendar = Calendar.current
        let daysSinceStart = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: proto.startDate),
            to: calendar.startOfDay(for: Date())
        ).day ?? 0
        return proto.adherence(entries: entries, days: max(1, daysSinceStart + 1)) ?? 0
    }

    // MARK: - Next Dose

    var nextDose: ProtocolEntry? {
        bumpVersionIfDayChanged()
        if let cached = _nextDose, cached.version == cacheVersion { return cached.value }
        let now = Date()
        let today = todayEntries
        let result = today.first { !$0.completed && $0.date > now }
            ?? today.first { !$0.completed }
        _nextDose = (cacheVersion, result)
        return result
    }

    // MARK: - Stack-derived caches
    //
    // HomeView reads `stackPeptides` / `stackWarnings` / `stackRecommendations`
    // / `stackCompleteness` / `cycleTransitions` on every render. Each of
    // those engines scans the full peptide database and / or the protocol
    // list — combined ~60–80ms with a populated stack. Caching them keyed
    // by `cacheVersion` makes the second-and-onward render free.

    /// Distinct peptides across all active protocols, dedup-stable on first
    /// appearance.
    var stackPeptides: [Peptide] {
        if let cached = _stackPeptides, cached.version == cacheVersion { return cached.value }
        var seen = Set<UUID>()
        let result = activeProtocols.flatMap(\.peptides).filter { seen.insert($0.id).inserted }
        _stackPeptides = (cacheVersion, result)
        return result
    }

    var stackWarnings: [ProtocolRecommendationEngine.Warning] {
        if let cached = _stackWarnings, cached.version == cacheVersion { return cached.value }
        let result = ProtocolRecommendationEngine.warnings(
            for: stackPeptides,
            activeProtocols: activeProtocols
        )
        _stackWarnings = (cacheVersion, result)
        return result
    }

    var stackRecommendations: [ProtocolRecommendationEngine.Recommendation] {
        if let cached = _stackRecommendations, cached.version == cacheVersion { return cached.value }
        let context = ProtocolRecommendationEngine.RecommendationContext(
            currentPeptides: stackPeptides,
            database: peptideDatabase,
            goals: profile.goals,
            activeProtocols: activeProtocols,
            entries: entries
        )
        let result = ProtocolRecommendationEngine.recommendations(context: context)
        _stackRecommendations = (cacheVersion, result)
        return result
    }

    /// Smart Planner nudges, cached like the other engines so the
    /// Protocols tab doesn't re-filter every entry on each render.
    var smartCycleSuggestions: [SmartCyclePlanner.Suggestion] {
        if let cached = _smartCycleSuggestions, cached.version == cacheVersion { return cached.value }
        let result = SmartCyclePlanner.suggestions(protocols: protocols, entries: entries)
        _smartCycleSuggestions = (cacheVersion, result)
        return result
    }

    var stackCompleteness: ProtocolRecommendationEngine.ProtocolCompleteness? {
        if let cached = _stackCompleteness, cached.version == cacheVersion { return cached.value }
        let result = ProtocolRecommendationEngine.stackCompleteness(
            for: stackPeptides,
            goals: profile.goals,
            from: peptideDatabase
        )
        _stackCompleteness = (cacheVersion, result)
        return result
    }

    var cycleTransitions: [ProtocolRecommendationEngine.CycleTransition] {
        if let cached = _cycleTransitions, cached.version == cacheVersion { return cached.value }
        let result = ProtocolRecommendationEngine.cycleTransitions(for: activeProtocols)
        _cycleTransitions = (cacheVersion, result)
        return result
    }

    /// The most actionable insight category, which the weekly summary
    /// sends as a stable code instead of free text.
    var topInsightCategory: InsightEngine.InsightType? {
        if let cached = _topInsightCategory, cached.version == cacheVersion { return cached.value }
        let result = InsightEngine.topCategory(of: InsightEngine.generateInsights(
            from: entries,
            protocols: protocols,
            frozenDayKeys: profile.streakFreezeDays,
            pausedDayKeys: pausedDayKeys
        ))
        _topInsightCategory = (cacheVersion, result)
        return result
    }

    // MARK: - Profile

    /// Sets or clears the goal date, stamped so a sync keeps the newer
    /// choice rather than reviving a cleared date from another device.
    func setGoalDate(_ date: Date?) {
        profile.goalDate = date
        profile.goalDateUpdatedAt = Date()
        save()
    }

    /// Saves the training period and points the goal date at its last
    /// day, so Today's countdown and "Day X of N" agree.
    func setProgram(_ plan: ProgramPlan) {
        if let saved = profile.program, saved.isSame(as: plan) { return }
        profile.program = plan
        setGoalDate(ProgramDayEngine.lastDay(of: plan, calendar: .current))
    }

    /// The work hours, or a starter week to edit before the first save.
    var workSchedule: WorkSchedule { profile.workSchedule ?? .starter() }

    /// Saves the work hours, dropping single days already past, and
    /// re-plans everything that steps around work: the daily, supplement
    /// and habit reminders, and Today's plan.
    func setWorkSchedule(_ schedule: WorkSchedule) {
        var stamped = schedule.pruned(before: Date(), calendar: .current)
        stamped.updatedAt = Date()
        profile.workSchedule = stamped
        save()
        NotificationCenter.default.post(name: .workScheduleDidChange, object: nil)
        Task {
            await DailyReminderScheduler.reconcile(dataStore: self)
            await rescheduleHabitReminders()
        }
    }

    /// Learns the user's sleep need, morning, and weigh-in, meal and
    /// workout times on workdays and days off from the last four weeks, at
    /// most twice a day unless `force`d. Saves when a finding or how far a
    /// missing one has come changed, and re-plans only for a finding.
    func learnWorkHabits(force: Bool = false, now: Date = Date()) async {
        guard workSchedule.isEnabled, workSchedule.learns else { return }
        if !force, let last = lastWorkLearning, now.timeIntervalSince(last) < 12 * 3600 { return }
        lastWorkLearning = now
        let calendar = Calendar.current
        let since = calendar.date(byAdding: .day, value: -WorkLearningEngine.windowDays, to: calendar.startOfDay(for: now)) ?? now
        let segments = await HealthKitService.shared.sleepSegments(nights: WorkLearningEngine.windowDays)
        let sessions = repo.loadWorkoutSessions(startedBetween: since..<now).filter { !$0.isActive }
        // Gym sessions recorded only in Health (another app, the Watch
        // Workout app) count too; runs and walks don't move the reminder.
        let healthGym = CardioWorkoutEngine.unlogged(
            await HealthKitService.shared.externalWorkouts(days: WorkLearningEngine.windowDays),
            sessions: sessions
        ).filter { CardioWorkoutEngine.canLogExercises($0.activity) }
        // Sick, travel and time-off days say nothing about the usual week.
        let pausedKeys = profile.routinePause?.dayKeys ?? []
        let isUsual = { (date: Date) in !pausedKeys.contains(DayKey.compact(date, calendar: calendar)) }
        let nights = SleepScoreEngine.nights(from: segments, calendar: calendar).filter { isUsual($0.end) }
        let workouts = (sessions.map(\.startedAt) + healthGym.map(\.start)).filter(isUsual)
        asksShiftChange = ShiftChangeEngine.shouldAsk(
            schedule: workSchedule, nights: nights, workouts: workouts, now: now,
            lastAsked: ShiftChangeEngine.lastAsked(), calendar: calendar
        )
        let learned = WorkLearningEngine.learn(
            schedule: workSchedule,
            nights: nights,
            meals: profile.mealHistory.filter { $0.date >= since && isUsual($0.date) }.map { (date: $0.date, category: $0.category) },
            workouts: workouts,
            weighIns: profile.weightHistory.filter { $0.date >= since && isUsual($0.date) }.map(\.date),
            now: now,
            calendar: calendar
        )
        let findingsChanged = !learned.sameFindings(as: workSchedule.learned)
        guard findingsChanged || learned.progress != workSchedule.learned?.progress else { return }
        // Keeps `updatedAt`: a relearn must not win a sync over a hand
        // edit made on another device.
        var updated = workSchedule
        updated.learned = learned
        profile.workSchedule = updated
        save()
        // New counts only show in the settings; reminders stay as planned.
        guard findingsChanged else { return }
        NotificationCenter.default.post(name: .workScheduleDidChange, object: nil)
        await DailyReminderScheduler.reconcile(dataStore: self)
        await rescheduleHabitReminders()
    }

    /// Ticks day 1's waist off without touching the rest of the plan.
    func markProgramWaistLogged() {
        guard var plan = profile.program, !plan.waistLogged else { return }
        plan.waistLoggedDay = plan.startDay
        plan.updatedAt = Date()
        profile.program = plan
        save()
    }

    func updateGoals(_ goals: Set<String>) {
        profile.goals = Array(goals).sorted()
        // A pinned goal that's no longer in the active goal set is meaningless
        // — drop it so the home tab doesn't surface a stale recommendation.
        if let pinned = profile.primaryGoal, !goals.contains(pinned) {
            profile.primaryGoal = nil
        }
        // stackRecommendations / stackCompleteness depend on profile.goals,
        // so bump the cache version explicitly — the protocols/entries didSet
        // bumpers don't fire on a profile-only change.
        cacheVersion &+= 1
        save()
    }

    /// Pin or clear the headline goal. Pass `nil` to remove the pin. The goal
    /// must already exist in `profile.goals` — otherwise the call is ignored
    /// and a warning is logged so a future silent-drop is visible to anyone
    /// scraping Console for the onboarding category.
    func setPrimaryGoal(_ goal: String?) {
        if let goal, !profile.goals.contains(goal) {
            AppLog.onboarding.warning(
                "setPrimaryGoal('\(goal, privacy: .public)') dropped — not in profile.goals. Call updateGoals first."
            )
            return
        }
        profile.primaryGoal = goal
        // Same reason as updateGoals: goal-derived caches are stale until the
        // next protocols/entries mutation without this manual bump.
        cacheVersion &+= 1
        save()
    }

    func updateBodyMetrics(_ metrics: BodyMetrics) {
        profile.bodyMetrics = metrics
        save()
    }

    /// Saves the Profile editor's metrics. That card shows the latest
    /// weigh-in, like Biology and the targets, so a weight the user changes
    /// there is logged as today's weigh-in too; otherwise a recent weigh-in
    /// would keep hiding the new value.
    func saveEditedBodyMetrics(_ metrics: BodyMetrics) {
        let shownKg = currentBodyMetrics.weightKg
        updateBodyMetrics(metrics)
        guard let kg = metrics.weightKg, kg != shownKg else { return }
        logWeight(kg: kg)
    }

    /// Updates the calorie + macro targets surfaced on the Meals tab.
    /// Pass `nil` to clear them and re-show the empty-state CTA.
    func updateNutritionTargets(_ targets: NutritionTargets?) {
        profile.nutritionTargets = targets
        save()
    }

    /// Saves the targets editor's result together with its adaptive
    /// switch, diet phase and Today's checklist goals, so every device
    /// honours them.
    func updateNutritionTargets(
        _ targets: NutritionTargets,
        adaptive: AdaptiveTargetsSetting,
        checklistGoals: DailyChecklistGoals,
        dietPhase: DietPhase?
    ) {
        profile.checklistGoals = checklistGoals
        // Nil leaves the saved phase, and its timestamp, alone, so an
        // untouched editor can't win a sync over another device's change.
        if let dietPhase { profile.dietPhase = dietPhase }
        updateNutritionTargets(targets, adaptive: adaptive)
    }

    /// Saves targets together with the adaptive switch that produced them.
    func updateNutritionTargets(_ targets: NutritionTargets, adaptive: AdaptiveTargetsSetting) {
        profile.adaptiveTargets = adaptive
        updateNutritionTargets(targets)
    }

    /// The adaptive-targets switch: the synced one once any device has
    /// saved it, until then this device's own earlier setting.
    var adaptiveTargetsSetting: AdaptiveTargetsSetting {
        profile.adaptiveTargets ?? AdaptiveTDEESettings.legacySetting
    }

    /// Expenditure estimate from logged intake + weight trend, or the
    /// formula when there isn't enough data yet. Nil only when there's
    /// neither logging history nor complete body stats.
    func expenditureEstimate(asOf now: Date = Date()) -> AdaptiveTDEEEngine.Estimate? {
        AdaptiveTDEEEngine.estimate(
            weights: dedupedWeightHistory,
            intake: Array(profile.dailyConsumption.values),
            formulaTDEE: NutritionMath.formulaTDEE(for: LifestyleDataLogic.currentBodyMetrics(profile, now: now)),
            asOf: now,
            uncountedIntakeDays: UncountedDaysEngine.intakeDayKeys(of: profile),
            uncountedWeighInDays: UncountedDaysEngine.weighInDayKeys(of: profile, calendar: .current)
        )
    }

    /// Whether the user marked `day` "something's missing".
    func isIncompleteDay(_ day: Date) -> Bool {
        UncountedDaysEngine.contains(profile.incompleteDays, day, calendar: .current)
    }

    /// Marks `day` incomplete, or takes the mark back. A marked day stays
    /// in the diary but leaves the expenditure estimate and the weekly
    /// numbers.
    func setIncompleteDay(_ incomplete: Bool, on day: Date) {
        let key = DayKey.compact(day, calendar: .current)
        guard profile.incompleteDays.contains(key) != incomplete else { return }
        if incomplete {
            profile.incompleteDays.insert(key)
        } else {
            profile.incompleteDays.remove(key)
        }
        save()
        refreshAdaptiveTargets()
    }

    /// Moves the saved targets with the adaptive estimate, MacroFactor-style,
    /// but only while they're still the recommendation the user accepted —
    /// hand-entered numbers are never overwritten.
    func refreshAdaptiveTargets(asOf now: Date = Date()) {
        let setting = adaptiveTargetsSetting
        guard
            setting.isEnabled,
            AdaptiveTDEEEngine.mayUpdateAutomatically(setting, now: now),
            let current = profile.nutritionTargets,
            let estimate = expenditureEstimate(asOf: now),
            estimate.source == .adaptive,
            let next = NutritionMath.recommendedTargets(
                for: LifestyleDataLogic.currentBodyMetrics(profile, now: now),
                goalRaw: profile.primaryGoal,
                maintenanceKcal: Double(estimate.kcal),
                phase: profile.dietPhase
            ),
            AdaptiveTDEEEngine.shouldFollow(
                current: current,
                followed: setting.followedTargets,
                next: next,
                declinedCalories: setting.lastAutomaticChange?.declinedCalories
            )
        else { return }
        updateNutritionTargets(next, adaptive: AdaptiveTargetsSetting(
            isEnabled: true,
            followedTargets: next,
            lastAutomaticChange: AdaptiveTargetChange(previous: current, date: now)
        ))
    }

    /// The automatic target update the Meals note reports, while the saved
    /// targets are still the ones it set: once anything else replaced them
    /// (onboarding, or another device's merged edit) the note would name
    /// the wrong number and Undo would overwrite numbers entered since.
    var unacknowledgedAdaptiveTargetChange: AdaptiveTargetChange? {
        let setting = adaptiveTargetsSetting
        guard profile.nutritionTargets == setting.followedTargets else { return nil }
        return setting.unacknowledgedChange
    }

    /// Whether the saved targets move with the expenditure estimate: the
    /// switch is on and they are still the recommendation it follows.
    var targetsFollowEstimate: Bool {
        let setting = adaptiveTargetsSetting
        return setting.isEnabled && profile.nutritionTargets != nil
            && setting.followedTargets == profile.nutritionTargets
    }

    /// Undo on the Meals note for an automatic target update.
    func undoAdaptiveTargetChange() {
        guard unacknowledgedAdaptiveTargetChange != nil,
              let undo = adaptiveTargetsSetting.undoingLastChange()
        else { return }
        updateNutritionTargets(undo.targets, adaptive: undo.setting)
    }

    /// Closes the Meals note for an automatic target update.
    func acknowledgeAdaptiveTargetChange() {
        guard adaptiveTargetsSetting.unacknowledgedChange != nil else { return }
        profile.adaptiveTargets = adaptiveTargetsSetting.acknowledgingLastChange()
        save()
    }

    // MARK: - Lifestyle data
    //
    // Bodyweight, nutrition, water, workouts, and the progress-photo
    // manifest. The mutating business logic lives in
    // `LifestyleDataLogic` so it's unit-testable in isolation; the
    // methods here are thin coordinators that delegate, then `save()`.
    // Read-only accessors (`dedupedWeightHistory`, `consumption(for:)`,
    // `workoutSummary(for:)`) follow the same pattern so every site has
    // one place to find the rule.

    /// Appends a bodyweight entry; dedups to one entry per calendar day.
    func logWeight(kg: Double, date: Date = Date()) {
        LifestyleDataLogic.logWeight(into: &profile, kg: kg, date: date)
        save()
        refreshAdaptiveTargets()
        guard HealthSyncSettings.isEnabled else { return }
        enqueueBodyMassHealthWrite { await HealthKitService.shared.writeBodyMass(kg: kg, date: date) }
    }

    /// Body-mass mirroring is delete-then-save for the day, so two quick
    /// weigh-ins run concurrently would both delete, then both save and
    /// leave two samples. Each write waits for the one before it.
    @ObservationIgnored private var bodyMassHealthWriteTask: Task<Void, Never>?

    private func enqueueBodyMassHealthWrite(_ write: @escaping @Sendable @MainActor () async -> Void) {
        let previous = bodyMassHealthWriteTask
        bodyMassHealthWriteTask = Task {
            await previous?.value
            await write()
        }
    }

    /// Body metrics at the latest weigh-in — what targets are sized from.
    var currentBodyMetrics: BodyMetrics {
        LifestyleDataLogic.currentBodyMetrics(profile)
    }

    /// Weight history with at-most-one entry per calendar day.
    /// See `LifestyleDataLogic.dedupedWeightHistory` for the dedup rule
    /// (most recently logged entry within each day wins).
    var dedupedWeightHistory: [WeightEntry] {
        LifestyleDataLogic.dedupedWeightHistory(profile)
    }

    /// Removes every weigh-in on `date`'s day. Lists show one entry per
    /// day, so a second same-day entry (from another device) must not take
    /// the deleted one's place. Targets follow the weigh-in that is left.
    func deleteWeighIns(onDayOf date: Date, calendar: Calendar = .current) {
        let ids = profile.weightHistory
            .filter { calendar.isDate($0.date, inSameDayAs: date) }
            .map(\.id)
        guard !ids.isEmpty else { return }
        ids.forEach(deleteWeight(id:))
        refreshAdaptiveTargets()
    }

    func deleteWeight(id: UUID) {
        let deleted = profile.weightHistory.first { $0.id == id }
        let wasRecordedImport = repo.isHealthWeightImport(id)
        repo.dismissHealthWeight(id: id)
        LifestyleDataLogic.deleteWeight(from: &profile, id: id)
        save()
        guard let deleted, HealthSyncSettings.isEnabled else { return }
        let day = deleted.date
        if !wasRecordedImport {
            Task { await self.dismissLegacyImports(of: deleted) }
        }
        enqueueBodyMassHealthWrite { await HealthKitService.shared.deleteBodyMass(onDayOf: day) }
    }

    /// Earlier builds imported Health weigh-ins under random ids, so
    /// deleting one can't dismiss its sample by id; dismissing the
    /// matching outside sample keeps the next pass from re-importing it.
    private func dismissLegacyImports(of deleted: WeightEntry) async {
        let external = await HealthKitService.shared.externalWeights(days: HealthSyncEngine.importWindowDays)
        let imports = HealthSyncEngine.legacyImports(of: deleted, in: external)
        repo.dismissHealthWeights(ids: Set(imports.map(\.id)))
    }

    /// Exact-amount water log behind every entry point (quick-adds,
    /// Siri, the Watch, the widget). A negative amount is the Undo
    /// path; the day clamps at zero.
    func logWater(fluidOunces: Double, date: Date = Date()) {
        LifestyleDataLogic.logWater(into: &profile, fluidOunces: fluidOunces, date: date)
        save()
        mirrorWaterToHealth(fluidOunces: fluidOunces, date: date)
    }

    /// An Undo right after a quick-add deletes by querying the day's
    /// samples, so it must wait for the add to land or it finds nothing
    /// and Health keeps the water. Each write waits for the one before it.
    @ObservationIgnored private var waterHealthWriteTask: Task<Void, Never>?

    private func mirrorWaterToHealth(fluidOunces: Double, date: Date) {
        guard HealthSyncSettings.isEnabled else { return }
        let previous = waterHealthWriteTask
        waterHealthWriteTask = Task {
            await previous?.value
            if fluidOunces > 0 {
                await HealthKitService.shared.writeWater(fluidOunces: fluidOunces, date: date)
            } else {
                await HealthKitService.shared.deleteLatestWater(fluidOunces: -fluidOunces, onDayOf: date)
            }
        }
    }

    /// Today's (or any day's) consumption bucket, or an empty stub.
    func consumption(for date: Date = Date()) -> DailyConsumption {
        LifestyleDataLogic.consumption(in: profile, for: date)
    }

    /// Yesterday and when it stops counting toward today's live figures,
    /// while last night's shift is still on; nil otherwise.
    func nutritionCarryOver(now: Date = Date()) -> NutritionDayEngine.CarryOver? {
        NutritionDayEngine.carryOver(at: now, schedule: profile.workSchedule, calendar: .current)
    }

    /// What the live readers (rings, Now card, checklist, post-log
    /// panels) count as eaten today. During a night shift the macros are
    /// yesterday's plus what came after midnight, so they don't reset
    /// mid-shift; water and stored buckets stay per calendar day. The
    /// day score, wins and a closed day's result judge a calendar day
    /// and read `consumption(for:)` instead.
    func liveConsumption(now: Date = Date()) -> DailyConsumption {
        let today = consumption(for: now)
        guard let carry = nutritionCarryOver(now: now) else { return today }
        return NutritionDayEngine.runningTotal(consumption(for: carry.day), plus: today)
    }

    /// `liveConsumption(now:)` when `day` is today, else that day's own.
    func liveConsumption(on day: Date, now: Date = Date()) -> DailyConsumption {
        Calendar.current.isDate(day, inSameDayAs: now) ? liveConsumption(now: now) : consumption(for: day)
    }

    // MARK: - Meal entries

    /// Logs a fully-formed `MealEntry` (with category + source) and
    /// keeps the per-day aggregate in lockstep. Prefer over the
    /// legacy `logMeal(...)` for new code — gives you per-meal
    /// undo, category breakdowns, and a stable identifier you can
    /// hold onto for HealthKit sample mapping.
    ///
    /// When the meal Health toggle is on, fires a background
    /// HealthKit write tagged with the entry's UUID. The HK write is
    /// fire-and-forget — failures log and disappear because they
    /// shouldn't block the in-app log. Undo removes the matching
    /// samples by metadata anchor.
    ///
    /// A meal eaten during a running fast offers to end the fast then.
    func logMealEntry(_ entry: MealEntry) {
        insertMealEntry(entry)
        FastingStore.shared.noteMealsLogged([entry])
    }

    private func insertMealEntry(_ entry: MealEntry) {
        LifestyleDataLogic.logMealEntry(into: &profile, entry: entry)
        save()
        mirrorMealWater([entry])
        if HealthSyncSettings.isNutritionEnabled {
            // Queued, so a delete right after can't run before this lands.
            enqueueMealHealthWrite { await HealthKitService.shared.writeMealEntry(entry) }
        }
    }

    /// Re-logs `category` onto the reminder's own day, at the original
    /// clock times — the meal reminder's "Log my usual" action: the usual
    /// meal when one repeats, else the day before's. Both days come from
    /// when the reminder fired, not when it was tapped: Monday's reminder
    /// tapped on Tuesday fills Monday. A no-op when that meal is already
    /// logged on the reminder's day, so a second tap can't double it.
    /// Returns the copies logged, empty when nothing was.
    @discardableResult
    func repeatMeals(_ category: MealCategory, from reminderDate: Date) -> [MealEntry] {
        guard !mealEntries(for: reminderDate).contains(where: { $0.category == category }),
              let source = mealSourceDay(category, for: reminderDate)
        else { return [] }
        return copyMeals(from: source.day, to: reminderDate, category: category)
    }

    /// The day "Log my usual" copies `category` from onto `day`, and
    /// whether it is the usual meal or only the day before's.
    func mealSourceDay(_ category: MealCategory, for day: Date) -> (day: Date, isUsual: Bool)? {
        UsualMealEngine.sourceDay(
            for: category, on: day, in: profile.mealHistory, schedule: profile.workSchedule, calendar: .current
        )
    }

    /// Logs copies of `sourceDay`'s meals — one `category`, or the whole
    /// day when nil — onto `targetDay` at their original clock times, and
    /// returns the copies so the caller can offer Undo. Not idempotent:
    /// a second call copies again.
    @discardableResult
    func copyMeals(from sourceDay: Date, to targetDay: Date, category: MealCategory? = nil) -> [MealEntry] {
        let copies = LifestyleDataLogic.copiedMeals(
            from: sourceDay,
            to: targetDay,
            category: category,
            in: profile.mealHistory
        )
        guard !copies.isEmpty else { return [] }
        for copy in copies {
            LifestyleDataLogic.logMealEntry(into: &profile, entry: copy)
        }
        save()
        mirrorMealWater(copies)
        if HealthSyncSettings.isNutritionEnabled {
            enqueueMealHealthWrite {
                for copy in copies { await HealthKitService.shared.writeMealEntry(copy) }
            }
        }
        FastingStore.shared.noteMealsLogged(copies)
        return copies
    }

    /// Stable IDs make retry and interrupted completion idempotent.
    /// Health writes start only after the local profile commit succeeds.
    @ObservationIgnored private var mealHealthWriteTask: Task<Void, Never>?

    func commitScannedMeals(_ meals: [MealEntry], undo: Bool = false) throws {
        var candidate = profile
        var changed: [MealEntry] = []
        for meal in meals {
            if undo {
                guard candidate.mealHistory.contains(where: { $0.id == meal.id }) else { continue }
                LifestyleDataLogic.unlogMealEntry(from: &candidate, id: meal.id)
                MealPhotoStore.shared.remove(entryID: meal.id)
            } else {
                guard !candidate.mealHistory.contains(where: { $0.id == meal.id }) else { continue }
                LifestyleDataLogic.logMealEntry(into: &candidate, entry: meal)
            }
            changed.append(meal)
        }
        if !isEphemeral {
            try repo.saveMealProfileDurably(candidate, since: persistedProfile)
            persistedProfile = candidate
        }
        profile = candidate
        // Keep the established projection/achievement save path. It may save
        // other pending changes; the meals above already have durable storage.
        save()
        mirrorMealWater(changed, removing: undo)
        if !undo { FastingStore.shared.noteMealsLogged(changed) }
        if HealthSyncSettings.isNutritionEnabled && !isEphemeral {
            let previous = mealHealthWriteTask
            mealHealthWriteTask = Task {
                await previous?.value
                for meal in changed {
                    if undo { await HealthKitService.shared.deleteSamples(forEntryID: meal.id) }
                    else { await HealthKitService.shared.writeMealEntry(meal) }
                }
            }
        }
    }

    /// Updates a previously logged meal entry — category, macros, or
    /// date — keeping the per-day aggregate in lockstep. The previous
    /// implementation replaced the array element only, so editing
    /// calories 500 → 800 left the macro ring 300 kcal low, and moving
    /// an entry's date left both days' totals wrong (the invariant
    /// `LifestyleDataLogic.logMealEntry` documents). Now routed through
    /// `applyMealEntryEdit`, which reverses the old contribution and
    /// applies the new one. The Apple Health mirror is refreshed the
    /// same way the delete path already does: old samples removed by
    /// external UUID, new values written. No-op when the id isn't in
    /// history.
    func updateMealEntry(_ updated: MealEntry) {
        guard let previous = profile.mealHistory.first(where: { $0.id == updated.id }) else { return }
        LifestyleDataLogic.applyMealEntryEdit(into: &profile, updated: updated)
        save()
        mirrorMealWater([previous], removing: true)
        mirrorMealWater(profile.mealHistory.filter { $0.id == updated.id })
        if HealthSyncSettings.isNutritionEnabled {
            enqueueMealHealthWrite {
                await HealthKitService.shared.deleteSamples(forEntryID: updated.id)
                await HealthKitService.shared.writeMealEntry(updated)
            }
        }
    }

    /// A meal the diary deleted, with the prep box it was eaten from, so
    /// the delete's Undo can put both back.
    struct DeletedMeal {
        let entry: MealEntry
        let prepBox: PrepBoxBatch?
    }

    /// Removes a meal entry by id and rolls back its contribution to
    /// the day's aggregate. Used by every review screen's Undo button
    /// once it switches to the new logging path. Returns what was
    /// removed, nil when the id wasn't logged.
    @discardableResult
    func unlogMealEntry(id: UUID) -> DeletedMeal? {
        let removed = profile.mealHistory.filter { $0.id == id }
        let prepBox = WeeklyPrepStore.shared.eatenBoxes[id]
        LifestyleDataLogic.unlogMealEntry(from: &profile, id: id)
        save()
        mirrorMealWater(removed, removing: true)
        TableMomentStore.shared.removeDish(id: id)
        MealPhotoStore.shared.remove(entryID: id)
        WeeklyPrepStore.shared.returnBox(forMeal: id)
        if HealthSyncSettings.isNutritionEnabled {
            // Queued behind pending writes, so an Undo right after a copy
            // can't delete before the copy's samples exist.
            enqueueMealHealthWrite { await HealthKitService.shared.deleteSamples(forEntryID: id) }
        }
        return removed.first.map { DeletedMeal(entry: $0, prepBox: prepBox) }
    }

    /// Undoes `unlogMealEntry`: logs the same entry again, under its own
    /// id, and takes its prep box back out of the fridge. A table
    /// cut-out the delete dropped stays gone; the meal itself is whole.
    func restoreMeal(_ deleted: DeletedMeal) {
        guard !profile.mealHistory.contains(where: { $0.id == deleted.entry.id }) else { return }
        // Putting back a deleted meal isn't eating it again.
        insertMealEntry(deleted.entry)
        MealPhotoStore.shared.restore(entryID: deleted.entry.id)
        if let box = deleted.prepBox {
            WeeklyPrepStore.shared.eatOne(box.id, loggedAs: deleted.entry.id)
        }
    }

    /// Mirrors the water a drink entry carries to Health, the same way
    /// a quick-add does; `removing` takes it back on delete and Undo.
    private func mirrorMealWater(_ entries: [MealEntry], removing: Bool = false) {
        for entry in entries {
            guard let ml = entry.waterMillilitres, ml.isFinite, ml > 0 else { continue }
            let ounces = LifestyleDataLogic.fluidOunces(millilitres: ml)
            mirrorWaterToHealth(fluidOunces: removing ? -ounces : ounces, date: entry.date)
        }
    }

    /// A meal deleted or edited on another device, or by a restore,
    /// reaches this one only as a replaced diary, so what this device
    /// keeps beside it follows here: the Apple Health samples it wrote
    /// (an edit is rewritten only where samples were found, so nothing is
    /// mirrored that this device didn't mirror before), and a prep box
    /// eaten as it. Table cut-outs are left alone: deleting a file isn't
    /// worth risking on a reload. A Health delete that fails (device
    /// locked) isn't retried; the samples then linger.
    private func reconcileMealsChangedElsewhere(from previous: [MealEntry], to current: [MealEntry]) {
        let changes = LifestyleDataLogic.mealChanges(from: previous, to: current)
        for id in changes.removed {
            WeeklyPrepStore.shared.returnBox(forMeal: id)
        }
        guard HealthSyncSettings.isNutritionEnabled,
              !changes.removed.isEmpty || !changes.edited.isEmpty
        else { return }
        let removed = changes.removed
        let edited = changes.edited
        enqueueMealHealthWrite {
            for id in removed {
                await HealthKitService.shared.deleteSamples(forEntryID: id)
            }
            for entry in edited {
                let deleted = await HealthKitService.shared.deleteSamples(forEntryID: entry.id)
                if deleted > 0 {
                    await HealthKitService.shared.writeMealEntry(entry)
                }
            }
        }
    }

    private func enqueueMealHealthWrite(_ work: @escaping @MainActor @Sendable () async -> Void) {
        let previous = mealHealthWriteTask
        mealHealthWriteTask = Task {
            await previous?.value
            await work()
        }
    }

    /// Flips the Apple Health write toggle. When turning ON, requests
    /// HK write permission first — if that fails (sim, every type
    /// denied, no HealthKit on iPad), the toggle stays off and we
    /// surface the failure via the returned Bool so the caller can
    /// point the user to Settings. A later revocation in Settings is
    /// picked up on the next foreground (`turnOffDeniedHealthWrites`).
    @discardableResult
    func setHealthKitNutritionEnabled(_ enabled: Bool) async -> Bool {
        if enabled {
            let granted = await HealthKitService.shared.requestNutritionWriteAuthorization()
            guard granted else {
                UserDefaults.standard.set(false, forKey: HealthSyncSettings.nutritionEnabledKey)
                return false
            }
        }
        UserDefaults.standard.set(enabled, forKey: HealthSyncSettings.nutritionEnabledKey)
        return true
    }

    /// Turns "Sync workouts, weight and water" on or off. Like the meal
    /// toggle, it only stays on while some write type is allowed.
    @discardableResult
    func setHealthActivitySyncEnabled(_ enabled: Bool) async -> Bool {
        if enabled {
            guard await HealthKitService.shared.requestActivitySyncAuthorization() else {
                UserDefaults.standard.set(false, forKey: HealthSyncSettings.enabledKey)
                return false
            }
        }
        UserDefaults.standard.set(enabled, forKey: HealthSyncSettings.enabledKey)
        if enabled { await importHealthWeights() }
        return true
    }

    /// Takes in weigh-ins from a smart scale or another app for days
    /// Atlas has no weight, so the trend and checklist see them too.
    /// They're kept on this device only — never synced to iCloud.
    func importHealthWeights() async {
        guard HealthSyncSettings.isEnabled else { return }
        let external = await HealthKitService.shared.externalWeights(days: HealthSyncEngine.importWindowDays)
        let additions = HealthSyncEngine.weightsToImport(
            external,
            existing: profile.weightHistory,
            dismissed: repo.dismissedHealthWeightIDs
        )
        guard !additions.isEmpty, repo.recordHealthWeightImports(additions) else { return }
        profile.weightHistory = (profile.weightHistory + additions).sorted { $0.date < $1.date }
        save()
        refreshAdaptiveTargets()
    }

    /// Individual meal entries logged on a specific day, newest first.
    /// Populates the meal-history list views.
    func mealEntries(for date: Date = Date()) -> [MealEntry] {
        LifestyleDataLogic.mealEntries(in: profile, for: date)
    }

    /// Active meal-logging streak in calendar days. Today is treated
    /// as a grace day — the streak doesn't reset just because the
    /// user hasn't logged yet this morning.
    var mealLoggingStreak: Int {
        mealStreaks.current
    }

    /// All-time best meal-logging streak. Surfaced on the Lifestyle
    /// tab when the user is below their personal record.
    var bestMealLoggingStreak: Int {
        mealStreaks.best
    }

    private struct MealStreakCache {
        let history: [MealEntry]
        let freezeDays: Set<String>
        let pausedDays: Set<String>
        let day: Date
        let current: Int
        let best: Int
    }

    @ObservationIgnored private var mealStreakCache: MealStreakCache?

    /// Both streaks walk the whole meal history, and the Meals screen
    /// re-reads them on every profile change — each water tap included.
    /// Reused until the history, the freezes or the day change; an
    /// untouched array compares equal by identity, so the check is cheap.
    private var mealStreaks: (current: Int, best: Int) {
        let day = Calendar.current.startOfDay(for: Date())
        if let cached = mealStreakCache, cached.day == day,
           cached.history == profile.mealHistory, cached.freezeDays == profile.streakFreezeDays,
           cached.pausedDays == pausedDayKeys {
            return (cached.current, cached.best)
        }
        let current = LifestyleDataLogic.mealLoggingStreak(in: profile)
        let best = LifestyleDataLogic.bestMealLoggingStreak(in: profile)
        mealStreakCache = MealStreakCache(history: profile.mealHistory, freezeDays: profile.streakFreezeDays,
                                          pausedDays: pausedDayKeys, day: day, current: current, best: best)
        return (current, best)
    }

    // MARK: - Outcome check-ins

    /// Logs (or replaces) a daily wellness check-in. One per day.
    func logOutcome(_ entry: OutcomeEntry) {
        LifestyleDataLogic.logOutcome(into: &profile, entry: entry)
        save()
    }

    /// Sets the day's check-in mood from the Biology journal, so the
    /// check-in stays the one record of how the user felt. Returns false,
    /// saving nothing, when the day has no check-in to update.
    @discardableResult
    func logMood(_ mood: Int, on date: Date = Date()) -> Bool {
        guard let entry = LifestyleDataLogic.outcome(settingMood: mood, on: date, in: profile) else { return false }
        logOutcome(entry)
        return true
    }

    /// Today's check-in if the user has filled one in already, else
    /// nil — drives the prompt-vs-summary state of the daily card.
    func outcome(for date: Date = Date()) -> OutcomeEntry? {
        LifestyleDataLogic.outcome(in: profile, for: date)
    }

    /// Last `days` days of check-ins, oldest first. Feeds the
    /// sparkline and the correlation engine.
    func recentOutcomes(days: Int = 30) -> [OutcomeEntry] {
        LifestyleDataLogic.recentOutcomes(in: profile, days: days)
    }

    // MARK: - Lab values

    /// Saves a new lab entry or replaces an existing one matched
    /// by id. The list keeps a newest-first sort order so list
    /// views read without an extra sort pass.
    func saveLabValue(_ value: LabValue) {
        let isNew = !profile.labHistory.contains { $0.id == value.id }
        LabDataLogic.saveLabValue(into: &profile, value: value)
        if isNew { lastCreatedLabID = value.id }
        save()
        Task { await LabRetestReminderScheduler.reconcile(dataStore: self) }
    }

    /// The lab entry most recently created here, as it now stands in
    /// the profile. A new entry starts from its draw date and lab; an
    /// edit to an older result never becomes that starting point, so
    /// fixing a 2023 typo can't file today's value under 2023. Read
    /// from `labHistory` so a reset, restore or sync that removes the
    /// entry also stops it carrying over.
    var lastCreatedLabValue: LabValue? {
        guard let id = lastCreatedLabID else { return nil }
        return profile.labHistory.first { $0.id == id }
    }

    private var lastCreatedLabID: UUID?

    /// Removes a lab entry by id. Idempotent — calling twice on
    /// the same id is a no-op the second time.
    func deleteLabValue(id: UUID) {
        if let orphanedReport = LabDataLogic.deleteLabValue(from: &profile, id: id) {
            LabReportStorage.delete(orphanedReport)
        }
        save()
        Task { await LabRetestReminderScheduler.reconcile(dataStore: self) }
    }

    /// All entries for one panel, oldest-first. Used by the per-
    /// panel chart view.
    func labEntries(for panel: LabPanel) -> [LabValue] {
        LabDataLogic.entries(in: profile, for: panel)
    }

    /// Most-recent value + trend direction for every panel the
    /// user has logged. Drives the headline grid on the labs view.
    var latestLabSummaries: [LabDataLogic.LatestSummary] {
        LabDataLogic.latestPerPanel(in: profile)
    }

    // MARK: - Travel mode

    /// Shifts every non-completed protocol's preferred dose times by the
    /// timezone delta. Use when the user opts to translate their
    /// schedule to local clock after a flight. Also acknowledges
    /// the new timezone so the prompt won't re-fire on the next
    /// launch in the same zone. Regenerates today's entries (keeping
    /// any already logged) so the new times reflect immediately on the
    /// Home + Lifestyle tabs, then moves the pending reminders and Live
    /// Activities to them.
    func applyTravelShift(toTimezone identifier: String, minutesDelta: Int) {
        TravelModeLogic.shiftProtocolTimes(in: &protocols, byMinutes: minutesDelta)
        acknowledgeTimezone(identifier)
    }

    /// User declined the schedule shift but acknowledged the
    /// detection. Records the new identifier so we don't keep
    /// re-prompting at every launch, and rebuilds today's entries at
    /// the same wall-clock times the reminders fire at in this zone
    /// (entries made in the old zone sit at its absolute times), then
    /// re-plans reminders and Live Activities to match.
    func acknowledgeTimezone(_ identifier: String) {
        TravelModeLogic.acknowledgeTimezoneChange(in: &profile, to: identifier)
        for proto in activeProtocols {
            regenerateTodayEntriesPreservingLogs(for: proto)
        }
        save()
        rescheduleNotificationsIfEnabled()
        reconcileDoseLiveActivities()
    }

    // MARK: - Streak freeze

    /// Spends the month's freeze on yesterday by itself when that keeps a
    /// meal or habit streak of two or more alive, and hands it back once
    /// yesterday turns out not to need it (its meals arrived from iCloud
    /// after the spend). Forgiveness shouldn't need remembering: a missed
    /// day is covered without a prompt, at most once a calendar month.
    /// Runs on activation and after each iCloud import. `fasts` defaults
    /// to the fasting store's history.
    func forgiveMissedDayIfNeeded(now: Date = Date(), fasts: [FastSession]? = nil) {
        let calendar = Calendar.current
        let fasts = fasts ?? FastingStore.shared.sessions
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: now) else { return }
        let key = StreakFreezeService.dayKey(for: yesterday, calendar: calendar)
        // A paused yesterday is neutral already; the month's freeze stays.
        guard !pausedDayKeys.contains(key) else { return }
        if profile.streakFreezeDays.contains(key) {
            var without = profile
            without.streakFreezeDays.remove(key)
            guard !yesterdayFreezeSavesAStreak(in: without, fasts: fasts, now: now, calendar: calendar) else { return }
            profile.streakFreezeDays = without.streakFreezeDays
        } else {
            var forgiven = profile
            guard StreakFreezeService.applyFreeze(in: &forgiven, for: yesterday, calendar: calendar),
                  yesterdayFreezeSavesAStreak(in: profile, fasts: fasts, now: now, calendar: calendar)
            else { return }
            profile.streakFreezeDays = forgiven.streakFreezeDays
        }
        // The streaks read the freeze set; profile edits don't bump the
        // cache version on their own.
        cacheVersion &+= 1
        save()
    }

    /// True when `base` has a meal, habit, supplement or fasting streak of
    /// two or more logged days that only survives if yesterday is frozen.
    private func yesterdayFreezeSavesAStreak(
        in base: UserProfile,
        fasts: [FastSession],
        now: Date,
        calendar: Calendar
    ) -> Bool {
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: now) else { return false }
        var forgiven = base
        forgiven.streakFreezeDays.insert(StreakFreezeService.dayKey(for: yesterday, calendar: calendar))
        let mealsForgiven = LifestyleDataLogic.mealLoggingStreak(in: forgiven, asOf: now)
        if mealsForgiven >= Self.minimumSavedRun, mealsForgiven > LifestyleDataLogic.mealLoggingStreak(in: base, asOf: now) {
            return true
        }
        let paused = pausedDayKeys
        if freezeSaves({ SupplementEngine.streak($0, now: now, frozenDayKeys: $1, pausedDayKeys: paused, calendar: calendar) },
                       items: base.supplements, base: base.streakFreezeDays, forgiven: forgiven.streakFreezeDays) {
            return true
        }
        if freezeSaves({ FastingEngine.currentStreak($0, asOf: now, frozenDayKeys: $1, pausedDayKeys: paused, calendar: calendar) },
                       items: [fasts], base: base.streakFreezeDays, forgiven: forgiven.streakFreezeDays) {
            return true
        }
        return !HabitsService.streakAtRiskHabits(
            habits: base.habits.filter { !$0.archived },
            entries: base.habitEntries,
            frozenDayKeys: base.streakFreezeDays,
            pausedDayKeys: paused,
            on: now,
            calendar: calendar
        ).isEmpty
    }

    /// The freeze is worth spending only on a run of at least two logged
    /// days. The frozen yesterday counts as a day of the run, hence three:
    /// a single logged day isn't worth the month's only freeze.
    private static let minimumSavedRun = 3

    /// True when any item's streak reaches `minimumSavedRun` with
    /// `forgiven`'s freezes and is longer than with `base`'s.
    private func freezeSaves<Item>(
        _ streak: (Item, Set<String>) -> Int,
        items: [Item],
        base: Set<String>,
        forgiven: Set<String>
    ) -> Bool {
        items.contains { item in
            let saved = streak(item, forgiven)
            return saved >= Self.minimumSavedRun && saved > streak(item, base)
        }
    }

    // MARK: - Pause

    /// Every day a pause covered: neutral for the minimum day and streaks.
    var pausedDayKeys: Set<String> { profile.routinePause?.dayKeys ?? [] }

    /// The pause running now, if any.
    var activePause: RoutinePause? {
        PauseEngine.isActive(profile.routinePause, now: Date()) ? profile.routinePause : nil
    }

    /// Pauses the routine reminders from now for `days` days (at most
    /// 14), from today or, with `startsTomorrow`, from tomorrow. Dose
    /// reminders keep ringing.
    func startPause(
        _ reason: RoutinePause.Reason,
        area: RoutinePause.InjuryArea? = nil,
        days: Int,
        startsTomorrow: Bool = false,
        now: Date = Date()
    ) {
        profile.routinePause = PauseEngine.start(
            reason, area: area, days: days, startsTomorrow: startsTomorrow, now: now,
            previous: profile.routinePause, calendar: .current
        )
        pauseChanged()
    }

    /// Ends the running pause now: the reminders ring again from here.
    func endPause(now: Date = Date()) {
        guard let pause = profile.routinePause, PauseEngine.isActive(pause, now: now) else { return }
        profile.routinePause = PauseEngine.end(pause, now: now, calendar: .current)
        pauseChanged()
    }

    /// Counts `days`, missed with nothing logged, as paused after the
    /// fact. A day already counted toward the minimum day stays as it is.
    func backfillPause(_ reason: RoutinePause.Reason, days: [Date], now: Date = Date()) {
        guard let pause = PauseEngine.backfill(
            reason,
            days: days,
            met: profile.minimumDay?.metDayKeys ?? [],
            now: now,
            previous: profile.routinePause,
            calendar: .current
        ) else { return }
        profile.routinePause = pause
        pauseChanged()
        refreshAdaptiveTargets()
    }

    /// The days missed before today that the Now card offers to count as
    /// paused (see `WelcomeBackEngine`). Runs on every Today refresh, so
    /// each history is scanned lazily for its newest log in the lookback
    /// window instead of being copied. A met minimum day (steps alone can
    /// meet one) counts as covered, as backfilling never pauses it.
    func welcomeBackDays(now: Date = Date()) -> [Date] {
        #if DEBUG
        if let fixture = DayPlanFixture.missedDays(before: now) { return fixture }
        #endif
        guard activePause == nil else { return [] }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let since = calendar.date(byAdding: .day, value: -WelcomeBackEngine.lookbackDays, to: today) ?? today
        func newest<Dates: Sequence>(_ dates: Dates) -> Date? where Dates.Element == Date {
            dates.lazy.filter { $0 >= since && $0 < today }.max()
        }
        // Supplement days are dashed keys, which sort as the days do.
        let sinceKey = SupplementEngine.dayKey(for: since, calendar: calendar)
        let todayKey = SupplementEngine.dayKey(for: today, calendar: calendar)
        let newestSupplementDay = profile.supplements
            .flatMap(\.takenDays)
            .filter { $0 >= sinceKey && $0 < todayKey }
            .max()
            .flatMap { DayKey.date(dashed: $0, calendar: calendar) }
        let newestPerHistory = [
            newest(profile.mealHistory.lazy.map(\.date)),
            newest(profile.habitEntries.lazy.filter { $0.value > 0 }.map(\.date)),
            newest(profile.weightHistory.lazy.map(\.date)),
            newest(profile.outcomeHistory.lazy.map(\.date)),
            newest(entries.lazy.filter(\.completed).map { $0.actualTime ?? $0.date }),
            newest(finishedWorkoutHistory().lazy.map(\.dayAnchor)),
            newest(profile.dailyConsumption.values.lazy.filter { $0.waterOz > 0 }.map(\.date)),
            newest(FastingStore.shared.sessions.lazy.compactMap { $0.endedAt }),
            newestSupplementDay,
        ]
        return WelcomeBackEngine.missedDays(
            activeDays: newestPerHistory.compactMap { $0 },
            pausedDayKeys: pausedDayKeys.union(profile.minimumDay?.metDayKeys ?? []),
            pauseRunning: false,
            now: now,
            calendar: calendar
        )
    }

    private func pauseChanged() {
        // The streaks read the paused days; profile edits don't bump the
        // cache version on their own.
        cacheVersion &+= 1
        save()
        pushTrainingCatalogToWatch()
        Task {
            await PauseNoticeScheduler.reconcile(pause: profile.routinePause)
            await replanPausedReminders()
        }
    }

    /// Re-plans every reminder a pause holds. Doses are left alone, and so
    /// is the "pause is over" notice, which the refresh after the pause
    /// must not take away before it rings.
    func replanPausedReminders() async {
        await DailyReminderScheduler.reconcile(dataStore: self)
        await rescheduleHabitReminders()
        await FridgeStore.shared.reconcileReminders()
        await WeeklyPrepStore.shared.reconcileReminders()
        await WeeklySummaryNotificationScheduler.reconcile(dataStore: self, isPro: StoreService.shared.isProUser)
    }

    // MARK: - Minimum day

    var minimumDay: MinimumDay { profile.minimumDay ?? .default }

    func setMinimumDayParts(_ parts: Set<MinimumDay.Part>) {
        var updated = minimumDay
        updated.parts = parts
        profile.minimumDay = updated
        save()
    }

    /// The medicine or a habit as the minimum's own part, counting from
    /// today; `.off` takes it away.
    func setMinimumDayOwnPart(_ choice: MinimumDayEngine.OwnChoice, now: Date = Date()) {
        var updated = minimumDay
        updated.ownPart = MinimumDayEngine.ownPart(for: choice, current: updated.ownPart, on: now, calendar: .current)
        guard updated != minimumDay else { return }
        profile.minimumDay = updated
        save()
    }

    /// The day's facts for the minimum. `steps` is nil without Health.
    func minimumDayInput(for day: Date, steps: Double?) -> MinimumDayEngine.DayInput {
        MinimumDayEngine.DayInput(
            mealsLogged: LifestyleDataLogic.mealEntries(in: profile, for: day).count,
            proteinG: consumption(for: day).proteinG,
            proteinTargetG: profile.nutritionTargets?.proteinG,
            steps: steps,
            checkedIn: outcome(for: day) != nil,
            ownPartDone: minimumDayOwnPartDone(on: day)
        )
    }

    private func minimumDayOwnPartDone(on day: Date) -> Bool? {
        guard let own = minimumDay.ownPart else { return nil }
        let calendar = Calendar.current
        let doses = own.habitID == nil
            ? TodayDayEngine.doseEntries(entries, on: day, protocolIds: Set(protocols.map(\.id)), calendar: calendar)
            : []
        let habit = own.habitID.flatMap { id in activeHabits.first { $0.id == id } }
        return MinimumDayEngine.ownPartDone(
            own,
            dosesPlanned: doses.count,
            dosesTaken: doses.filter(\.completed).count,
            habitDue: habit?.schedule.isDue(on: day, calendar: calendar) ?? false,
            // Letting the habit go doesn't do the minimum day's part of it.
            habitDone: habit.map { HabitsService.summary(for: $0, entries: profile.habitEntries, on: day, calendar: calendar).isCompletedToday } ?? false
        )
    }

    func minimumDaySummary(todaySteps: Double?, now: Date = Date()) -> MinimumDayEngine.Summary {
        MinimumDayEngine.summary(
            metDayKeys: minimumDay.metDayKeys,
            metToday: MinimumDayEngine.isMet(
                minimumDayInput(for: now, steps: todaySteps),
                minimum: minimumDay,
                dayKey: DayKey.compact(now, calendar: .current)
            ),
            now: now,
            programStart: profile.program?.start(in: .current),
            pausedDayKeys: pausedDayKeys,
            calendar: .current
        )
    }

    /// Records each of the last seven days that met the minimum, so a
    /// protein target reached late last night still counts. Only adds:
    /// a recorded day stays in the total. `stepsOn` returns nil without
    /// Health. True when a day was added.
    @discardableResult
    func recordMinimumDays(now: Date = Date(), stepsOn: (Date) -> Double?) -> Bool {
        let calendar = Calendar.current
        var keys = minimumDay.metDayKeys
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now),
                  MinimumDayEngine.isMet(
                      minimumDayInput(for: day, steps: stepsOn(day)),
                      minimum: minimumDay,
                      dayKey: DayKey.compact(day, calendar: calendar)
                  )
            else { continue }
            keys.insert(DayKey.compact(day, calendar: calendar))
        }
        guard keys != minimumDay.metDayKeys else { return false }
        var updated = minimumDay
        updated.metDayKeys = keys
        profile.minimumDay = updated
        save()
        return true
    }

    // MARK: - Recipes

    /// Saves a new recipe or replaces an existing one (matched by
    /// id). Bumps `updatedAt` so the list re-sorts to put the
    /// just-edited recipe on top.
    func saveRecipe(_ recipe: Recipe) {
        RecipeDataLogic.saveRecipe(into: &profile, recipe: recipe)
        save()
    }

    /// Removes one recipe by id. Idempotent.
    func deleteRecipe(id: UUID) {
        RecipeDataLogic.deleteRecipe(from: &profile, id: id)
        save()
    }

    // MARK: - Protocol notes

    /// Saves a new protocol note or replaces an existing one
    /// matched by id. Bumps `updatedAt` so the timeline re-sorts
    /// to put the just-edited entry on top within its day bucket.
    func saveProtocolNote(_ note: ProtocolNote) {
        var updated = note
        updated.updatedAt = Date()
        if let index = profile.protocolNotes.firstIndex(where: { $0.id == note.id }) {
            profile.protocolNotes[index] = updated
        } else {
            profile.protocolNotes.append(updated)
        }
        save()
    }

    /// Removes one note by id. Idempotent.
    func deleteProtocolNote(id: UUID) {
        profile.protocolNotes.removeAll { $0.id == id }
        save()
    }

    /// All notes for one protocol, newest-first. Powers the
    /// per-protocol timeline view.
    func protocolNotes(for protocolID: UUID) -> [ProtocolNote] {
        profile.protocolNotes
            .filter { $0.protocolID == protocolID }
            .sorted { $0.date > $1.date }
    }

    /// Logs a recipe as a single `MealEntry` summing every
    /// component's macros. The entry's `name` is the recipe name
    /// so the meal-history list reads "Morning bowl" rather than
    /// the comma-joined ingredient list. Source tagged as
    /// `.custom` since recipes are user-defined compositions.
    @discardableResult
    func logRecipe(_ recipe: Recipe, category: MealCategory? = nil, at date: Date = Date()) -> MealEntry? {
        guard let totals = RecipeDataLogic.review(
            for: recipe,
            customFoods: profile.customFoods
        ).totals else { return nil }
        let chosenCategory = category ?? MealCategory.auto(for: date)
        let entry = MealEntry(
            loggable: totals,
            name: recipe.name,
            category: chosenCategory,
            source: .custom,
            sourceID: nil,
            date: date
        )
        do {
            try commitScannedMeals([entry])
            return entry
        } catch {
            lastError = Self.saveFailureMessage
            return nil
        }
    }

    // MARK: - Food library

    /// Adds (or replaces) a user-defined food in the library. Replace
    /// matches on `id` so editing an existing food round-trips through
    /// the same call. After saving, fires a background reindex so the
    /// new food is searchable from device Spotlight on the next pull-
    /// down.
    func saveCustomFood(_ food: CustomFood) {
        var updated = food
        updated.updatedAt = Date()
        if let index = profile.customFoods.firstIndex(where: { $0.id == food.id }) {
            profile.customFoods[index] = updated
        } else {
            profile.customFoods.insert(updated, at: 0)
        }
        save()
        reindexFoodLibraryInBackground()
    }

    /// Fills in packshots found in the background. Leaves `updatedAt`
    /// alone: it orders My Foods, and a found picture is not an edit.
    func attachPictures(_ pictures: [UUID: URL]) {
        guard !pictures.isEmpty else { return }
        var foods = profile.customFoods
        for index in foods.indices where foods[index].imageURL == nil {
            foods[index].imageURL = pictures[foods[index].id]
        }
        profile.customFoods = foods
        save()
    }

    /// Removes a custom food and its favorite-set membership in one
    /// pass so the favorites tab can't keep a dangling reference.
    /// Reindexes Spotlight via the same full-rewrite path that
    /// `saveCustomFood` and `toggleFavoriteFood` use — the targeted
    /// `removeCustomFood(id:)` shortcut would race with a concurrent
    /// `saveCustomFood` reindex that captured a pre-delete profile
    /// snapshot, re-introducing the just-deleted item to the index.
    /// Full reindex is idempotent and authoritative.
    func deleteCustomFood(id: UUID) {
        profile.customFoods.removeAll { $0.id == id }
        profile.favoriteFoodIDs.remove("custom:\(id.uuidString)")
        save()
        reindexFoodLibraryInBackground()
    }

    /// Flips the favorite flag for a food ID (OFF barcode or
    /// `custom:<uuid>`). Idempotent — calling twice returns to the
    /// original state. Reindexes Spotlight on the change so favorites
    /// surface (or stop surfacing) in the device search.
    func toggleFavoriteFood(id: String) {
        if profile.favoriteFoodIDs.contains(id) {
            profile.favoriteFoodIDs.remove(id)
        } else {
            profile.favoriteFoodIDs.insert(id)
        }
        save()
        reindexFoodLibraryInBackground()
    }

    /// Fire-and-forget Spotlight reindex. Pulls cached OFF favorites
    /// off `BarcodeProductCache` so they index with their full name
    /// + brand. Failures log but don't propagate — Spotlight is a
    /// nice-to-have surface, never a critical-path dependency.
    ///
    /// Cancels any in-flight reindex Task before scheduling a new
    /// one. Without this, two rapid mutations (save + favorite
    /// toggle in quick succession) would race: whichever Task
    /// finished last would overwrite Spotlight with its captured
    /// profile snapshot, regardless of which mutation actually
    /// landed in the persisted profile first.
    private func reindexFoodLibraryInBackground() {
        reindexTask?.cancel()
        let snapshot = profile
        let offIDs = profile.favoriteFoodIDs.filter { !$0.hasPrefix("custom:") }
        reindexTask = Task {
            var cached: [ScannedProduct] = []
            cached.reserveCapacity(offIDs.count)
            for id in offIDs {
                if Task.isCancelled { return }
                if let product = await BarcodeProductCache.shared.read(barcode: id) {
                    cached.append(product)
                }
            }
            guard !Task.isCancelled else { return }
            await FoodSpotlightService.shared.reindex(
                profile: snapshot,
                cachedFavorites: cached
            )
        }
    }

    /// Public entry point for the app-launch hydration in `PeptideApp`.
    /// Kicks the same fire-and-forget reindex pipeline so a fresh
    /// install or a CloudKit pull on a new device populates Spotlight
    /// without forcing the user to edit any food.
    func reindexFoodSpotlight() {
        reindexFoodLibraryInBackground()
    }

    func isFavoriteFood(id: String) -> Bool {
        profile.favoriteFoodIDs.contains(id)
    }

    /// Hearts or un-hearts a library recipe (`LibraryRecipe.id`).
    func toggleFavoriteRecipe(id: String) {
        if profile.favoriteRecipeIDs.contains(id) {
            profile.favoriteRecipeIDs.remove(id)
        } else {
            profile.favoriteRecipeIDs.insert(id)
        }
        save()
    }

    func isFavoriteRecipe(id: String) -> Bool {
        profile.favoriteRecipeIDs.contains(id)
    }

    /// Quick-log workout entry — kept for the freeform "Movement"
    /// surface on the Today scroll. Plan C reconciled the dual store
    /// split: this method no longer writes to the legacy
    /// `profile.workoutHistory` array; instead it constructs a
    /// `WorkoutSession` (empty exercises, the legacy sets×reps in the
    /// `note` field) and persists through the same SwiftData repo
    /// the Train tab reads from. Both surfaces converge on
    /// `StoredWorkoutSession` so a quick-log entry shows up in Train,
    /// and a Train-tab session shows up in the Today summary.
    func logWorkout(_ entry: WorkoutEntry) {
        let finishedAt = entry.date.addingTimeInterval(
            TimeInterval(max(0, entry.durationMinutes) * 60)
        )
        let session = WorkoutSession(
            id: entry.id,
            name: entry.name,
            routineID: nil,
            programID: nil,
            startedAt: entry.date,
            finishedAt: finishedAt,
            exercises: [],
            note: String(localized: "Quick-log · \(entry.sets) sets × \(entry.reps) reps"),
            perceivedEffort: nil,
            focus: WorkoutFocusState(timing: entry.durationMinutes > 0 ? .tracked : .notTracked)
        )
        repo.beginSaveBatch()
        repo.upsertWorkoutSession(session)
        // Invalidate caches and refresh the widget/Watch surfaces.
        // `bumpVersionIfDayChanged()` was a no-op on the common
        // same-day path, so the Today widget's workout count went
        // stale until an unrelated mutation happened to bump it.
        cacheVersion &+= 1
        if repo.commitDidFail {
            lastError = Self.saveFailureMessage
        } else {
            if HealthSyncSettings.isEnabled {
                Task { await HealthKitService.shared.writeWorkout(session) }
            }
            refreshTrainingGlanceables()
        }
        // Quick-log sessions have no exercises, so no PRs are possible.
        recordWorkoutFinished(detectedPRCount: 0)
    }

    /// Every finished workout, newest first, decoded once per
    /// `trainingRevision` rather than on every Train-tab appear.
    func finishedWorkoutHistory() -> [WorkoutSession] {
        if let finishedHistoryCache, finishedHistoryCache.revision == trainingRevision {
            return finishedHistoryCache.sessions
        }
        let sessions = TrainOverviewView.finishedHistory(repo.loadAllWorkoutSessions())
        finishedHistoryCache = (trainingRevision, sessions)
        return sessions
    }

    /// Call after any write to stored workout sessions that bypasses the
    /// `protocols` / `entries` / `profile` observers.
    func workoutHistoryDidChange() {
        revision &+= 1
        trainingRevision &+= 1
    }

    /// Deletes a workout by ID from the structured store. Same plumbing
    /// as `WorkoutSessionService.discardWorkout` for the active path —
    /// here it targets the historical row directly.
    func deleteWorkout(id: UUID) {
        // Capture which exercises the session touched before the row is
        // gone — its PRs are derived data and must be recomputed from
        // the surviving history, or a deleted workout's record would
        // stand forever with no path to ever correct it.
        let affectedExercises = repo.loadWorkoutSession(id: id)
            .map { Set($0.exercises.map(\.exerciseID)) } ?? []
        repo.beginSaveBatch()
        repo.deleteWorkoutSession(id: id)
        PRDetectionService.shared.recompute(exerciseIDs: affectedExercises)
        WorkoutSessionService.shared.invalidatePreviousSetCache()
        cacheVersion &+= 1
        // Same reason as `recordWorkoutFinished`: a repo-level write is
        // invisible to the property observers, so derived snapshots need
        // telling explicitly or a deleted workout lingers on Today.
        workoutHistoryDidChange()
        if repo.commitDidFail {
            lastError = Self.saveFailureMessage
        } else {
            // Only once the row is really gone, or Health would lose a
            // workout Atlas still shows, with no path to write it back.
            // Not gated on the sync toggle: a workout mirrored while sync
            // was on must still leave Health. It matches only Atlas's own
            // sample and fails quietly without permission.
            Task { await HealthKitService.shared.deleteWorkout(id: id) }
            refreshTrainingGlanceables()
        }
    }

    /// Fired when a workout is finalized (structured finish via
    /// `WorkoutSessionService.finishWorkout`, or quick-log via
    /// `logWorkout`). Checks training achievements off a cheap session
    /// count + the PR signal — runs only on this workout event, never on
    /// the generic save hot-path.
    func recordWorkoutFinished(detectedPRCount: Int) {
        // A structured finish writes StoredWorkoutSession through the repo,
        // not through `protocols` / `entries` / `profile`, so none of the
        // `didSet` bumps fire. Views that recompute a derived snapshot off
        // `.task(id: revision)` — Today's timeline among them — would keep
        // serving the pre-workout view for as long as they stayed mounted,
        // until some unrelated mutation happened to bump it. Bumped before
        // the ephemeral guard: screenshot mode still has to redraw.
        cacheVersion &+= 1
        workoutHistoryDidChange()
        guard !isEphemeral, !AchievementService.shared.needsSilentSeed else { return }
        AchievementService.shared.checkTrainingAchievements(
            workoutCount: repo.workoutSessionCount(),
            prDetected: detectedPRCount > 0
        )
    }

    /// Rewrites the glanceable payload after a training-lifecycle event.
    ///
    /// Start / finish / discard all write `StoredWorkoutSession` through
    /// the repo rather than through `protocols` / `entries` / `profile`,
    /// so none of the `didSet` bumps fire and nothing else calls
    /// `updateWidgetData`. Without this the training widget keeps
    /// describing the previous workout until some unrelated mutation
    /// happens along — showing a running timer for a workout that was
    /// discarded, or yesterday's session right after the user finished
    /// today's. Same reasoning as the cache bump in
    /// `recordWorkoutFinished`, applied to the out-of-process snapshot.
    func refreshTrainingGlanceables() {
        widgetWorkouts = nil
        updateWidgetData()
        updateWatchData()
        pushTrainingCatalogToWatch()
    }

    /// Sends the active workout alone to the Watch. Runs on every set
    /// edit, so it skips the full snapshot's habit and score math.
    func pushWorkoutToWatch() {
        WatchSyncService.shared.updateWorkout(watchWorkout)
    }

    /// Sends the routines and recent lifts the Watch can start while the
    /// phone is out of reach, with the weights to open at. Runs when the
    /// routine library or the history changes. Waits for the exercise
    /// library, whose names it sends, and for the routine library, whose
    /// empty pre-load state would otherwise wipe the Watch's copy.
    func pushTrainingCatalogToWatch() {
        pushTrainingCatalog(adjustment: WorkoutSessionService.shared.upcomingAdjustment(), republishes: true)
    }

    /// Re-sends what follows today's form to the Watch, the Recovery
    /// page's day plan and the catalog's loads, in one push. Runs whenever
    /// readiness is re-read, so it goes out only when the day plan or the
    /// load adjustment differs from what the Watch was last sent.
    func refreshWatchDayForm() {
        let plan = WatchWorkoutSnapshotBuilder.trainingPlan(WorkoutSessionService.shared.lighterDay)
        let adjustment = WorkoutSessionService.shared.upcomingAdjustment()
        guard plan != watchTrainingPlan || adjustment != watchCatalogAdjustment else { return }
        pushTrainingCatalog(adjustment: adjustment, republishes: false)
        updateWatchData()
    }

    /// Hands the Watch's sync the catalog opened at `adjustment`; without
    /// `republishes` it rides along with the next snapshot pushed.
    private func pushTrainingCatalog(adjustment: ProgressionEngine.Adjustment?, republishes: Bool) {
        guard ExerciseLibrary.shared.isLoaded else { return }
        let routines = RoutineStore.shared
        guard routines.hasLoaded else {
            routines.load()
            return
        }
        let library = ExerciseLibrary.shared
        let sessions = WorkoutSessionService.shared
        let dayForm = WatchWorkoutSnapshotBuilder.DayForm(
            resting: InjuryEngine.restingTargets(profile.routinePause, now: Date(), calendar: .current),
            targets: { library.lookup(id: $0).map(SessionBuilderEngine.targets(of:)) ?? [] },
            seed: { sessions.seeded($0, routine: $1, adjustment: adjustment) }
        )
        watchCatalogAdjustment = adjustment
        WatchSyncService.shared.updateTrainingCatalog(WatchWorkoutSnapshotBuilder.catalog(
            routines: routines.routines,
            recent: recentWidgetWorkouts(),
            defaultRestSeconds: profile.trainingPreferences?.restTimerDefault ?? 90,
            dayForm: dayForm,
            lastSet: { sessions.lastCompletedSet(forExerciseID: $0) },
            name: { library.displayName(for: $0) }
        ), republishes: republishes)
    }

    /// The day plan and load adjustment the Watch was last sent, so a
    /// readiness re-read that changes neither pushes nothing.
    @ObservationIgnored private var watchTrainingPlan: String?
    @ObservationIgnored private var watchCatalogAdjustment: ProgressionEngine.Adjustment?

    private var watchWorkout: WatchWorkoutSnapshot? {
        WatchWorkoutSnapshotBuilder.snapshot(
            of: WorkoutSessionService.shared.activeSession,
            defaultRestSeconds: profile.trainingPreferences?.restTimerDefault ?? 90
        )
    }



    /// Editing changes derived records and totals, but earns no second reward.
    func workoutWasEdited(exerciseIDs: Set<String>) {
        PRDetectionService.shared.recompute(exerciseIDs: exerciseIDs)
        WorkoutSessionService.shared.invalidatePreviousSetCache()
        cacheVersion &+= 1
        workoutHistoryDidChange()
        refreshTrainingGlanceables()
    }

    /// Start dates of finished workout sessions from the last `days`
    /// days, plus one date for each other day Health had a training
    /// workout on (a run, a ride, a Watch strength session), so the weekly
    /// check-in and summary count a week of runs as trained. The weekly
    /// recap counts training days as activity; a session still in
    /// progress isn't logged yet, same as `workoutSummary`.
    func recentWorkoutDates(days: Int = 7) -> [Date] {
        let now = Date()
        let cal = Calendar.current
        guard let start = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: now)) else { return [] }
        let atlas = repo.loadWorkoutSessions(startedBetween: start..<now)
            .filter { !$0.isActive }
            .map(\.dayAnchor)
        return Self.withHealthTrainingDays(atlas, health: externalWorkoutRead?.trainingDays ?? [], in: start..<now, calendar: cal)
    }

    /// `atlas` plus each Health training day in `range` that has no Atlas
    /// session, so a day trained in both counts once.
    static func withHealthTrainingDays(_ atlas: [Date], health: Set<Date>, in range: Range<Date>, calendar: Calendar) -> [Date] {
        let atlasDays = Set(atlas.map { calendar.startOfDay(for: $0) })
        let extra = health.filter { range.contains($0) && !atlasDays.contains(calendar.startOfDay(for: $0)) }
        return atlas + extra.sorted()
    }

    /// Distinct days with a finished workout session in the calendar
    /// week holding `date`, and that week — what Today's weekly-target
    /// rule counts.
    func trainedDaysInWeek(of date: Date, calendar: Calendar = .current) -> (week: DateInterval, count: Int)? {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: date) else { return nil }
        let range = week.start..<week.end
        let count = TrainingWeekEngine.trainedDays(repo.loadWorkoutSessions(startedBetween: range), in: range, calendar: calendar)
        return (week, count)
    }

    /// (count, totalMinutes) for finished workout sessions on `date`'s
    /// calendar day. A session still in progress isn't logged yet.
    func workoutSummary(for date: Date = Date()) -> (count: Int, minutes: Int) {
        // Reads from `StoredWorkoutSession` now (Plan C) — quick-log
        // entries and Train-tab sessions both land there. Uses the
        // windowed repo fetch so this method doesn't fault the whole
        // session table on every Today-tab render — a long-term user
        // could have years of sessions, and this is called from a
        // SwiftUI body.
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: date)
        guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else {
            return (0, 0)
        }
        let sessions = repo.loadWorkoutSessions(startedBetween: dayStart..<dayEnd)
            .filter { !$0.isActive }
        let minutes = sessions.reduce(0) { $0 + $1.elapsedSeconds() / 60 }
        return (sessions.count, minutes)
    }

    func addProgressPhotoFilename(_ filename: String) {
        LifestyleDataLogic.addProgressPhotoFilename(to: &profile, filename)
        save()
    }

    func removeProgressPhotoFilename(_ filename: String) {
        LifestyleDataLogic.removeProgressPhotoFilename(from: &profile, filename)
        save()
    }

    /// Toggle off (revoke local link) is unconditional. Toggle ON
    /// succeeds once Health's permission sheet completes. HealthKit
    /// never reveals denied read access, so a user who allowed nothing
    /// still connects; `HealthKitService.hasReadableData` is how the
    /// Profile card tells them nothing is visible. Returns false when
    /// the request itself failed (no HealthKit, or it threw).
    @discardableResult
    func toggleHealthConnection() async -> Bool {
        if profile.healthConnected {
            HealthSyncSettings.setConnected(false)
            profile.healthConnected = false
            save()
            EnergyWidgetPublisher.publish(nil)
            updateWatchEnergy(nil)
            ActivityRingsPublisher.shared.stop()
            await refreshWatchVitals()
            return true
        }
        let granted = await HealthKitService.shared.requestAuthorization()
        guard granted else {
            AppLog.healthKit.warning("toggleHealthConnection blocked — no HealthKit grant")
            return false
        }
        HealthSyncSettings.setConnected(true)
        profile.healthConnected = true
        save()
        HealthKitService.shared.startObservingSampleChanges()
        ActivityRingsPublisher.shared.startBackgroundUpdates()
        await ActivityRingsPublisher.shared.refresh()
        await refreshWatchVitals()
        scheduleRecentRunsRefresh()
        return true
    }

    /// Health permission is granted per device, so a just-loaded profile
    /// shows this device's connection, not the synced column another
    /// device set. Applied to the baseline too, so the column is only
    /// written when the user toggles here. A device that predates the
    /// local flag adopts the synced value only if Health has asked it.
    private func adoptDeviceHealthConnection() {
        let synced = profile.healthConnected
        let local = HealthSyncSettings.isConnected
        profile.healthConnected = local ?? false
        persistedProfile?.healthConnected = local ?? false
        guard local == nil, synced else { return }
        Task { @MainActor [weak self] in
            let askedHere = await HealthKitService.shared.hasRequestedReadAuthorization()
            guard HealthSyncSettings.isConnected == nil else { return }
            HealthSyncSettings.setConnected(askedHere)
            guard askedHere, let self else { return }
            self.profile.healthConnected = true
            self.persistedProfile?.healthConnected = true
            await self.refreshWatchVitals()
        }
    }

    /// Atomically updates the user-customizable identity fields shown on the
    /// profile customization sheet. Whitespace is trimmed; `bio` collapses
    /// empty strings to "" so the profile JSON stays compact.
    func updateProfileIdentity(name: String, bio: String) {
        profile.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.bio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    /// Persists the user's training preferences. Called by the
    /// onboarding flow's Activity & schedule + Equipment access
    /// steps and by Profile → Training settings.
    func updateTrainingPreferences(_ prefs: TrainingPreferences) {
        profile.trainingPreferences = prefs
        save()
    }

    func updateAvatarImageData(_ data: Data?) {
        profile.avatarImageData = data
        save()
    }

    // MARK: - Habits

    /// All non-archived habits, ordered by their `sortIndex`.
    var activeHabits: [Habit] {
        profile.habits
            .filter { !$0.archived }
            .sorted { $0.sortIndex < $1.sortIndex }
    }

    func addHabit(_ habit: Habit) {
        var copy = habit
        if copy.sortIndex == 0 {
            // Append to the bottom by default.
            copy.sortIndex = (profile.habits.map(\.sortIndex).max() ?? 0) + 1
        }
        profile.habits.append(copy)
        save()
        Task { await rescheduleHabitReminders() }
    }

    func updateHabit(_ habit: Habit) {
        guard let idx = profile.habits.firstIndex(where: { $0.id == habit.id }) else { return }
        let old = profile.habits[idx]
        let oldTarget = old.targetValue
        var habit = habit
        // A time picked by hand wins until the user has done the habit
        // a few days since; an edit that keeps the time keeps the stamp.
        habit.reminderSetAt = habit.reminderMinute() == old.reminderMinute() ? old.reminderSetAt : Date()
        profile.habits[idx] = habit
        if oldTarget != habit.targetValue {
            profile.habitEntries = HabitsService.restampingTargets(
                profile.habitEntries,
                habitId: habit.id,
                from: oldTarget,
                to: habit.targetValue
            )
        }
        save()
        Task { await rescheduleHabitReminders() }
    }

    /// Removes the habit and every entry logged against it. The delete
    /// dialog promises exactly that, and a habit deleted for privacy
    /// shouldn't leave its history syncing through CloudKit.
    func deleteHabit(id: UUID) {
        profile.habits.removeAll { $0.id == id }
        profile.habitEntries.removeAll { $0.habitId == id }
        save()
        Task { await rescheduleHabitReminders() }
    }

    // MARK: - Life reminders

    /// Reminders still on the list, soonest first.
    var openLifeReminders: [LifeReminder] {
        LifeReminderEngine.open(profile.lifeReminders)
    }

    func addLifeReminder(_ reminder: LifeReminder) {
        profile.lifeReminders.append(reminder)
        save()
        Task { await rescheduleHabitReminders() }
    }

    /// Replaces the stored reminder with the same id, stamping the edit
    /// so a sync keeps it over an older copy.
    func updateLifeReminder(_ reminder: LifeReminder) {
        guard let index = profile.lifeReminders.firstIndex(where: { $0.id == reminder.id }) else { return }
        var updated = reminder
        updated.updatedAt = Date()
        profile.lifeReminders[index] = updated
        save()
        Task { await rescheduleHabitReminders() }
    }

    func deleteLifeReminder(id: UUID) {
        profile.lifeReminders.removeAll { $0.id == id }
        save()
        Task { await rescheduleHabitReminders() }
    }

    /// Ticks a reminder off: a one-off leaves the list, a repeating one
    /// moves to its next date. Returns the reminder as it was, for Undo.
    @discardableResult
    func completeLifeReminder(id: UUID, at date: Date = Date()) -> LifeReminder? {
        guard let index = profile.lifeReminders.firstIndex(where: { $0.id == id }) else { return nil }
        let previous = profile.lifeReminders[index]
        profile.lifeReminders[index] = LifeReminderEngine.completed(previous, at: date, calendar: .current)
        save()
        Task { await rescheduleHabitReminders() }
        return previous
    }

    /// Rings the reminder again `interval` from now.
    func postponeLifeReminder(id: UUID, by interval: TimeInterval) {
        guard let index = profile.lifeReminders.firstIndex(where: { $0.id == id }) else { return }
        profile.lifeReminders[index] = LifeReminderEngine.postponed(profile.lifeReminders[index], by: interval, now: Date())
        save()
        Task { await rescheduleHabitReminders() }
    }

    // MARK: - Goals

    /// Goals in the order they were made.
    var personalGoals: [PersonalGoal] {
        profile.personalGoals.sorted { $0.createdAt < $1.createdAt }
    }

    func addPersonalGoal(_ goal: PersonalGoal) {
        profile.personalGoals.append(goal)
        save()
        Task { await rescheduleHabitReminders() }
    }

    /// Replaces the stored goal with the same id, stamping the edit so a
    /// sync keeps it over an older copy.
    func updatePersonalGoal(_ goal: PersonalGoal) {
        guard let index = profile.personalGoals.firstIndex(where: { $0.id == goal.id }) else { return }
        var updated = goal
        updated.updatedAt = Date()
        profile.personalGoals[index] = updated
        save()
        Task { await rescheduleHabitReminders() }
    }

    /// Removes the goal and everything logged toward it.
    func deletePersonalGoal(id: UUID) {
        profile.personalGoals.removeAll { $0.id == id }
        profile.personalGoalLogs.removeAll { $0.goalId == id }
        save()
        Task { await rescheduleHabitReminders() }
    }

    /// Adds `amount` of work to a goal. Returns the entry, for Undo.
    @discardableResult
    func logPersonalGoal(id: UUID, amount: Int, at date: Date = Date()) -> PersonalGoalLog? {
        guard amount > 0, profile.personalGoals.contains(where: { $0.id == id }) else { return nil }
        let log = PersonalGoalLog(goalId: id, date: date, amount: amount)
        profile.personalGoalLogs.append(log)
        save()
        Task { await rescheduleHabitReminders() }
        return log
    }

    func removePersonalGoalLog(id: UUID) {
        profile.personalGoalLogs.removeAll { $0.id == id }
        save()
        Task { await rescheduleHabitReminders() }
    }

    /// Toggle today's completion for a boolean habit, or bump the
    /// count by one for a countable habit (capped at target). For
    /// custom set-the-exact-value flows (e.g. "I drank 6 glasses"),
    /// use `setHabitEntry(habitId:date:value:)` directly.
    func toggleHabitEntry(habitId: UUID, on date: Date = Date()) {
        guard let habit = profile.habits.first(where: { $0.id == habitId }) else { return }
        let day = Calendar.current.startOfDay(for: date)
        // Capture completion state BEFORE the mutation so the celebration
        // fires only on the not-complete → complete transition.
        let wasCompleted = HabitsService.summary(for: habit, entries: profile.habitEntries, on: date).isCompletedToday
        var existingIdx = habitEntryIndex(habitId: habitId, day: day)
        // A tap on a day let go means it got done after all.
        if let idx = existingIdx, profile.habitEntries[idx].isSkipped {
            profile.habitEntries.remove(at: idx)
            existingIdx = nil
        }
        // A day already logged keeps the target it was logged against, so a
        // backfilled tick after a goal change can't reset or re-judge it.
        let target = existingIdx.map { HabitsService.entryTarget(profile.habitEntries[$0], habit: habit) }
            ?? habit.targetValue ?? 1
        let doneAt = HabitEntry.completionTime(of: day, now: Date())
        if habit.isCountable {
            // Countable habit: increment by one toward the target. A tap
            // on a finished count changes nothing: it used to reset the
            // day to zero, which one stray tap on "8/8" did by accident.
            // Remove one, Reset count and the tap's Undo are the ways down.
            if let idx = existingIdx {
                let current = profile.habitEntries[idx].value
                if current >= target {
                    return
                } else {
                    profile.habitEntries[idx].value = min(target, current + 1)
                    profile.habitEntries[idx].target = target
                    if current + 1 >= target { profile.habitEntries[idx].loggedAt = doneAt }
                }
            } else {
                profile.habitEntries.append(HabitEntry(
                    habitId: habitId, date: day, value: 1, target: target, loggedAt: target <= 1 ? doneAt : nil
                ))
            }
        } else {
            // Boolean habit: tap once to complete, again to un-complete.
            // Un-completing REMOVES the entry instead of writing 0 so
            // a noisy check/uncheck cycle doesn't accumulate zombie
            // rows in the array (audit M1).
            if let idx = existingIdx {
                profile.habitEntries.remove(at: idx)
            } else {
                profile.habitEntries.append(HabitEntry(habitId: habitId, date: day, value: 1, target: target, loggedAt: doneAt))
            }
        }
        save()
        registerHabitCompletionCelebration(habit: habit, wasCompleted: wasCompleted, on: date)
        // Ticking a habit off drops today's reminder; un-ticking restores it.
        Task { await rescheduleHabitReminders() }
    }

    /// Takes one off a countable habit's count for the day, so an
    /// over-tap can be corrected without the tap-past-target reset to zero.
    func removeOneHabitCount(habitId: UUID, on date: Date = Date()) {
        let current = habitCount(habitId: habitId, on: date)
        guard current > 0 else { return }
        setHabitEntry(habitId: habitId, date: date, value: current - 1)
    }

    /// The day's logged value for the habit: the count, or 1 for a ticked
    /// yes/no habit; 0 when nothing is logged. The highest of any sync
    /// duplicates, as the summary shows.
    func habitCount(habitId: UUID, on date: Date = Date()) -> Int {
        profile.habitEntries
            .filter { $0.habitId == habitId && Calendar.current.isDate($0.date, inSameDayAs: date) }
            .map(\.value)
            .max() ?? 0
    }

    /// Set the exact value for a given day. Use for countable habits
    /// where the user wants to type "6 glasses" rather than tap +1
    /// six times. Value 0 = uncompleted (removes the entry to keep
    /// the storage compact). `target` is the goal a re-created entry
    /// carries, for an Undo that brings back a day logged under an older
    /// one; nil uses the habit's current goal. `celebrates: false` skips
    /// the completion celebration, for an Undo restoring a finished day.
    func setHabitEntry(habitId: UUID, date: Date, value: Int, target restoredTarget: Int? = nil, celebrates: Bool = true) {
        let day = Calendar.current.startOfDay(for: date)
        let habit = profile.habits.first { $0.id == habitId }
        let wasCompleted = habit.map {
            HabitsService.summary(for: $0, entries: profile.habitEntries, on: date).isCompletedToday
        } ?? false
        let existingIdx = habitEntryIndex(habitId: habitId, day: day)
        let target = habit.map { $0.targetValue ?? 1 }
        if value <= 0 {
            if let idx = existingIdx { profile.habitEntries.remove(at: idx) }
        } else if let idx = existingIdx {
            profile.habitEntries[idx].value = value
            profile.habitEntries[idx].target = profile.habitEntries[idx].target ?? target
            // A count set by hand is the full thing, and no longer let go.
            profile.habitEntries[idx].skipped = nil
            profile.habitEntries[idx].short = nil
            syncLoggedAt(at: idx)
        } else {
            profile.habitEntries.append(HabitEntry(habitId: habitId, date: day, value: value, target: restoredTarget ?? target))
            syncLoggedAt(at: profile.habitEntries.count - 1)
        }
        save()
        if let habit, celebrates {
            registerHabitCompletionCelebration(habit: habit, wasCompleted: wasCompleted, on: date)
        }
        Task { await rescheduleHabitReminders() }
    }

    /// "Not today": lets the day go without breaking the streak, once in
    /// any seven days (see `HabitSkipEngine`). False when it can't be.
    @discardableResult
    func skipHabit(habitId: UUID, on date: Date = Date()) -> Bool {
        guard let habit = profile.habits.first(where: { $0.id == habitId }),
              HabitSkipEngine.canSkip(habit, entries: profile.habitEntries, on: date)
        else { return false }
        let day = Calendar.current.startOfDay(for: date)
        if let idx = habitEntryIndex(habitId: habitId, day: day) {
            profile.habitEntries[idx].value = 0
            profile.habitEntries[idx].skipped = true
            profile.habitEntries[idx].short = nil
            profile.habitEntries[idx].loggedAt = nil
        } else {
            profile.habitEntries.append(HabitEntry(
                habitId: habitId, date: day, value: 0, target: habit.targetValue ?? 1, skipped: true
            ))
        }
        save()
        // A day let go rings no more today.
        Task { await rescheduleHabitReminders() }
        return true
    }

    /// Marks the day done in one step, at the full target: the evening
    /// close's Done, and with `short` the 2-minute version, which counts
    /// as done for the streak.
    func completeHabit(habitId: UUID, on date: Date = Date(), short: Bool = false) {
        guard let habit = profile.habits.first(where: { $0.id == habitId }) else { return }
        let day = Calendar.current.startOfDay(for: date)
        let wasCompleted = HabitsService.summary(for: habit, entries: profile.habitEntries, on: date).isCompletedToday
        guard !wasCompleted else { return }
        let doneAt = HabitEntry.completionTime(of: day, now: Date())
        if let idx = habitEntryIndex(habitId: habitId, day: day) {
            let target = profile.habitEntries[idx].isSkipped
                ? habit.targetValue ?? 1
                : HabitsService.entryTarget(profile.habitEntries[idx], habit: habit)
            profile.habitEntries[idx].value = target
            profile.habitEntries[idx].target = target
            profile.habitEntries[idx].skipped = nil
            profile.habitEntries[idx].short = short ? true : nil
            profile.habitEntries[idx].loggedAt = doneAt
        } else {
            let target = habit.targetValue ?? 1
            profile.habitEntries.append(HabitEntry(
                habitId: habitId, date: day, value: target, target: target, loggedAt: doneAt, short: short ? true : nil
            ))
        }
        save()
        registerHabitCompletionCelebration(habit: habit, wasCompleted: wasCompleted, on: date)
        Task { await rescheduleHabitReminders() }
    }

    /// A corrected count keeps its done time only while it still meets
    /// the target; one that newly reaches it today is done now.
    private func syncLoggedAt(at index: Int) {
        let entry = profile.habitEntries[index]
        profile.habitEntries[index].loggedAt = entry.value >= (entry.target ?? 1)
            ? entry.loggedAt ?? HabitEntry.completionTime(of: entry.date, now: Date())
            : nil
    }

    /// The day's one entry for the habit. A CloudKit race can leave two;
    /// they collapse into the first at the highest value — the one the
    /// summary shows — so an edit acts on what the user sees.
    private func habitEntryIndex(habitId: UUID, day: Date) -> Int? {
        let indices = profile.habitEntries.indices.filter {
            profile.habitEntries[$0].habitId == habitId
                && Calendar.current.isDate(profile.habitEntries[$0].date, inSameDayAs: day)
        }
        guard let first = indices.first else { return nil }
        guard indices.count > 1 else { return first }
        if let best = indices.max(by: { profile.habitEntries[$0].value < profile.habitEntries[$1].value }) {
            profile.habitEntries[first].value = profile.habitEntries[best].value
            profile.habitEntries[first].target = profile.habitEntries[best].target
            profile.habitEntries[first].loggedAt = profile.habitEntries[best].loggedAt ?? profile.habitEntries[first].loggedAt
            profile.habitEntries[first].short = profile.habitEntries[best].short
            profile.habitEntries[first].skipped = profile.habitEntries[best].skipped
        }
        for index in indices.dropFirst().reversed() {
            profile.habitEntries.remove(at: index)
        }
        return first
    }

    // MARK: - Health workout types

    /// Saves the type picked for an Apple Health workout; nil goes back to
    /// the type Health recorded.
    func setWorkoutType(_ activity: CardioActivity?, forHealthWorkout workoutID: UUID) {
        profile.workoutTypeOverrides = WorkoutTypeOverrideStore.setting(
            activity, for: workoutID, in: profile.workoutTypeOverrides
        )
        save()
    }

    /// Moves picks an older build kept on this device into the synced
    /// profile, where a pick made since wins. The device copy goes only
    /// once the profile is on disk; a failed save retries next time.
    func adoptLegacyWorkoutTypeOverrides() {
        guard let legacy = WorkoutTypeOverrideStore.legacy() else { return }
        profile.workoutTypeOverrides.merge(legacy) { synced, _ in synced }
        flushPendingSave()
        guard !profileNeedsSave else { return }
        WorkoutTypeOverrideStore.deleteLegacy()
    }

    // MARK: - Supplements

    /// Adds the supplement, or replaces the one with its id.
    func saveSupplement(_ supplement: Supplement) {
        if let index = profile.supplements.firstIndex(where: { $0.id == supplement.id }) {
            profile.supplements[index] = supplement
        } else {
            profile.supplements.append(supplement)
        }
        save()
        rescheduleSupplementReminders()
    }

    /// Saves several edited supplements in one pass, as when the day
    /// plan moves them all at once.
    func saveSupplements(_ supplements: [Supplement]) {
        for supplement in supplements {
            if let index = profile.supplements.firstIndex(where: { $0.id == supplement.id }) {
                profile.supplements[index] = supplement
            } else {
                profile.supplements.append(supplement)
            }
        }
        save()
        rescheduleSupplementReminders()
    }

    /// Saves moment times that moved with a meal or workout reminder.
    /// No reschedule: the reminder pass that resolved them is running.
    func storeResolvedSupplementTimes(_ times: SupplementPlanEngine.Times) {
        let resolved = SupplementPlanEngine.resolvingTimes(profile.supplements, times: times)
        guard resolved != profile.supplements else { return }
        profile.supplements = resolved
        save()
    }

    /// Saves the facts that personalise supplement advice and warnings.
    func saveHealthFacts(_ facts: HealthFacts) {
        profile.healthFacts = facts
        save()
    }

    func deleteSupplement(id: UUID) {
        profile.supplements.removeAll { $0.id == id }
        save()
        rescheduleSupplementReminders()
    }

    /// Checks the supplement off for the day, or un-checks it. Taking it
    /// drops that day's reminder; un-checking brings it back.
    func toggleSupplement(id: UUID, on date: Date = Date()) {
        guard let index = profile.supplements.firstIndex(where: { $0.id == id }) else { return }
        var supplement = SupplementEngine.toggled(profile.supplements[index], on: date, calendar: .current)
        let now = Date()
        if Calendar.current.isDate(date, inSameDayAs: now) {
            let isTaken = supplement.takenDays.contains(SupplementEngine.dayKey(for: now, calendar: .current))
            supplement = isTaken
                ? SupplementRhythmEngine.recording(supplement, at: now, calendar: .current)
                : SupplementRhythmEngine.droppingToday(supplement, on: now, calendar: .current)
        }
        profile.supplements[index] = supplement
        save()
        rescheduleSupplementReminders()
    }

    /// Supplement reminders share the daily-reminder pass and namespace.
    /// Doses are re-planned after it so they fit the 64-request budget
    /// around however many supplement reminders are now pending.
    private func rescheduleSupplementReminders() {
        Task {
            await DailyReminderScheduler.reconcile(dataStore: self)
            rescheduleNotificationsIfEnabled()
        }
    }

    // MARK: - Momentum / Atlas Score

    /// Transient guard so the "perfect day" burst fires once per day per
    /// app session, not every time the user re-taps the last habit. Resets
    /// on relaunch — deliberately "you can be celebrated again tomorrow".
    @ObservationIgnored private var lastPerfectDayCelebratedKey: String?

    /// The user's current Atlas Score / level, derived from stored profile
    /// state. Cheap arithmetic, safe to read from a view body.
    var momentum: MomentumEngine.Snapshot { momentumSnapshot(on: Date()) }

    /// The Atlas Score as of `day`: points banked count as "today" only
    /// on the day they were awarded. Views pass their day so a card
    /// left on screen past midnight redraws without a profile write.
    func momentumSnapshot(on day: Date, calendar: Calendar = .current) -> MomentumEngine.Snapshot {
        let earnedToday = (profile.lastMomentumAwardDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false)
            ? profile.momentumAwardedToday
            : 0
        return MomentumEngine.snapshot(score: profile.atlasScore, todayEarned: earnedToday)
    }

    /// Longest running day streak across active habits, with the same
    /// freeze and pause days Habits and Progress count, so Siri reads the
    /// streak the app shows. Weekly habits count weeks, so they stay out.
    var currentHabitStreak: Int {
        activeHabits
            .filter { !$0.schedule.countsStreakInWeeks }
            .map {
                HabitsService.summary(
                    for: $0, entries: profile.habitEntries, frozenDayKeys: profile.streakFreezeDays, pausedDayKeys: pausedDayKeys
                ).currentStreak
            }
            .max() ?? 0
    }

    /// Best all-time day streak across active habits — feeds the habit-streak
    /// achievements (which unlock once, so the all-time best is what counts).
    /// Weekly habits count weeks, so they stay out of this day count.
    var bestHabitStreak: Int {
        activeHabits.filter { !$0.schedule.countsStreakInWeeks }.reduce(0) { best, habit in
            max(best, HabitsService.summary(
                for: habit, entries: profile.habitEntries, frozenDayKeys: profile.streakFreezeDays, pausedDayKeys: pausedDayKeys
            ).bestStreak)
        }
    }

    /// Count of completed habit-days across all habits: a countable habit
    /// counts only on days it reached its target, and duplicate rows for
    /// one day count once.
    var totalHabitCompletions: Int {
        profile.habits.reduce(0) { total, habit in
            total + HabitsService.summary(for: habit, entries: profile.habitEntries).totalCompletedDays
        }
    }

    /// True when every habit due today is completed (and at least one was
    /// due). Drives the "perfect day" celebration + achievement.
    func allHabitsDoneToday(on date: Date = Date()) -> Bool {
        // The summary's due flag, not the schedule's: a times-per-week
        // habit that met its target stops holding the perfect day open.
        let due = activeHabits
            .map { HabitsService.summary(for: $0, entries: profile.habitEntries, on: date) }
            .filter(\.isDueToday)
        guard !due.isEmpty else { return false }
        return due.allSatisfy(\.isCompletedToday)
    }

    /// Fires the habit-completion celebration on the not-complete → complete
    /// transition only. The bigger "perfect day" burst fires the first time
    /// a day's full slate is cleared (guarded so re-toggling doesn't spam it).
    /// Back-filling a past day records it quietly: the burst and the
    /// perfect-day moment belong to the day being lived.
    private func registerHabitCompletionCelebration(habit: Habit, wasCompleted: Bool, on date: Date) {
        guard !isEphemeral, !wasCompleted else { return }
        let nowCompleted = HabitsService.summary(for: habit, entries: profile.habitEntries, on: date).isCompletedToday
        guard nowCompleted else { return }
        // The chip leaves the completing tap's haptic to this, so a
        // backfilled day gets the tick too, just not the celebration.
        Haptics.success()
        guard Calendar.current.isDateInToday(date) else { return }

        let dayKey = DayKey.unpadded(date, calendar: .current)
        let isFreshPerfectDay = allHabitsDoneToday(on: date) && lastPerfectDayCelebratedKey != dayKey
        if isFreshPerfectDay { lastPerfectDayCelebratedKey = dayKey }

        CelebrationCenter.shared.celebrate(
            .habitComplete(tintHex: habit.tintHex, allHabitsDone: isFreshPerfectDay)
        )
    }

    /// Banks today's earned Atlas Score points, idempotently. Recomputes
    /// today's points and banks only the increase over what today already
    /// earned, so a CloudKit pull or a habit toggled off/on can't
    /// double-count or roll the score back. Routes a level-up to
    /// `CelebrationCenter` unless `celebratesLevelUp` is off, for a caller
    /// that shows it itself. Never calls `save()` — the in-flight debounced
    /// save persists these mutations (calling save would recurse through
    /// `scheduleAchievementCheck`).
    private func accrueMomentumIfNeeded(celebratesLevelUp: Bool = true) {
        guard !isEphemeral else { return }
        let today = Calendar.current.startOfDay(for: Date())

        let ledgerIsToday = profile.lastMomentumAwardDay.map {
            Calendar.current.isDate($0, inSameDayAs: today)
        } ?? false
        if !ledgerIsToday {
            profile.lastMomentumAwardDay = today
            profile.momentumAwardedToday = 0
        }

        let earnedToday = MomentumEngine.dailyPoints(momentumInputs(), closedDayScore: closedDayScore(on: today))
        guard earnedToday > profile.momentumAwardedToday else {
            recordMomentumHistory(on: today)
            return
        }

        let delta = earnedToday - profile.momentumAwardedToday
        let previousLevel = MomentumEngine.level(for: profile.atlasScore)
        profile.momentumAwardedToday = earnedToday
        profile.atlasScore += delta
        let newLevel = MomentumEngine.level(for: profile.atlasScore)
        if newLevel > previousLevel {
            profile.atlasLevel = newLevel
            if celebratesLevelUp {
                CelebrationCenter.shared.celebrate(
                    .levelUp(level: newLevel, tier: .forLevel(newLevel))
                )
            }
        } else {
            profile.atlasLevel = max(profile.atlasLevel, newLevel)
        }
        recordMomentumHistory(on: today)
    }

    /// Banks a just-closed day's result at once, so the result page can
    /// tell whether it crossed a level. Idempotent: the day's ledger only
    /// takes the increase. The result page shows a level it crosses, so
    /// the usual celebration stays quiet. Returns the Winday Score before
    /// and after, and the points the close's score added on its own.
    /// `bonus` adds fixed points past the daily ceiling, such as a comeback's.
    @discardableResult
    func bankClosedDay(bonus: Int = 0) -> (before: Int, after: Int, closeAdded: Int) {
        let before = profile.atlasScore
        accrueMomentumIfNeeded(celebratesLevelUp: false)
        addBonus(bonus)
        if profile.atlasScore != before { save() }
        let today = Calendar.current.startOfDay(for: Date())
        let inputs = momentumInputs()
        let withClose = MomentumEngine.dailyPoints(inputs, closedDayScore: closedDayScore(on: today))
        let withoutClose = MomentumEngine.dailyPoints(inputs)
        let closeAdded = min(profile.atlasScore - before, max(0, withClose - withoutClose))
        return (before, profile.atlasScore, closeAdded)
    }

    /// Points outside the daily ceiling; the caller keeps them to once.
    private func addBonus(_ points: Int) {
        guard points > 0, !isEphemeral else { return }
        profile.atlasScore += points
        profile.atlasLevel = max(profile.atlasLevel, MomentumEngine.level(for: profile.atlasScore))
        recordMomentumHistory(on: Calendar.current.startOfDay(for: Date()))
    }

    /// Today's result once the day was closed with a score.
    private func closedDayScore(on day: Date) -> Int? {
        guard let result = WinsJournalStore.shared.day(on: day)?.dayResult, result.closedAt != nil else { return nil }
        return result.score
    }

    private func momentumInputs() -> MomentumEngine.Inputs {
        let dueHabits = activeHabits
            .map { HabitsService.summary(for: $0, entries: profile.habitEntries) }
            .filter(\.isDueToday)
        let doneHabits = dueHabits.filter(\.isCompletedToday)
        let today = todayEntries
        return MomentumEngine.Inputs(
            habitsDone: doneHabits.count,
            habitsDue: dueHabits.count,
            doseEntriesToday: today.count,
            doseCompletedToday: today.filter(\.completed).count,
            hasNutritionTargets: profile.nutritionTargets != nil,
            mealLoggedToday: !mealEntries().isEmpty
        )
    }

    private func recordMomentumHistory(on day: Date) {
        let point = MomentumDayPoint(date: day, score: profile.atlasScore, earned: profile.momentumAwardedToday)
        if let idx = profile.momentumHistory.firstIndex(where: {
            Calendar.current.isDate($0.date, inSameDayAs: day)
        }) {
            if profile.momentumHistory[idx] != point {
                profile.momentumHistory[idx] = point
            }
        } else {
            profile.momentumHistory.append(point)
            if profile.momentumHistory.count > 120 {
                profile.momentumHistory.removeFirst(profile.momentumHistory.count - 120)
            }
        }
    }

    /// Persists the current profile state. Call after direct property mutations
    /// via bindings (e.g. settings toggles) that bypass dedicated update methods.
    func persistProfile() {
        save()
    }

    // MARK: - Notifications

    /// Latest scheduling outcome so the UI can surface dropped reminders.
    /// `nil` means notifications haven't been scheduled this session yet.
    var notificationReport: ScheduleReport? {
        let report = NotificationService.shared.lastReport
        return report.requested == 0 && report.scheduled == 0 ? nil : report
    }

    /// Names of active protocols whose reminders were partially or fully dropped
    /// in the most recent reschedule. Empty when everything fit under the limit.
    var droppedReminderProtocolNames: [String] {
        let dropped = NotificationService.shared.lastReport.droppedProtocolIDs
        guard !dropped.isEmpty else { return [] }
        return protocols.filter { dropped.contains($0.id) }.map(\.name).sorted()
    }

    func rescheduleNotificationsIfEnabled() {
        guard profile.doseRemindersEnabled else { return }
        NotificationService.shared.scheduleNotifications(for: activeProtocols, loggedSlots: loggedDoseSlots)
    }

    /// Re-plans habit reminders, and the life reminders beside them,
    /// against the current habits and today's
    /// completions. Habit reminders are per-habit opt-in (gated on
    /// `Habit.reminderTime != nil`) rather than the global
    /// `doseRemindersEnabled` switch — setting a reminder time on a habit
    /// is already an explicit opt-in.
    func rescheduleHabitReminders() async {
        await NotificationService.shared.scheduleHabitReminders(for: activeHabits, entries: profile.habitEntries)
        // Rides every habit re-plan (launch, foreground, edits) so a
        // reminder past the 12 scheduled ones moves up as others ring.
        await NotificationService.shared.scheduleLifeReminders(profile.lifeReminders)
        await NotificationService.shared.scheduleGoalNudges(
            goals: profile.personalGoals, logs: profile.personalGoalLogs,
            work: profile.workSchedule, pause: profile.routinePause,
            conditions: GoalEngine.Conditions(load: GoalEngine.Load(NowInputReader.lighterDay(dataStore: self)))
        )
        // A habit ticked off cancels its put-off reminder too.
        await DailyReminderScheduler.withdrawFinishedPutOffs(dataStore: self, calendar: .current)
        // The bedtime reminder names the before-bed habits still open.
        await BedtimeReminderScheduler.reconcile(dataStore: self)
    }

    // MARK: - Persistence

    private var achievementCheckPending = false

    /// Coalesced persistence quiet-period. Rapid mutations (e.g. toggling
    /// several doses in quick succession) are batched into one disk write
    /// after this many milliseconds of silence. Widget + Watch sync run on
    /// the same cadence so they get one write instead of N.
    private static let saveDebounceMs: UInt64 = 350

    @ObservationIgnored private var pendingSaveTask: Task<Void, Never>?
    /// In-flight Spotlight reindex. Tracked so rapid mutations can
    /// cancel the previous Task before scheduling a new one — prevents
    /// out-of-order writes from overwriting the index with stale data.
    @ObservationIgnored private var reindexTask: Task<Void, Never>?

    private func save() {
        // Achievements are computed off in-memory state, not what's on disk —
        // run them immediately so the toast still feels instant.
        scheduleAchievementCheck()

        pendingSaveTask?.cancel()
        pendingSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int64(Self.saveDebounceMs)))
            guard let self, !Task.isCancelled else { return }
            // Cleared before the write so a CloudKit refresh waiting on
            // it can run once the save lands.
            self.pendingSaveTask = nil
            self.performSaveNow()
        }
    }

    /// Forces a synchronous flush of any pending save. Call from
    /// `scenePhase == .background` so the OS can suspend us safely.
    func flushPendingSave() {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        performSaveNow()
    }

    // MARK: - Entry window + backfill

    /// Cold-launch entry window. 400 days covers every synchronous
    /// render surface — Today, the calendar month, the 13-week protocol
    /// detail, and streaks past a full year — while bounding the
    /// launch-path decode for long-lived accounts. Everything older
    /// arrives via `scheduleEntryBackfill` immediately after init, so
    /// exports and lifetime totals still see the full history.
    static let recentEntryWindowDays = 400

    static func recentEntryWindowStart(now: Date = Date()) -> Date {
        Calendar.current.date(
            byAdding: .day, value: -recentEntryWindowDays,
            to: Calendar.current.startOfDay(for: now)
        ) ?? now
    }

    @ObservationIgnored private var entryBackfillTask: Task<Void, Never>?
    @ObservationIgnored private var legacyPausesAwaitingBackfill: Set<UUID> = []

    /// Hydrates entries older than the launch window. High priority —
    /// the sooner the tail lands, the smaller the window in which a
    /// lifetime stat or an export could read a partial history.
    private func scheduleEntryBackfill(before cutoff: Date) {
        entryBackfillTask?.cancel()
        entryBackfillTask = Task(priority: .userInitiated) { @MainActor [weak self] in
            guard let self, !Task.isCancelled, !self.isEphemeral else { return }
            let older = self.repo.loadEntries(before: cutoff, resolvingFrom: self.entryPeptideIndex)
            guard !older.isEmpty, !Task.isCancelled, !self.isEphemeral else { return }
            let known = Set(self.entries.map(\.id))
            let missing = older.filter {
                !known.contains($0.id) && !self.pendingProtocolDeletions.contains($0.protocolId)
            }
            guard !missing.isEmpty else { return }
            // Append-only merge: the backfill by construction holds only
            // rows outside the in-memory window, so nothing the user
            // touched since launch can be overwritten.
            //
            // These rows are already on disk — that's where they came
            // from — so the append must not mark `entries` dirty and
            // drag the whole history back through the next upsert. Any
            // dirt that was already there is preserved.
            let wasDirty = self.entriesNeedSave
            self.entries.append(contentsOf: missing)
            self.entriesNeedSave = wasDirty
            for entry in missing { self.persistedEntries[entry.id] = entry }
            self.restampLegacyPausesAfterBackfill()
        }
    }

    /// Waits until entries older than the launch window have loaded, so
    /// a full copy of the data (a restore point) holds the whole history.
    func awaitEntryBackfill() async {
        await entryBackfillTask?.value
    }

    /// Test-only synchronous wait for the backfill (async by design in
    /// production).
    func awaitEntryBackfillForTesting() async {
        await awaitEntryBackfill()
    }

    private func performSaveNow() {
        // Ephemeral mode (screenshot capture) — never write to disk.
        // The demo state lives entirely in memory and dies when the
        // user flips the toggle off + reloadFromDisk restores the
        // real data.
        guard !isEphemeral else { return }

        // Upsert + explicit-delete pattern. Previously this called
        // saveProtocols(self.protocols) / saveEntries(self.entries)
        // which used a "delete-everything-not-in-input" diff. When
        // CloudKit delivered a remote insert between the last
        // reloadFromDisk and now, that row was absent from the local
        // arrays and would be silently deleted (and the deletion
        // propagated back to CloudKit). Explicit deletion tracking
        // closes that window: only IDs that DataStore actually
        // intended to remove are deleted.
        // Nothing changed since the last successful save — most often a
        // background transition on an untouched app. Returning here also
        // skips the widget-timeline reload below, which the OS budgets.
        guard protocolsNeedSave || entriesNeedSave || profileNeedsSave
                || !pendingProtocolDeletions.isEmpty || !pendingEntryDeletions.isEmpty
        else { return }

        repo.beginSaveBatch()
        if protocolsNeedSave || entriesNeedSave { dropProtocolsDeletedElsewhere() }
        if protocolsNeedSave { repo.upsertProtocols(protocols) }
        if entriesNeedSave {
            let deletedElsewhere = repo.upsertEntries(entriesChangedSinceSave)
            if !deletedElsewhere.isEmpty { entries.removeAll { deletedElsewhere.contains($0.id) } }
        }
        for id in pendingProtocolDeletions {
            repo.deleteProtocol(id: id)
            // Includes rows outside the in-memory window or synced in
            // since the last load, which the explicit ids miss.
            repo.deleteEntries(protocolId: id)
        }
        if !pendingEntryDeletions.isEmpty {
            // A regenerated dose reuses its slot's id; a row still in
            // memory is never deleted.
            let liveIDs = Set(entries.map(\.id))
            repo.deleteEntries(ids: pendingEntryDeletions.subtracting(liveIDs))
        }
        if profileNeedsSave {
            if persistedProfile == nil, let stored = repo.loadProfile() {
                // Launch found no profile row, but CloudKit has imported
                // the account's since: merge this device's fresh profile
                // into it instead of overwriting the user's history.
                profile = ProfileMergeEngine.reconcile(profile, with: stored)
            }
            repo.saveProfile(profile, since: persistedProfile)
        }

        // Surface a banner if any commit in this batch failed — a
        // disk-full / locked-store save would otherwise drop the
        // user's latest change with no visible signal. Clear the
        // banner once a save succeeds, but never clobber the more
        // serious init-time "Storage unavailable" messages.
        if repo.commitDidFail {
            lastError = Self.saveFailureMessage
            // Persistence failed — the in-memory state is ahead of the
            // store. Do NOT push it to the widget/Watch projections: after
            // a relaunch the app reloads the older persisted state, and a
            // projection written now would show "completed" for a dose the
            // source of truth never recorded. The banner above tells the
            // user; the projections keep their last-good snapshot.
            return
        }
        // Committed — everything in memory is now on disk. Deletions are
        // drained here rather than above so a failed batch re-attempts
        // them too; deleting an already-deleted row is a no-op.
        protocolsNeedSave = false
        markEntriesPersisted()
        profileNeedsSave = false
        persistedProfile = profile
        pendingProtocolDeletions.removeAll()
        pendingEntryDeletions.removeAll()

        if lastError == Self.saveFailureMessage {
            lastError = nil
        }

        updateWidgetData()
        updateWatchData()
    }

    private var entriesChangedSinceSave: [ProtocolEntry] {
        entries.filter { entry in
            guard let persisted = persistedEntries[entry.id] else { return true }
            return !persisted.storesSameRow(as: entry)
        }
    }

    private func markEntriesPersisted() {
        entriesNeedSave = false
        persistedEntries = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    /// A protocol another device deleted, whose CloudKit import landed
    /// before this device reloaded, leaves memory here instead of being
    /// re-inserted (with today's doses) by this save.
    private func dropProtocolsDeletedElsewhere() {
        let deletedElsewhere = repo.protocolIDsDeletedElsewhere(among: Set(protocols.map(\.id)))
        guard !deletedElsewhere.isEmpty else { return }
        protocols.removeAll { deletedElsewhere.contains($0.id) }
        entries.removeAll { deletedElsewhere.contains($0.protocolId) }
    }

    /// Banner copy for a transient live-save failure. Kept as a
    /// constant so `performSaveNow` can both set and clear exactly
    /// this message without disturbing other `lastError` states.
    static let saveFailureMessage = String(localized: "Couldn't save your latest changes — your device may be low on storage.")

    // MARK: - Ephemeral / screenshot mode

    /// Swaps the in-memory state for a demo seed and locks writes
    /// so user data on disk stays untouched. Called by
    /// `ScreenshotMode` on every cold launch where the flag is on.
    ///
    /// Bumps `cacheVersion` so every derived metric (streak,
    /// weeklyCompletion, topInsightCategory) recomputes against the new
    /// state on the next read — without the bump, cached values
    /// from before the swap would survive and the screenshots
    /// would render with stale stats.
    func enterEphemeralMode(
        profile newProfile: UserProfile,
        protocols newProtocols: [PeptideProtocol],
        entries newEntries: [ProtocolEntry]
    ) {
        isEphemeral = true
        // A late-landing backfill would append real history on top of
        // the demo seed mid-screenshot.
        entryBackfillTask?.cancel()
        self.profile = newProfile
        self.protocols = newProtocols
        self.entries = newEntries
        cacheVersion &+= 1
        widgetWorkouts = nil
        // Refresh widget + watch surfaces so the lock-screen
        // accessory + Watch Today page render the demo numbers
        // for the screenshots. Safe to call even though
        // `performSaveNow` is gated — these accessory updaters
        // are independent of the JSON sidecars.
        updateWidgetData()
        updateWatchData()
    }

    /// Drops the ephemeral lock and reloads real data from disk
    /// so the user is back to where they left off before the
    /// screenshot session.
    func exitEphemeralMode() {
        isEphemeral = false
        reloadFromDisk()
    }

    /// Builds a snapshot via `WidgetSnapshotBuilder` and pushes it through
    /// the persistence + WidgetCenter side effects. The pure transform
    /// lives in the builder so a snapshot regression is testable without
    /// standing up `DataStore` + `PersistenceService`. Nutrition is
    /// pulled live from the profile so the nutrition widget reflects
    /// the same numbers the Meals tab shows.
    #if DEBUG
    /// Test-only observability: bumped every time a projection push
    /// actually runs, so tests can assert the widget/Watch surfaces were
    /// (or were not) updated without reaching into the App Group
    /// container or a live WCSession.
    @ObservationIgnored private(set) var widgetUpdateCountForTesting = 0
    @ObservationIgnored private(set) var watchUpdateCountForTesting = 0
    #endif
    /// The payload last written to the App Group container.
    @ObservationIgnored private var lastWidgetData: WidgetData?
    @ObservationIgnored private var widgetWorkouts: [WorkoutSession]?
    /// Today's meal and workout times from the last widget update, which
    /// the Watch push carries too: its complications rotate on the same
    /// times without the Now input being read twice.
    @ObservationIgnored private var widgetDayPlan: WidgetDayPlan?

    /// Last recovery + sleep glance pushed to the Watch. HealthKit is
    /// async-only and `updateWatchData()` is sync, so the snapshot is
    /// cached here and carried on every push until the next refresh.
    /// Seeded from the last push so a save at launch doesn't blank it.
    @ObservationIgnored private var watchVitals: WatchVitalsSnapshot? = WatchSyncService.lastWrittenVitals()

    /// Re-reads HRV, resting heart rate and last night's sleep, then
    /// pushes them to the Watch. Runs on app activation and when Health
    /// is connected or disconnected.
    func refreshWatchVitals() async {
        guard profile.healthConnected else {
            guard watchVitals != nil else { return }
            watchVitals = nil
            updateWatchData()
            return
        }
        // A locked device answers every Health read with nothing. Keeping
        // the last snapshot lets the Watch age it out via `measuredAt`
        // instead of losing today's Recovery to an unreadable store.
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        let vitals = await Self.buildWatchVitals(sleepTargetHours: RecoveryScoreEngine.sleepTargetHours(profile.workSchedule))
        guard profile.healthConnected, let vitals else { return }
        watchVitals = vitals
        updateWatchData()
    }

    /// Biological Age last pushed to the Watch, carried on every push like
    /// `watchVitals`. Seeded from the last push so a save at launch doesn't
    /// blank it.
    @ObservationIgnored private var watchBiologicalAge: WatchBiologicalAgeSnapshot? = WatchSyncService.lastWrittenBiologicalAge()
    /// The day activation last resolved Biological Age for the Watch. Its
    /// inputs are 30-day medians, so once a day keeps the wrist current;
    /// the Biology tab publishes every estimate it resolves in between.
    @ObservationIgnored private var lastBiologicalAgeRefresh: Date?
    /// What the last refresh resolved from, so a Profile edit to age, sex,
    /// height, weight or labs re-resolves instead of waiting for tomorrow.
    @ObservationIgnored private var biologicalAgeInputs: Int?
    /// The energy curve last sent to the Watch.
    @ObservationIgnored private var watchEnergy: EnergyWidgetSnapshot?

    /// Biological Age from the profile and Health, as the Biology tab
    /// shows it.
    func resolveBiologicalAge(isPro: Bool) async -> BioAgeStateResolver.Resolved {
        // The weight Today's targets use: a weigh-in from the last 30
        // days, else the stored weight, never a months-old weigh-in.
        let latestWeight = LifestyleDataLogic.currentBodyMetrics(profile).weightKg
        return await BioAgeStateResolver.resolve(
            chronologicalAge: profile.bodyMetrics.age,
            sex: profile.bodyMetrics.sex,
            bodyMassIndex: BiologicalAgeEngine.bodyMassIndex(
                weightKg: latestWeight,
                heightCm: profile.bodyMetrics.heightCm
            ),
            weightHistory: profile.weightHistory,
            labHistory: profile.labHistory,
            healthConnected: profile.healthConnected,
            isPro: isPro
        )
    }

    /// Hands the Watch a resolved Biological Age. Only a ready estimate
    /// goes out; locked, needs-age and building clear it from the wrist.
    func publishBiologicalAge(_ resolved: BioAgeStateResolver.Resolved) {
        let snapshot = BioAgeStateResolver.watchSnapshot(for: resolved)
        guard snapshot != watchBiologicalAge else { return }
        watchBiologicalAge = snapshot
        updateWatchData()
    }

    private func refreshWatchBiologicalAge(now: Date, force: Bool = false) async {
        if !force, let last = lastBiologicalAgeRefresh, Calendar.current.isDate(last, inSameDayAs: now) { return }
        lastBiologicalAgeRefresh = now
        biologicalAgeInputs = biologicalAgeInputFingerprint()
        let resolved = await resolveBiologicalAge(isPro: await StoreService.shared.resolvedProStatus())
        publishBiologicalAge(resolved)
    }

    private func biologicalAgeInputFingerprint() -> Int {
        var hasher = Hasher()
        hasher.combine(LifestyleDataLogic.currentBodyMetrics(profile))
        hasher.combine(profile.labHistory.count)
        hasher.combine(profile.healthConnected)
        return hasher.finalize()
    }

    /// Re-resolves the Watch estimate when its profile inputs changed
    /// since the last refresh. Called on every Watch push, so it stays a
    /// cheap comparison until something actually changed.
    private func refreshWatchBiologicalAgeIfInputsChanged() {
        guard let known = biologicalAgeInputs else { return }
        let current = biologicalAgeInputFingerprint()
        guard current != known else { return }
        biologicalAgeInputs = current
        Task { await refreshWatchBiologicalAge(now: .now, force: true) }
    }

    private static func buildWatchVitals(sleepTargetHours: Double) async -> WatchVitalsSnapshot? {
        let kit = HealthKitService.shared
        async let recentHRV = kit.averageHRV(days: 3)
        async let baseHRV = kit.averageHRV(days: 30)
        async let recentRHR = kit.averageRestingHeartRate(days: 3)
        async let baseRHR = kit.averageRestingHeartRate(days: 30)
        async let segments = kit.recentSleepSegments()
        async let nightlyVitals = kit.nightlyVitals()
        // The Watch labels these "Resting" / "HRV" like the iPhone, so it
        // shows the same latest daily reading; the 3-day means above feed
        // Recovery only.
        async let latestRHR = kit.latestRestingHeartRate()
        async let latestHRV = kit.latestHRV()

        let hrv = await recentHRV
        let hrvBaseline = await baseHRV
        let rhr = await recentRHR
        let rhrBaseline = await baseRHR
        let night = SleepScoreEngine.lastNight(from: await segments, now: Date())
        let sleepHours = night.map { $0.asleep / 3600 }

        // Same inputs `HeroMetricSnapshot.build` uses, so the wrist and
        // the iPhone's Today screen show the same Recovery number.
        let recovery = RecoveryScoreEngine.score(inputs: .init(
            recentHRV: hrv,
            baselineHRV: hrvBaseline,
            recentRHR: rhr,
            baselineRHR: rhrBaseline,
            lastSleepHours: sleepHours,
            sleepTargetHours: sleepTargetHours,
            strainSignals: await nightlyVitals?.strainSignals ?? []
        ))
        let sleep = night.map { night in
            WatchSleepSnapshot(
                score: SleepScoreEngine.score(night, targetHours: sleepTargetHours),
                start: night.start,
                end: night.end,
                deepMinutes: Int((night.deep / 60).rounded()),
                coreMinutes: Int((night.core / 60).rounded()),
                remMinutes: Int((night.rem / 60).rounded()),
                unspecifiedMinutes: Int((night.unspecified / 60).rounded()),
                awakeMinutes: Int((night.awake / 60).rounded())
            )
        }
        let restingNow = await latestRHR
        let hrvNow = await latestHRV
        // Every async let is settled before this call: it runs its own
        // Health reads.
        let stress = await StressService.shared.today().current.map {
            WatchStressSnapshot(level: $0.level, zone: $0.zone.rawValue, at: $0.at)
        }
        let snapshot = WatchVitalsSnapshot(
            recoveryScore: recovery?.value,
            restingHeartRate: restingNow.map { Int($0.rounded()) },
            restingHeartRateBaseline: rhrBaseline.map { Int($0.rounded()) },
            hrv: hrvNow.map { Int($0.rounded()) },
            hrvBaseline: hrvBaseline.map { Int($0.rounded()) },
            sleep: sleep,
            measuredAt: Date(),
            stress: stress
        )
        let hasAnything = snapshot.recoveryScore != nil
            || snapshot.restingHeartRate != nil
            || snapshot.hrv != nil
            || sleep != nil
        return hasAnything ? snapshot : nil
    }

    /// Republishes the Now widget, and the other widgets and the Watch
    /// when the day plan moved, after a source outside `DataStore`
    /// changed: the reminder times, the evening close, a fast, the fridge.
    func refreshDayPlanSurfaces() {
        let plan = NowWidgetPublisher.shared.refresh(from: self).map { WidgetSnapshotBuilder.dayPlan(from: $0) }
        guard plan != widgetDayPlan else { return }
        updateWidgetData()
        updateWatchData()
    }

    private func updateWidgetData() {
        #if DEBUG
        widgetUpdateCountForTesting += 1
        #endif
        // Ahead of the redundancy check: the Now plan reads the evening
        // close, the reminder times and the fridge too, so it can move
        // while this payload stays the same.
        widgetDayPlan = NowWidgetPublisher.shared.refresh(from: self).map { WidgetSnapshotBuilder.dayPlan(from: $0) }
        RoutineQuickLog.publishHabits(activeHabits)
        let data = WidgetSnapshotBuilder.build(
            today: todayEntries,
            hasActiveProtocol: !activeProtocols.isEmpty,
            consumption: LifestyleDataLogic.consumption(in: profile, for: Date()),
            targets: nutritionTargets(on: Date()),
            breakdown: LifestyleDataLogic.mealsByCategory(in: profile, for: Date()),
            workouts: recentWidgetWorkouts(),
            activeWorkout: WorkoutSessionService.shared.activeSession,
            unit: profile.bodyMetrics.unit,
            dayPlan: widgetDayPlan
        )
        if let lastWidgetData, data.isRedundant(after: lastWidgetData) { return }
        // Remembered only once written: a failed write must not make the
        // next identical payload look like a no-op.
        guard PersistenceService.shared.updateWidgetData(data) else { return }
        lastWidgetData = data
        for kind in WidgetData.readerKinds {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }

    /// Newest-first and bounded: 30 sessions covers the current week plus
    /// the last finished workout for any user. Cached because most widget
    /// pushes follow dose and meal saves that leave workouts untouched;
    /// `refreshTrainingGlanceables` drops the cache after workout writes.
    /// The builder filters the in-progress session out.
    private func recentWidgetWorkouts() -> [WorkoutSession] {
        if let widgetWorkouts { return widgetWorkouts }
        let loaded = repo.loadWorkoutSessions(limit: 30)
        widgetWorkouts = loaded
        return loaded
    }

    /// Pushes a snapshot through `WatchSyncService`. Math (compliance
    /// fraction, lifetime total) is delegated to `EntryAnalytics` so the
    /// definitions are shared with any future watch / widget / share-card
    /// surface that needs the same numbers.
    private func updateWatchData() {
        #if DEBUG
        watchUpdateCountForTesting += 1
        #endif
        refreshWatchBiologicalAgeIfInputsChanged()
        // Surface the same stats the Stats page on the watch reads —
        // streak, week compliance, total logged — plus the Atlas Score
        // and today's health/training habit split for the Watch
        // complications. The watch carries every field forward as an
        // optional so an older phone build (without these in the JSON)
        // still decodes cleanly.
        let snap = momentum
        let trainingPlan = WatchWorkoutSnapshotBuilder.trainingPlan(WorkoutSessionService.shared.lighterDay)
        watchTrainingPlan = trainingPlan
        // Due as Today and the Habits tab judge it: a times-per-week habit
        // whose week is already met drops out instead of showing as open.
        let summaries = Dictionary(activeHabits.map {
            ($0.id, HabitsService.summary(
                for: $0, entries: profile.habitEntries, frozenDayKeys: profile.streakFreezeDays, pausedDayKeys: pausedDayKeys
            ))
        }, uniquingKeysWith: { first, _ in first })
        let dueHabits = activeHabits.filter { summaries[$0.id]?.isDueToday == true }
        // The Watch has two habit rings, so every non-training category
        // (mindfulness, learning, productivity, custom) rides on the first.
        let healthDue = dueHabits.filter { $0.category != .fitness }
        let trainingDue = dueHabits.filter { $0.category == .fitness }
        func isDone(_ habit: Habit) -> Bool {
            summaries[habit.id]?.isCompletedToday == true
        }
        WatchSyncService.shared.updateWatchData(
            entries: entries,
            protocols: protocols,
            currentStreak: currentStreak,
            weeklyCompliance: EntryAnalytics.weeklyComplianceFraction(in: entries, protocols: protocols),
            totalDosesLogged: EntryAnalytics.totalDosesLogged(in: entries),
            nutrition: nutritionSnapshotForWatch(),
            atlasScore: snap.score,
            atlasLevel: snap.level,
            atlasTier: snap.tier.rawValue,
            atlasProgress: snap.progressInLevel,
            atlasTodayEarned: snap.todayEarned,
            healthHabitsDone: healthDue.filter(isDone).count,
            healthHabitsTotal: healthDue.count,
            trainingHabitsDone: trainingDue.filter(isDone).count,
            trainingHabitsTotal: trainingDue.count,
            measurementUnit: profile.bodyMetrics.unit.rawValue,
            healthConnected: profile.healthConnected,
            vitals: watchVitals.map { snapshot in
                var vitals = snapshot
                vitals.trainingPlan = trainingPlan
                return vitals
            },
            workout: watchWorkout,
            training: WatchWorkoutSnapshotBuilder.training(from: recentWidgetWorkouts()),
            hapticsEnabled: profile.hapticFeedbackEnabled,
            biologicalAge: watchBiologicalAge,
            dayPlan: widgetDayPlan,
            // Until Today computes energy after a relaunch, the widget's
            // stored curve stands in, so this push doesn't wipe the Watch's.
            energy: watchEnergy ?? EnergyWidgetPublisher.storedToday()
        )
    }

    /// Hands the Watch today's energy curve, but only when it tells a new
    /// story (`EnergyWidgetPublisher.isClose`): each push that changes it
    /// reloads the complications, which watchOS budgets.
    /// At most one complication reload an hour for an unchanged curve.
    static let watchEnergyRefresh: TimeInterval = 60 * 60

    func updateWatchEnergy(_ day: BodyEnergyEngine.Day?, now: Date = Date()) {
        let snapshot = day.map { EnergyWidgetPublisher.snapshot($0, now: now) }
        switch (watchEnergy, snapshot) {
        case (nil, nil): return
        // A close curve is skipped, but not past `watchEnergyRefresh`: the
        // complication marks a reading older than 90 min as an estimate, and
        // a re-measured curve should clear that mark.
        case let (stored?, fresh?) where EnergyWidgetPublisher.isClose(stored, fresh)
            && now.timeIntervalSince(stored.updated) < Self.watchEnergyRefresh: return
        default: break
        }
        watchEnergy = snapshot
        updateWatchData()
    }

    /// Build the compact nutrition snapshot the Watch app renders.
    /// Returns nil when the user has no nutrition targets and no
    /// meal-logging streak — there's nothing meaningful to show,
    /// and a nil keeps the Watch UI from displaying empty rings.
    private func nutritionSnapshotForWatch() -> WatchNutritionSnapshot? {
        let consumption = LifestyleDataLogic.consumption(in: profile, for: Date())
        let streak = LifestyleDataLogic.mealLoggingStreak(in: profile)
        let entryCount = LifestyleDataLogic.mealEntries(in: profile, for: Date()).count
        let targets = nutritionTargets(on: Date())

        // Suppress the page only when there's truly nothing to read.
        // A user who logged a zero-calorie entry (rare, but possible
        // — black coffee with manual macro override) still gets the
        // page so the entry count signals "I logged something".
        let nothingToShow =
            targets == nil
            && consumption.caloriesKcal == 0
            && streak == 0
            && entryCount == 0
        guard !nothingToShow else { return nil }

        return WatchNutritionSnapshot(
            caloriesToday: consumption.caloriesKcal,
            calorieTarget: targets?.calories ?? 0,
            proteinToday: consumption.proteinG,
            proteinTarget: targets?.proteinG ?? 0,
            mealLoggingStreak: streak,
            mealEntriesToday: entryCount
        )
    }


    /// Achievements are stored per install while the records they count
    /// come back from iCloud, so a reinstall's first check would replay
    /// every earned unlock as a toast. Seeds silently once, after the
    /// entry backfill so lifetime totals are complete.
    private func seedAchievementsIfNeeded() {
        guard AchievementService.shared.needsSilentSeed else { return }
        let backfill = entryBackfillTask
        Task { @MainActor [weak self] in
            await backfill?.value
            guard let self, !self.isEphemeral else { return }
            AchievementService.shared.seedSilently {
                self.runAchievementChecks()
                AchievementService.shared.checkTrainingAchievements(
                    workoutCount: self.repo.workoutSessionCount(),
                    prDetected: false
                )
            }
        }
    }

    private func scheduleAchievementCheck() {
        guard !achievementCheckPending else { return }
        achievementCheckPending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.achievementCheckPending = false
            // The silent seed covers the current state; checking first
            // would toast everything it is about to absorb.
            if !AchievementService.shared.needsSilentSeed {
                self.runAchievementChecks()
            }
            // Bank today's Atlas Score from the same coalesced hook. Mutates
            // the profile in memory; the debounced save persists it.
            self.accrueMomentumIfNeeded()
        }
    }

    private func runAchievementChecks() {
        AchievementService.shared.checkAchievements(
            totalDoses: self.totalDoses,
            currentStreak: self.currentStreak,
            bestStreak: self.bestStreak,
            protocolCount: self.protocols.count,
            daysLogged: self.doseDaysLogged
        )
        // Lifestyle and habit milestones run on the same hook; every
        // unlock joins one FIFO toast queue.
        AchievementService.shared.checkLifestyleAchievements(
            mealsLogged: self.profile.mealHistory.count,
            mealStreak: self.mealLoggingStreak,
            labsLogged: self.profile.labHistory.count,
            labPanelCount: Set(self.profile.labHistory.map(\.panel)).count,
            recipesCount: self.profile.recipes.count,
            checkInsLogged: self.profile.outcomeHistory.count
        )
        AchievementService.shared.checkHabitAchievements(
            habitCount: self.activeHabits.count,
            bestHabitStreak: self.bestHabitStreak,
            totalCompletions: self.totalHabitCompletions,
            perfectDayToday: self.allHabitsDoneToday(),
            perfectWeek: HabitsService.isPerfectWeek(
                habits: self.activeHabits,
                entries: self.profile.habitEntries
            )
        )
    }

    /// Idempotent: appends today's scheduled entries for any active protocol that
    /// doesn't already have one for today. Safe to call any time the user opens
    /// the app — handles cold launch and day rollovers without duplicating.
    func regenerateTodayEntries() {
        let calendar = Calendar.current
        let existingProtocolIds = Set(
            entries.filter { calendar.isDateInToday($0.date) }.map(\.protocolId)
        )
        // Off-days (weekly schedules, every-N-days, washout) generate nothing.
        // Appending an empty list still fires `entries`' didSet, which would
        // mark the history dirty and run a full save on every activation.
        let generated = droppingSlotsLoggedElsewhere(
            activeProtocols
                .filter { !existingProtocolIds.contains($0.id) }
                .flatMap { Self.generateTodayEntries(for: $0) }
        )
        guard !generated.isEmpty else { return }
        entries.append(contentsOf: generated)
        save()
    }

    /// Called when the app becomes active. Detects calendar-day changes since the
    /// last check and regenerates today's entries when needed. Idempotent.
    func handleAppActivation(now: Date = Date()) {
        bumpVersionIfDayChanged()
        // Views keyed on `revision` ("Workout logged today") must redraw
        // the morning after even when nothing else changed, and so must
        // the Train overview's week and 7-day muscle map, keyed on
        // `trainingRevision`.
        let today = Calendar.current.startOfDay(for: now)
        if today != revisionDay {
            revisionDay = today
            revision &+= 1
            trainingRevision &+= 1
        }
        // Flip any `.active` protocols past the soft auto-complete
        // threshold to `.completed`. Runs BEFORE regenerateTodayEntries
        // so the just-completed cycles don't produce another day of
        // scheduled entries before the status change lands.
        performCycleAutoCompletion()
        regenerateTodayEntries()
        // Meals or doses logged on another device, or before a new day's
        // ledger, would otherwise wait for the next local edit to count.
        accrueMomentumIfNeeded()
        // A new day's ledger dirties the profile without saving. Left
        // that way, every CloudKit import refresh this session would wait
        // for a save that never comes.
        if profileNeedsSave && pendingSaveTask == nil && !isAwaitingCloudAccountDecision { save() }
        forgiveMissedDayIfNeeded(now: now)
        // Today, the widget and the Watch read the saved targets, so they
        // follow the estimate without waiting for the Meals view to appear.
        refreshAdaptiveTargets(asOf: now)
        // A rest day generates nothing to save, so nothing else would
        // restamp the widget and it keeps saying "Open Atlas" after the
        // user has. A no-op within the same day (`isRedundant`).
        updateWidgetData()
        refreshHealthIfDue()
        if profile.healthConnected {
            HealthKitService.shared.startObservingSampleChanges()
            // Covers Health connected after this launch; idempotent.
            ActivityRingsPublisher.shared.startBackgroundUpdates()
            Task { await ActivityRingsPublisher.shared.refresh() }
        }
        turnOffDeniedHealthWrites()
        // The unlock notification isn't delivered to a suspended app.
        retryUnreadableCustomPeptides()
        DayRolloverRefresh.schedule(after: now)
    }

    /// What the background refresh after midnight runs: the activation
    /// path, then a Watch push, which a rest day's activation (nothing
    /// generated to save, Health unreadable while locked) wouldn't send.
    /// Returns the Live Activity and reminder requests the caller must
    /// await before letting the app be suspended.
    func handleDayRollover(now: Date = Date()) -> [Task<Void, Never>] {
        handleAppActivation(now: now)
        updateWatchData()
        return reconcileDoseLiveActivities() + [refillReminders(now: now)]
    }

    /// Bedtime, fridge, prep-box and dose second rings each keep only the
    /// next ring or two, and a pause holds repeats as one-shots: all of
    /// them refill only on a re-plan. Running one after midnight keeps
    /// them ringing on a day Atlas isn't opened. A pause that just ended
    /// also brings back the weekly recap it held; otherwise the recap is
    /// left to the activation path, which reads a fresh Pro status first.
    private func refillReminders(now: Date) -> Task<Void, Never> {
        let pauseJustEnded = PauseEngine.justEnded(profile.routinePause, now: now)
        return Task {
            // A cold background launch starts with an empty tracker.
            await NotificationService.shared.reconcilePendingState()
            if pauseJustEnded {
                await replanPausedReminders()
            } else {
                await DailyReminderScheduler.reconcile(dataStore: self)
                await rescheduleHabitReminders()
                await FridgeStore.shared.reconcileReminders()
                await WeeklyPrepStore.shared.reconcileReminders()
            }
            rescheduleNotificationsIfEnabled()
        }
    }

    /// Write access can be withdrawn in Settings at any time; a toggle
    /// left on would only make every write fail in the log.
    private func turnOffDeniedHealthWrites() {
        let health = HealthKitService.shared
        if HealthSyncSettings.isNutritionEnabled, health.isNutritionWriteDenied {
            UserDefaults.standard.set(false, forKey: HealthSyncSettings.nutritionEnabledKey)
        }
        if HealthSyncSettings.isEnabled, health.isActivityWriteDenied {
            UserDefaults.standard.set(false, forKey: HealthSyncSettings.enabledKey)
        }
    }

    private func refreshHealthIfDue() {
        let now = Date()
        // Not stamped while locked, so the unlock retries the reads.
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        // Outside the throttle: one small read, and a Watch workout saved a
        // minute after the last open should quiet the reminder now.
        Task { await refreshHealthTraining(now: now) }
        scheduleRecentRunsRefresh()
        if let last = lastHealthRefresh,
           now.timeIntervalSince(last) < Self.healthRefreshInterval,
           Calendar.current.isDate(last, inSameDayAs: now) { return }
        lastHealthRefresh = now
        Task { await refreshWatchVitals() }
        Task { await refreshWatchBiologicalAge(now: now) }
        Task { await importHealthWeights() }
        Task { await refreshTodayWake(now: now) }
    }

    /// A strength workout logged on the Watch's own Workout app lands in
    /// Health only; once it shows, today's workout reminder goes quiet.
    private func refreshHealthTraining(now: Date) async {
        guard profile.healthConnected else { return }
        let calendar = Calendar.current
        let range = TodayDayEngine.dayRange(for: now, calendar: calendar)
        let sessions = repo.loadWorkoutSessions(startedBetween: range).filter { !$0.isActive }
        let trained = CardioWorkoutEngine.hasUnloggedGymWorkout(
            await HealthKitService.shared.externalWorkouts(days: 1),
            sessions: sessions,
            in: range
        )
        let day: Date? = trained ? calendar.startOfDay(for: now) : nil
        guard day != healthTrainedDay else { return }
        healthTrainedDay = day
        NowWidgetPublisher.shared.setNeedsRefresh(from: self)
        await DailyReminderScheduler.reconcile(dataStore: self)
    }

    /// Outside the throttle too: a run saved a minute ago should plan
    /// today's easy run now. Cancels the read still in flight.
    private func scheduleRecentRunsRefresh() {
        recentRunsTask?.cancel()
        recentRunsTask = Task { await refreshRecentRuns() }
    }

    /// A class was added, moved or removed: read Health's workouts again so
    /// the learned length and energy follow.
    func groupClassesDidChange() {
        scheduleRecentRunsRefresh()
    }

    /// The day's targets: the saved ones plus what a group class that day
    /// adds (`GroupClassEngine.targetBoost`). The saved targets themselves
    /// stay as they are, so adaptive targets and the weekly summary read
    /// the same figures as before.
    func nutritionTargets(on day: Date, calendar: Calendar = .current) -> NutritionTargets? {
        guard var targets = profile.nutritionTargets, let boost = groupClassBoost(on: day, calendar: calendar) else {
            return profile.nutritionTargets
        }
        targets.calories += boost.kcal
        targets.carbsG += boost.carbsG
        return targets
    }

    /// What a class on `day` adds to the targets, nil with none.
    func groupClassBoost(on day: Date, calendar: Calendar = .current) -> GroupClassEngine.Boost? {
        guard let classes = profile.trainingPreferences?.groupClasses, !classes.isEmpty else { return nil }
        return GroupClassEngine.targetBoost(
            classes, learned: groupClassLearning, on: day, weightKg: profile.bodyMetrics.weightKg, calendar: calendar
        )
    }

    private func refreshRecentRuns() async {
        let workouts: [ImportedCardioWorkout]
        var healthRead = true
        if profile.healthConnected {
            let read = await HealthKitService.shared.externalWorkoutsIfRead(days: RunPlanEngine.windowDays)
            healthRead = read != nil
            // Health may have been turned off, or a newer read started,
            // while this one waited.
            guard !Task.isCancelled, profile.healthConnected else { return }
            workouts = WorkoutTypeOverrideStore.applied(profile.workoutTypeOverrides, to: read ?? [])
            // With the user's own types, so a walk re-typed as a run counts.
            if read != nil { recordExternalWorkoutRead(workouts, now: Date(), calendar: .current) }
        } else {
            if externalWorkoutRead != nil { externalWorkoutRead = nil }
            workouts = []
        }
        // A class recorded as a ride is the class's load, not leg work twice.
        let classRead = GroupClassEngine.learn(
            profile.trainingPreferences?.groupClasses ?? [], workouts: workouts, now: Date(), calendar: .current
        )
        // A read that failed keeps what was learned.
        if healthRead, classRead.learned != groupClassLearning { groupClassLearning = classRead.learned }
        let runs = workouts.filter {
            MuscleRecoveryEngine.legLoadActivities.contains($0.activity) && !classRead.matched.contains($0.id)
        }
        let dives = workouts.filter { $0.activity == .diving }
        guard runs != recentRunsAndRides || dives != recentDives else { return }
        if runs != recentRunsAndRides { recentRunsAndRides = runs }
        let now = Date()
        let wasDiveDay = NowInputEngine.divedToday(recentDives, now: now, calendar: .current)
        if dives != recentDives { recentDives = dives }
        NowWidgetPublisher.shared.setNeedsRefresh(from: self)
        // A dive that just landed today quiets today's workout reminder.
        if NowInputEngine.divedToday(dives, now: now, calendar: .current) != wasDiveDay {
            await DailyReminderScheduler.reconcile(dataStore: self)
        }
    }

    /// Every type counts, not only runs and rides. Stored only when the
    /// days change or the last read was before today, so a re-read of
    /// the same workouts doesn't bump `revision`.
    private func recordExternalWorkoutRead(_ workouts: [ImportedCardioWorkout], now: Date, calendar: Calendar) {
        let read = ExternalWorkoutRead(workouts, at: now, calendar: calendar)
        if let stored = externalWorkoutRead, stored.sameDays(as: read), stored.isFresh(now: now, calendar: calendar) { return }
        externalWorkoutRead = read
    }

    /// Re-read with the other Health pulls: a brief wake at 3 is today's
    /// longest sleep only until the real night lands.
    private func refreshTodayWake(now: Date) async {
        guard profile.healthConnected else { return }
        let calendar = Calendar.current
        let segments = await HealthKitService.shared.recentSleepSegments()
        let night = NowInputEngine.night(endingOn: now, segments: segments, now: now, calendar: calendar)
        guard night != todayNight else { return }
        todayNight = night
        NowWidgetPublisher.shared.setNeedsRefresh(from: self)
    }

    /// Pull-to-refresh. Lands pending edits first, so the reload can't
    /// discard them or bring back a protocol whose deletion is still
    /// queued; while they can't be saved, memory stays as it is.
    func refreshFromStore() {
        flushPendingSave()
        guard !hasUnsavedChanges else { return }
        reloadFromDisk()
    }

    /// Re-pulls protocols / entries / profile from the repository so a
    /// CloudKit sync from another device shows up without an app
    /// relaunch. Falls back to the existing in-memory state if the repo
    /// returns nil for that resource. Replaces unsaved in-memory edits;
    /// user-triggered refreshes go through `refreshFromStore`.
    func reloadFromDisk() {
        // A pull can bring workouts finished, edited or deleted elsewhere,
        // which also moves each lift's last set: the memo seeds the Watch
        // catalog below and new sets in a running workout.
        workoutHistoryDidChange()
        WorkoutSessionService.shared.invalidatePreviousSetCache()
        WorkoutSessionService.shared.reconcileWithStore()
        // Same two-phase shape as init: the recent window synchronously
        // (this runs on pull-to-refresh and CloudKit pulls, where a
        // full-table decode would jank the refresh gesture), the tail
        // backfilled immediately after.
        let entryWindowStart = Self.recentEntryWindowStart()
        protocols = repo.loadProtocols()
        entries = repo.loadEntries(onOrAfter: entryWindowStart, resolvingFrom: entryPeptideIndex)
        if repo.entryCount() > entries.count {
            scheduleEntryBackfill(before: entryWindowStart)
        }
        let saved = repo.loadProfile()
        persistedProfile = saved
        if let saved {
            let previousMeals = profile.mealHistory
            profile = saved
            if repo.lastLoadedMealsDecodedCleanly {
                reconcileMealsChangedElsewhere(from: previousMeals, to: saved.mealHistory)
            }
            adoptDeviceHealthConnection()
            // Only clear the profile flag when a row actually replaced
            // it — otherwise an unsaved in-memory profile edit would be
            // marked clean without ever reaching disk.
            profileNeedsSave = false
            if syncCustomPeptides() { save() }
        }
        // Protocols and entries always came straight from disk, so the
        // assignments above must not leave them marked dirty — the next
        // save would write back the rows it just read. Cleared before
        // `regenerateTodayEntries`, which can legitimately add today's
        // rows and re-dirties `entries` when it does.
        protocolsNeedSave = false
        markEntriesPersisted()
        regenerateTodayEntries()
        // Routines and fasts from another device (or the new iCloud
        // account) would otherwise show only once their screen next
        // appears — a fast started or ended elsewhere would leave the
        // Meals card, and its end-of-fast reminder, stale.
        RoutineStore.shared.load()
        FastingStore.shared.load()
        ExerciseLibrary.shared.reloadCustomExercises()
        // CloudKit-driven pulls land here; without these the lock-
        // screen widget and the Watch tab would stay stale until the
        // next user mutation or the widget's 15-min auto-timer.
        refreshTrainingGlanceables()
        // A protocol added, paused or re-timed on another device, or a
        // habit reminder changed there, would otherwise keep this
        // device's old reminders until the next local edit.
        rescheduleNotificationsIfEnabled()
        Task { await rescheduleHabitReminders() }
    }

    /// Transactionally applies a backup import — the user has
    /// already confirmed the Replace / Merge choice and seen a
    /// validation preview. Plan E's commit phase.
    ///
    /// The mutation is atomic from the user's perspective: the
    /// in-memory state is replaced in one assignment, the repo is
    /// updated via the same upsert path the live save uses, and
    /// pending deletion sets are cleared so the next save doesn't
    /// inadvertently delete CloudKit-side data that came in via
    /// the restore.
    // MARK: - Backup accessors

    // Read-through accessors for the backup pipeline. ExportSection and
    // BackupImportService need the full training store, and `repo` is
    // private by design — these keep the single-facade rule intact
    // instead of handing views the repository singleton.
    func allWorkoutSessionsForBackup() -> [WorkoutSession] { repo.loadAllWorkoutSessions() }
    /// Session ids only, so the export screen can gate its workout row
    /// without decoding every session.
    var hasWorkoutHistory: Bool { repo.workoutSessionCount() > 0 }
    func routinesForBackup() -> [Routine] { repo.loadRoutines() }
    func customExercisesForBackup() -> [CustomExercise] { repo.loadCustomExercises() }
    func personalRecordsForBackup() -> [PersonalRecord] { repo.loadPersonalRecords() }

    func applyImport(
        protocols newProtocols: [PeptideProtocol],
        entries newEntries: [ProtocolEntry],
        profile newProfile: UserProfile,
        training: BackupImportService.TrainingImport? = nil
    ) throws {
        guard !isEphemeral else {
            throw NSError(
                domain: "Peptide.BackupImport",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey:
                    "Backup import is disabled in screenshot/demo mode."]
            )
        }

        // Drop any pending deletion bookkeeping — those IDs belong to
        // the pre-import world and would otherwise propagate as
        // CloudKit deletions against the just-restored rows. Same for
        // an in-flight entry backfill: its rows predate the import and
        // must not be appended on top of the restored state.
        entryBackfillTask?.cancel()
        pendingProtocolDeletions.removeAll()
        pendingEntryDeletions.removeAll()

        // The synced library is what the restore leaves in the local one:
        // the backup's compounds, or with no v2 payload the current ones.
        var newProfile = newProfile
        newProfile.customPeptides = training?.customPeptides ?? customPeptides

        // Replace in-memory state first so any observers (Train tab,
        // calendar, etc.) re-render against the new data while the
        // disk write is in flight.
        let previousMeals = profile.mealHistory
        protocols = newProtocols
        entries = newEntries
        profile = newProfile

        // Bulk write. For protocols + entries, use the upsert APIs +
        // explicit deletes for any IDs that the import dropped.
        // saveProfile is the simple replace.
        let liveProtocolIDs = Set(repo.loadProtocols().map(\.id))
        let importProtocolIDs = Set(newProtocols.map(\.id))
        let liveEntryIDs = Set(repo.loadEntryIDs())
        let importEntryIDs = Set(newEntries.map(\.id))

        repo.beginSaveBatch()
        repo.forgetPersistedIDs()
        repo.upsertProtocols(newProtocols)
        repo.upsertEntries(newEntries)

        // Anything in the live store that the import didn't carry =
        // user intent to remove. Used by the Replace path; Merge
        // never produces these because the merge logic kept current
        // IDs intact upstream.
        let droppedProtocolIDs = liveProtocolIDs.subtracting(importProtocolIDs)
        for id in droppedProtocolIDs {
            repo.deleteProtocol(id: id)
        }
        let droppedEntryIDs = liveEntryIDs.subtracting(importEntryIDs)
        if !droppedEntryIDs.isEmpty {
            repo.deleteEntries(ids: droppedEntryIDs)
        }

        repo.saveProfile(newProfile)

        // v2 training + custom-peptide payload. `nil` = the backup
        // predates these sections; leave the live stores untouched.
        if let training {
            let liveSessionIDs = Set(repo.loadAllWorkoutSessions().map(\.id))
            let liveRoutineIDs = Set(repo.loadRoutines().map(\.id))
            let liveExerciseIDs = Set(repo.loadCustomExercises().map(\.id))
            let liveRecordIDs = Set(repo.loadPersonalRecords().map(\.exerciseID))

            for session in training.workoutSessions { repo.upsertWorkoutSession(session) }
            for routine in training.routines { repo.upsertRoutine(routine) }
            for exercise in training.customExercises { repo.upsertCustomExercise(exercise) }
            for record in training.personalRecords { repo.upsertPersonalRecord(record) }

            if training.deletesUncarried {
                for id in liveSessionIDs.subtracting(training.workoutSessions.map(\.id)) {
                    repo.deleteWorkoutSession(id: id)
                }
                for id in liveRoutineIDs.subtracting(training.routines.map(\.id)) {
                    repo.deleteRoutine(id: id)
                }
                for id in liveExerciseIDs.subtracting(training.customExercises.map(\.id)) {
                    repo.deleteCustomExercise(id: id)
                }
                for id in liveRecordIDs.subtracting(training.personalRecords.map(\.exerciseID)) {
                    repo.deletePersonalRecord(exerciseID: id)
                }
            }

            customPeptides = training.customPeptides
            PersistenceService.shared.saveCustomPeptides(training.customPeptides)
            RoutineStore.shared.load()
            ExerciseLibrary.shared.reloadCustomExercises()

            // Training rows bypass the `protocols`/`entries`/`profile`
            // didSet bumps, same as recordWorkoutFinished — bump so
            // Train/Today snapshots recompute against the restored data.
            cacheVersion &+= 1
            workoutHistoryDidChange()
        }

        // A failed commit leaves the restored state dirty in memory, so
        // the next save retries the write instead of reporting success.
        if repo.commitDidFail {
            lastError = Self.saveFailureMessage
            throw NSError(
                domain: "Peptide.BackupImport",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey:
                    "The restore couldn't be saved — your device may be low on storage."]
            )
        }
        // Everything assigned above is now on disk; left dirty, the next
        // save would upsert the whole restore a second time.
        protocolsNeedSave = false
        markEntriesPersisted()
        profileNeedsSave = false
        persistedProfile = newProfile

        reconcileMealsChangedElsewhere(from: previousMeals, to: newProfile.mealHistory)
        regenerateTodayEntries()
        refreshTrainingGlanceables()
        // A restore with reminders off must still clear the weekly dose
        // requests scheduled before it, including wiped protocols'.
        if profile.doseRemindersEnabled {
            NotificationService.shared.scheduleNotifications(for: activeProtocols, loggedSlots: loggedDoseSlots)
        } else {
            NotificationService.shared.cancelProtocolReminders()
        }
        Task {
            await DailyReminderScheduler.reconcile(dataStore: self)
            await rescheduleHabitReminders()
        }
    }

    // MARK: - Entry Generation

    private static func generateInitialEntries(for protocols: [PeptideProtocol]) -> [ProtocolEntry] {
        let calendar = Calendar.current
        var allEntries: [ProtocolEntry] = []

        for proto in protocols {
            let historical = MockEntries.generateEntries(for: proto, days: 30)
                .filter { !calendar.isDateInToday($0.date) }
            allEntries.append(contentsOf: historical)
            allEntries.append(contentsOf: generateTodayEntries(for: proto))
        }

        return allEntries
    }

    private static func generateTodayEntries(for proto: PeptideProtocol) -> [ProtocolEntry] {
        guard proto.status == .active else { return [] }
        return proto.peptides.flatMap { todayEntries(for: $0, in: proto) }
    }

    /// Locale-stable parser for the "h:mm a" times we store in
    /// `ProtocolSchedule.preferredTimes`. Hoisted to `static let` so we don't
    /// pay the ~1ms `DateFormatter` allocation on every dose generation —
    /// `todayEntries(for:in:)` runs once per peptide on every entry mutation.
    private static let timeStringParser: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static func todayEntries(for peptide: Peptide, in proto: PeptideProtocol) -> [ProtocolEntry] {
        guard proto.status == .active else { return [] }

        let schedule = proto.schedule(for: peptide.id)
        let calendar = Calendar.current
        // Wash-out days have nothing due — the calendar, cycle bands and
        // adherence already agree on that, so Today must not generate them.
        guard CyclePhaseEngine.isOnCycle(Date(), protocol: proto, calendar: calendar),
              schedule.isActive(on: Date(), protocolStart: proto.startDate, calendar: calendar)
        else { return [] }

        return schedule.preferredTimes.compactMap { timeString in
            scheduledEntry(for: peptide, in: proto, time: timeString, on: Date(), calendar: calendar)
        }
    }

    /// The pending dose for one schedule slot — `time` is a stored
    /// "h:mm a" key — on `day`, with the deterministic id every device
    /// derives for that slot. Nil when the key doesn't parse.
    private static func scheduledEntry(
        for peptide: Peptide,
        in proto: PeptideProtocol,
        time timeString: String,
        on day: Date,
        calendar: Calendar
    ) -> ProtocolEntry? {
        guard let time = timeStringParser.date(from: timeString) else { return nil }
        let hour = calendar.component(.hour, from: time)
        let minute = calendar.component(.minute, from: time)
        let entryDate: Date
        if let resolved = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) {
            entryDate = resolved
        } else {
            // The wall-clock time doesn't exist that day (DST gap) —
            // fall back to a deterministic offset from start-of-day
            // rather than `Date()`, which would mis-time the dose
            // to the current moment.
            entryDate = calendar.startOfDay(for: day)
                .addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
        }
        return ProtocolEntry(
            id: ProtocolEntry.scheduledID(
                protocolId: proto.id, peptideId: peptide.id, date: entryDate, calendar: calendar
            ),
            protocolId: proto.id,
            peptide: peptide,
            date: entryDate,
            dose: proto.dose(for: peptide.id),
            notes: "",
            completed: false
        )
    }

    /// Creates the entry for a scheduled dose on a past day the app was
    /// never opened — entries are only generated for days it is — so a
    /// dose taken then can still be logged. Returns the existing entry
    /// when that slot already has one, and nil when the protocol, the
    /// peptide or the time can't be resolved or the day is still ahead.
    @discardableResult
    func materializeEntry(protocolId: UUID, peptideId: UUID, day: Date, time: String) -> ProtocolEntry? {
        let calendar = Calendar.current
        guard calendar.startOfDay(for: day) <= calendar.startOfDay(for: Date()),
              let proto = protocols.first(where: { $0.id == protocolId }),
              let peptide = proto.peptides.first(where: { $0.id == peptideId }),
              let entry = Self.scheduledEntry(for: peptide, in: proto, time: time, on: day, calendar: calendar)
        else { return nil }
        if let existing = entries.first(where: { $0.id == entry.id }) { return existing }
        pendingEntryDeletions.remove(entry.id)
        entries.append(entry)
        save()
        return entry
    }

    private func appendTodayEntries(for proto: PeptideProtocol) {
        let calendar = Calendar.current
        let alreadyHasToday = entries.contains {
            $0.protocolId == proto.id && calendar.isDateInToday($0.date)
        }
        guard !alreadyHasToday else { return }
        let newEntries = droppingSlotsLoggedElsewhere(Self.generateTodayEntries(for: proto))
        guard !newEntries.isEmpty else { return }
        entries.append(contentsOf: newEntries)
    }

    /// Generated slots minus any dose already logged at the same minute
    /// under another protocol. A peptide moved or spun off after today's
    /// dose keeps that entry with its old protocol (entry ids derive from
    /// it), so the new home must not show the same dose as due again.
    private func droppingSlotsLoggedElsewhere(_ generated: [ProtocolEntry]) -> [ProtocolEntry] {
        let calendar = Calendar.current
        return generated.filter { slot in
            !entries.contains { logged in
                logged.completed
                    && logged.protocolId != slot.protocolId
                    && logged.peptide.id == slot.peptide.id
                    && calendar.isDate(logged.date, equalTo: slot.date, toGranularity: .minute)
            }
        }
    }
}
