import Foundation
import OSLog

/// In-memory exercise catalog. Loads the bundled JSON dataset
/// (`exercises.json` — yuhonas/free-exercise-db, Unlicense) on first
/// access, caches the decoded array for the lifetime of the process,
/// and exposes synchronous fuzzy search + filter helpers used by the
/// Train tab.
///
/// Custom user-created exercises live in a SwiftData store and are
/// merged in via `attachCustomExercises(_:)` — kept separate so the
/// bundled catalog can stay an immutable lookup table.
@MainActor @Observable
final class ExerciseLibrary {

    static let shared = ExerciseLibrary()

    /// Bundled dataset. Empty until `load()` runs (called lazily on
    /// first read).
    private(set) var bundled: [Exercise] = []

    /// User-created exercises, merged on top of `bundled`. Read from
    /// SwiftData by `load()` and again by `reloadCustomExercises()`
    /// whenever the store changes underneath (CloudKit pull, backup
    /// restore, iCloud account switch).
    private(set) var custom: [CustomExercise] = []

    private var byID: [String: Exercise] = [:]
    /// Translated instruction steps: language code to bundled exercise id
    /// to steps, decoded the first time a language is asked for, so an
    /// English session never reads the ~580 KB Swedish file. English
    /// caches as empty; `Exercise.instructions` is the text.
    @ObservationIgnored private var stepsByLanguage: [String: [String: [String]]] = [:]
    /// Bundled + custom, sorted by name, with each row's filter keys
    /// worked out once. `filter` runs on every library render, so it
    /// must not re-classify or re-sort ~870 exercises per keystroke.
    private var catalog: [CatalogEntry] = []
    /// The same rows in Swedish-name order, for when names show in Swedish.
    private var catalogBySwedishName: [CatalogEntry] = []
    /// `private(set)` so views can distinguish "still loading" from
    /// "loaded, genuinely no match" instead of flashing a false
    /// not-found state before `load()` completes.
    private(set) var isLoaded = false
    /// The decode in flight. Several Train-tab `.task`s call `load()` at
    /// once; without this each one passed the `isLoaded` guard and
    /// decoded the whole catalog again.
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    /// How many times the bundled catalog has been decoded, so a test can
    /// tell concurrent `load()` calls apart from coalesced ones.
    @ObservationIgnored private(set) var decodeCount = 0
    /// How many times a translations file has been decoded, on either path.
    @ObservationIgnored private(set) var translationDecodeCount = 0

    private init() {}

    // MARK: - Instructions

    /// How to perform the exercise in `locale`'s language when a
    /// translation ships for it. Pass the view's `\.locale`, which follows
    /// the in-app language picker; the bundle's own preference does not.
    /// Custom exercises keep the user's own text.
    func steps(for exercise: Exercise, locale: Locale) -> [String] {
        let language = locale.language.languageCode?.identifier ?? "en"
        return translations(for: language)[exercise.id] ?? exercise.instructions
    }

    /// Synchronous on a miss, which only an in-app language switch or a
    /// tap before `warmTranslations` finishes should hit.
    private func translations(for language: String) -> [String: [String]] {
        if let cached = stepsByLanguage[language] { return cached }
        translationDecodeCount += 1
        let loaded = Self.translatedSteps(language: language)
        stepsByLanguage[language] = loaded
        return loaded
    }

    /// Decodes `language`'s steps off the main actor. The Swedish file is
    /// ~580 KB, and decoded lazily from the detail view's body it stalled
    /// the push of the first exercise opened after each launch.
    func warmTranslations(for language: String) async {
        guard language != "en", stepsByLanguage[language] == nil else { return }
        translationDecodeCount += 1
        let steps = await Task.detached(priority: .utility) { Self.translatedSteps(language: language) }.value
        if stepsByLanguage[language] == nil { stepsByLanguage[language] = steps }
    }

    /// `exercise-instructions.<language>.json`: bundled exercise id to its
    /// translated steps. English has no file, so this reads as empty.
    nonisolated static func translatedSteps(language: String, bundle: Bundle = .main) -> [String: [String]] {
        guard let url = bundle.url(forResource: "exercise-instructions.\(language)", withExtension: "json") else {
            return [:]
        }
        do {
            return try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: url))
        } catch {
            AppLog.training.error("ExerciseLibrary: \(language, privacy: .public) instructions failed to decode: \(error.localizedDescription, privacy: .public)")
            return [:]
        }
    }

    // MARK: - Loading

    /// Loads the bundled JSON. Idempotent on success — safe to call on
    /// every `.task { }` modifier in the Train tab without re-decoding.
    /// On decode failure `isLoaded` stays `false` so a follow-up call
    /// (typically the empty-state retry button) re-attempts the parse.
    /// Bundled-resource failures are rare but recoverable filesystem
    /// hiccups (incomplete OTA, App Store CDN glitch) shouldn't lock
    /// the user out of training permanently.
    func load() async {
        guard !isLoaded else { return }
        if let loadTask { return await loadTask.value }
        let task = Task { await decodeBundled() }
        loadTask = task
        await task.value
        // Cleared so a failed decode can be retried; a `reset()` and a
        // newer load may already have replaced it.
        if loadTask == task { loadTask = nil }
    }

    private func decodeBundled() async {
        decodeCount += 1
        let started = Date()
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json") else {
            AppLog.training.error("ExerciseLibrary: exercises.json missing from bundle")
            return
        }
        // Move the read + decode off the main actor. The bundled JSON is
        // ~800 KB; on older devices the synchronous Data(contentsOf:) +
        // JSONDecoder runs visibly stalled the first Train tab open.
        let parsed: [Exercise]? = await Task.detached(priority: .userInitiated) {
            do {
                return try JSONDecoder().decode([Exercise].self, from: Data(contentsOf: url))
            } catch {
                AppLog.training.error("ExerciseLibrary decode failed: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }.value
        guard let decoded = parsed else { return }
        bundled = decoded
        // uniquingKeysWith (keep first) instead of uniqueKeysWithValues:
        // a duplicate id in a bad exercises.json edit/OTA would otherwise
        // trap and crash the app on launch.
        byID = Dictionary(decoded.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Rebuilds the catalog too. Without it a relaunch leaves every
        // custom exercise resolving to "Unknown exercise" until the user
        // happens to open a recap or create another one.
        reloadCustomExercises()
        isLoaded = true
        // Not awaited: callers of `load()` need the catalog, not the steps.
        let language = AppLanguage.current?.rawValue ?? "en"
        Task { await warmTranslations(for: language) }
        AppLog.training.info(
            "ExerciseLibrary loaded \(decoded.count, privacy: .public) exercises in \(Int(Date().timeIntervalSince(started) * 1000), privacy: .public)ms"
        )
    }

    /// Forces a re-load on the next `load()` call. Used by tests and by
    /// the empty-state retry button to recover from a transient
    /// bundled-resource failure.
    func reset() {
        loadTask = nil
        isLoaded = false
        bundled = []
        byID = [:]
        rebuildCatalog()
    }

    /// Re-reads the user's `StoredCustomExercise` rows into the overlay.
    func reloadCustomExercises() {
        attachCustomExercises(SwiftDataRepository.shared.loadCustomExercises())
    }

    /// Replaces the custom-exercise overlay.
    func attachCustomExercises(_ exercises: [CustomExercise]) {
        custom = exercises
        rebuildCatalog()
    }

    private func rebuildCatalog() {
        catalog = (bundled + custom.map { $0.asExercise() })
            .map(CatalogEntry.init)
            .sorted { $0.englishName.localizedCaseInsensitiveCompare($1.englishName) == .orderedAscending }
        let swedish = Locale(identifier: "sv_SE")
        catalogBySwedishName = catalog.sorted {
            $0.swedishName.compare($1.swedishName, options: [.caseInsensitive], locale: swedish) == .orderedAscending
        }
    }

    // MARK: - Lookup

    /// Resolves an exercise id to its display record. Searches the
    /// bundled dataset first, then the custom overlay (lifted via
    /// `asExercise()` so the caller sees a uniform shape). Returns
    /// `nil` for an unknown id — callers should render a placeholder
    /// rather than crash.
    func lookup(id: String) -> Exercise? {
        if let hit = byID[id] { return hit }
        if let custom = custom.first(where: { $0.id == id }) {
            return custom.asExercise()
        }
        return nil
    }

    /// The name to show for an exercise id. A deleted or not-yet-loaded
    /// exercise reads as "Unknown exercise", never as its raw slug or UUID.
    func displayName(for id: String) -> String {
        lookup(id: id)?.displayName ?? String(localized: "Unknown exercise")
    }

    // MARK: - Filtering & search

    /// Full filterable view used by the exercise picker. All
    /// parameters are optional / additive — an unset filter is the
    /// identity. Bundled and custom records are unioned; results are
    /// sorted by the name the list shows, in the chosen name language.
    ///
    /// `query` is split into words and every word must appear in the
    /// exercise name, a raw muscle string or the equipment string, so
    /// "dumbbell press" and "press dumbbell" both find "Dumbbell Bench
    /// Press". Case, diacritics and hyphens are ignored ("pull-up",
    /// "pull up" and "pullup" all match).
    func filter(
        query: String? = nil,
        muscleGroup: MuscleGroup? = nil,
        equipment: EquipmentKind? = nil,
        category: Exercise.Category? = nil,
        level: Exercise.Level? = nil
    ) -> [Exercise] {
        let tokens = CatalogEntry.searchKey(query ?? "").split(whereSeparator: \.isWhitespace)

        return orderedCatalog.filter { entry in
            if let muscleGroup, entry.muscleGroup != muscleGroup { return false }
            if let equipment, entry.equipmentKind != equipment { return false }
            if let category, entry.exercise.category != category { return false }
            if let level, entry.exercise.level != level { return false }
            return entry.matches(tokens)
        }
        .map(\.exercise)
    }

    /// Rows in the order of the names the user sees.
    private var orderedCatalog: [CatalogEntry] {
        ExerciseNames.language == .swedish ? catalogBySwedishName : catalog
    }

    /// How many exercises each equipment kind holds under the search and
    /// muscle filter, so the equipment menu can show counts and leave out
    /// kinds that would empty the list.
    func equipmentCounts(query: String? = nil, muscleGroup: MuscleGroup? = nil) -> [EquipmentKind: Int] {
        let tokens = CatalogEntry.searchKey(query ?? "").split(whereSeparator: \.isWhitespace)
        var counts: [EquipmentKind: Int] = [:]
        for entry in catalog where (muscleGroup == nil || entry.muscleGroup == muscleGroup) && entry.matches(tokens) {
            counts[entry.equipmentKind, default: 0] += 1
        }
        return counts
    }
}

/// One catalog row with the keys `filter` matches on. `searchFields` are
/// the normalised English and Swedish names (also with spaces removed), raw muscle
/// strings, the muscle group's name as the filter chips show it, raw
/// equipment string and the classified equipment name.
private struct CatalogEntry {
    let exercise: Exercise
    let muscleGroup: MuscleGroup
    let equipmentKind: EquipmentKind
    let englishName: String
    let swedishName: String
    let searchFields: [String]

    init(_ exercise: Exercise) {
        let kind = exercise.equipmentKind
        self.exercise = exercise
        muscleGroup = exercise.muscleGroup
        equipmentKind = kind
        englishName = exercise.displayName(in: .english)
        swedishName = exercise.displayName(in: .swedish)
        // Every name, whichever the list shows, so "bänkpress" and "bench
        // press" find the same row, and the dataset's own name still works.
        let names = Array(Set([exercise.name, englishName, swedishName].map(Self.searchKey)))
        var fields = exercise.primaryMuscles + exercise.secondaryMuscles
        fields.append(exercise.muscleGroup.displayName)
        if let equipment = exercise.equipment { fields.append(equipment) }
        fields.append(kind.displayName)
        searchFields = names + names.map { $0.replacingOccurrences(of: " ", with: "") } + fields.map(Self.searchKey)
    }

    func matches(_ tokens: [Substring]) -> Bool {
        tokens.allSatisfy { token in searchFields.contains { $0.contains(token) } }
    }

    /// Folds case and diacritics and reads hyphens as spaces, so query
    /// and fields compare on the same terms.
    static func searchKey(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "-", with: " ")
    }
}
