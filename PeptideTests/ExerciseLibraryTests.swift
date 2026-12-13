import XCTest
@testable import Peptide

@MainActor
final class ExerciseLibraryTests: XCTestCase {

    /// `ExerciseLibrary` is a singleton — `setUp` awaits the bundled
    /// load once for the suite. Idempotent — calling `load()` after a
    /// successful parse is a no-op.
    private var library: ExerciseLibrary { ExerciseLibrary.shared }

    override func setUp() async throws {
        try await super.setUp()
        await ExerciseLibrary.shared.load()
    }

    /// The shared singleton's `custom` overlay survives across tests
    /// because XCTest re-uses the same process. Wipe between cases
    /// so an attach-and-don't-clean-up in one test can't leak into
    /// the next.
    override func tearDown() {
        ExerciseLibrary.shared.attachCustomExercises([])
        super.tearDown()
    }

    // MARK: - Bundled load

    func test_load_decodesBundledDataset() {
        XCTAssertFalse(library.bundled.isEmpty,
                       "Bundled exercises.json failed to decode — check the resource is in the app bundle")
        XCTAssertGreaterThan(library.bundled.count, 500,
                             "Bundled dataset should contain the full yuhonas/free-exercise-db catalog (~870 entries)")
    }

    func test_load_isIdempotent() async {
        let firstCount = library.bundled.count
        await library.load()
        XCTAssertEqual(library.bundled.count, firstCount,
                       "load() should be a no-op on the second call")
    }

    func test_load_everyExercise_hasNonEmptyName() {
        for exercise in library.bundled {
            XCTAssertFalse(exercise.name.isEmpty, "Exercise \(exercise.id) has empty name")
        }
    }

    func test_load_everyExercise_hasInstructions() {
        let missing = library.bundled.filter(\.instructions.isEmpty).map(\.id)
        XCTAssertTrue(missing.isEmpty, "Exercises with no instructions: \(missing.sorted())")
    }

    /// Swedish ships every step of every exercise. A step count that drifts
    /// from the English means a step was merged, split or lost in
    /// translation, so the numbered list would no longer line up.
    func test_swedishInstructions_coverEveryExerciseStepForStep() {
        let swedish = ExerciseLibrary.translatedSteps(language: "sv")
        for exercise in library.bundled {
            guard let steps = swedish[exercise.id] else {
                XCTFail("No Swedish instructions for \(exercise.id)")
                continue
            }
            XCTAssertEqual(steps.count, exercise.instructions.count,
                           "Swedish step count differs for \(exercise.id)")
            XCTAssertFalse(steps.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty },
                           "Empty Swedish step in \(exercise.id)")
        }
    }

    /// Swedish steps give distances and loads in metric. An imperial unit
    /// left over from the English source reads as untranslated, and "fot"
    /// as a unit reads as the body part.
    func test_swedishInstructions_useNoImperialUnits() {
        let imperial = #"\b(inch(es)?|feet|foot|lbs?|pounds?|yards?|miles?)\b|\b(\d+|ett par|några|flera|två|tre)[-–\s]+fot\b"#
        for (id, steps) in ExerciseLibrary.translatedSteps(language: "sv") {
            for step in steps where step.range(of: imperial, options: [.regularExpression, .caseInsensitive]) != nil {
                XCTFail("Imperial unit in Swedish step for \(id): \(step)")
            }
        }
    }

    /// The steps follow the locale the view hands in (the in-app language
    /// picker), not the device language.
    func test_steps_followTheGivenLocale() throws {
        let squat = try XCTUnwrap(library.lookup(id: "Barbell_Squat"))
        let swedish = ExerciseLibrary.translatedSteps(language: "sv")["Barbell_Squat"]
        XCTAssertEqual(library.steps(for: squat, locale: Locale(identifier: "sv_SE")), swedish)
        XCTAssertEqual(library.steps(for: squat, locale: Locale(identifier: "en_US")), squat.instructions)
    }

    func test_stepsAfterWarmup_decodeNothingMore() async throws {
        await library.warmTranslations(for: "sv")
        let decodes = library.translationDecodeCount
        let squat = try XCTUnwrap(library.lookup(id: "Barbell_Squat"))
        XCTAssertNotEqual(library.steps(for: squat, locale: Locale(identifier: "sv_SE")), squat.instructions)
        XCTAssertEqual(library.translationDecodeCount, decodes)
    }

    func test_translatedSteps_withoutFile_isEmpty() {
        XCTAssertTrue(ExerciseLibrary.translatedSteps(language: "en").isEmpty)
    }

    // MARK: - Lookup

    func test_lookup_byBundledID_returnsMatch() {
        // The dataset's first exercise is "3/4 Sit-Up" (id "3_4_Sit-Up").
        // Use an id we know is stable across dataset releases.
        let id = "3_4_Sit-Up"
        let hit = library.lookup(id: id)
        XCTAssertNotNil(hit, "Stable bundled id \(id) should resolve")
        XCTAssertEqual(hit?.name, "3/4 Sit-Up")
        XCTAssertEqual(hit?.isCustom, false)
    }

    func test_lookup_byUnknownID_returnsNil() {
        XCTAssertNil(library.lookup(id: "definitely_not_a_real_exercise_id_123"))
    }

    func test_lookup_byCustomExerciseID_returnsLifted() {
        let custom = CustomExercise(name: "Test Curl", primaryMuscles: ["biceps"])
        library.attachCustomExercises([custom])
        defer { library.attachCustomExercises([]) }

        let hit = library.lookup(id: custom.id)
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.name, "Test Curl")
        XCTAssertEqual(hit?.primaryMuscles, ["biceps"])
        XCTAssertEqual(hit?.isCustom, true)
    }

    func test_displayName_unknownID_readsUnknownExerciseNotTheRawID() {
        XCTAssertEqual(library.displayName(for: "custom_deleted_123"), "Unknown exercise")
    }

    func test_load_concurrentCallers_shareOneDecode() async {
        library.reset()
        let decodesBefore = library.decodeCount

        let shared = library
        let callers = (0..<3).map { _ in Task { await shared.load() } }
        for caller in callers { await caller.value }

        XCTAssertEqual(library.decodeCount - decodesBefore, 1, "three concurrent loads must share one decode")
        XCTAssertTrue(library.isLoaded)
        XCTAssertGreaterThan(library.bundled.count, 500)
        let ids = library.filter(query: "").map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "catalog must not hold duplicate rows")
    }

    // MARK: - Custom exercises from SwiftData

    /// A relaunch starts with an empty overlay; `load()` must read the
    /// stored custom exercises itself rather than wait for a recap.
    func test_load_afterRelaunch_includesStoredCustomExercises() async {
        let repo = SwiftDataRepository.shared
        repo.configureForTesting()
        let custom = CustomExercise(name: "Zqx Landmine Row", primaryMuscles: ["lats"], equipment: "barbell")
        repo.upsertCustomExercise(custom)
        defer { repo.deleteCustomExercise(id: custom.id) }
        library.attachCustomExercises([])
        library.reset()

        await library.load()

        XCTAssertEqual(library.lookup(id: custom.id)?.name, "Zqx Landmine Row")
        XCTAssertEqual(library.filter(query: "zqx").map(\.id), [custom.id])
    }

    func test_reloadCustomExercises_dropsRowsDeletedFromTheStore() async {
        let repo = SwiftDataRepository.shared
        repo.configureForTesting()
        let custom = CustomExercise(name: "Zqx Cable Fly", primaryMuscles: ["chest"], equipment: "cable")
        repo.upsertCustomExercise(custom)
        library.reloadCustomExercises()
        XCTAssertNotNil(library.lookup(id: custom.id))

        repo.deleteCustomExercise(id: custom.id)
        library.reloadCustomExercises()

        XCTAssertNil(library.lookup(id: custom.id))
    }


    func test_filter_afterAttachingCustom_includesItSortedByName() {
        let custom = CustomExercise(name: "Aaa Test Curl", primaryMuscles: ["biceps"])
        library.attachCustomExercises([custom])
        defer { library.attachCustomExercises([]) }

        let results = library.filter(query: "aaa test")
        XCTAssertEqual(results.map(\.id), [custom.id])
        // Sorted by the name the list shows, so a renamed exercise (Air Bike
        // shown as Bicycle Crunch) sits where its shown name belongs.
        let names = library.filter().map { $0.displayName(in: .english) }
        XCTAssertEqual(names, names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
    }

    func test_filter_byMuscleGroup_returnsOnlyMatches() {
        let chestOnly = library.filter(muscleGroup: .chest)
        XCTAssertFalse(chestOnly.isEmpty, "Expected chest exercises to exist in dataset")
        for exercise in chestOnly {
            XCTAssertEqual(exercise.muscleGroup, .chest,
                           "Exercise \(exercise.id) returned by chest filter but its group is \(exercise.muscleGroup)")
        }
    }

    func test_filter_byEquipment_returnsOnlyMatches() {
        let dumbbellOnly = library.filter(equipment: .dumbbell)
        XCTAssertFalse(dumbbellOnly.isEmpty)
        for exercise in dumbbellOnly {
            XCTAssertEqual(exercise.equipmentKind, .dumbbell)
        }
    }

    func test_filter_bodyweightEquipment_includesBodyOnlyNoneAndUntaggedHangs() {
        // The dataset uses "body only", nil, and "other" for pull-ups,
        // dips and stretches that need no load — all read as bodyweight.
        // Nothing tagged with real kit (barbell, cable…) may leak in.
        let bodyweight = library.filter(equipment: .bodyweight)
        XCTAssertFalse(bodyweight.isEmpty)
        for exercise in bodyweight {
            let raw = exercise.equipment?.lowercased() ?? ""
            XCTAssertTrue(
                ["", "body only", "none", "bodyweight", "other"].contains(raw),
                "Bodyweight filter included \(exercise.name) with raw equipment \(raw)"
            )
        }
        XCTAssertTrue(bodyweight.contains { $0.id == "Mixed_Grip_Chin" })
    }

    func test_filter_byQuery_matchesNameSubstring() {
        let benches = library.filter(query: "bench")
        XCTAssertFalse(benches.isEmpty)
        XCTAssertTrue(
            benches.contains(where: { $0.name.lowercased().contains("bench") }),
            "Query 'bench' should match at least one named bench exercise"
        )
    }

    func test_filter_byQuery_matchesTheMuscleGroupChipName() throws {
        let squat = try XCTUnwrap(library.lookup(id: "Barbell_Squat"))
        let results = library.filter(query: squat.muscleGroup.displayName)
        XCTAssertTrue(results.contains { $0.id == squat.id },
                      "Typing the chip's name, in the app's language, finds the lifts under it")
    }

    func test_filter_byQuery_matchesMuscleString() {
        let triceps = library.filter(query: "triceps")
        XCTAssertFalse(triceps.isEmpty)
        // Every match should have triceps mentioned somewhere searchable.
        for exercise in triceps.prefix(5) {
            let bag = ([exercise.name] + exercise.primaryMuscles + exercise.secondaryMuscles)
                .map { $0.lowercased() }
                .joined(separator: " ")
            XCTAssertTrue(bag.contains("triceps"))
        }
    }

    func test_filter_byQuery_isCaseInsensitive() {
        let lower = library.filter(query: "squat")
        let upper = library.filter(query: "SQUAT")
        XCTAssertEqual(lower.count, upper.count,
                       "Query matching should be case-insensitive")
    }

    func test_filter_multiWordQueryInAnyOrder_matchesEveryWord() {
        let ordered = library.filter(query: "dumbbell bench press").map(\.id)
        let shuffled = library.filter(query: "bench press dumbbell").map(\.id)
        XCTAssertTrue(ordered.contains("Dumbbell_Bench_Press"))
        XCTAssertEqual(ordered, shuffled)
    }

    func test_filter_hyphenSpaceAndJoinedSpellings_matchSameExercise() {
        for query in ["pull-up", "pull up", "pullup"] {
            XCTAssertTrue(
                library.filter(query: query).contains { $0.id == "Band_Assisted_Pull-Up" },
                "Query '\(query)' should match Band Assisted Pull-Up"
            )
        }
    }

    func test_filter_combined_appliesAllPredicates() {
        let pushups = library.filter(query: "push", equipment: .bodyweight)
        XCTAssertFalse(pushups.isEmpty)
        for exercise in pushups {
            XCTAssertEqual(exercise.equipmentKind, .bodyweight)
            let bag = ([exercise.name] + exercise.primaryMuscles + exercise.secondaryMuscles)
                .map { $0.lowercased() }
                .joined(separator: " ")
            XCTAssertTrue(bag.contains("push"))
        }
    }

    func test_filter_byCategory_returnsOnlyMatches() {
        let stretches = library.filter(category: .stretching)
        XCTAssertFalse(stretches.isEmpty)
        for s in stretches { XCTAssertEqual(s.category, .stretching) }
    }

    func test_equipmentCounts_matchFilterUnderSameSearchAndMuscle() {
        let counts = library.equipmentCounts(query: "press", muscleGroup: .chest)
        XCTAssertFalse(counts.isEmpty)
        for kind in EquipmentKind.allCases {
            let filtered = library.filter(query: "press", muscleGroup: .chest, equipment: kind).count
            XCTAssertEqual(counts[kind, default: 0], filtered, kind.rawValue)
        }
    }

    func test_equipmentCounts_noFilters_addUpToWholeCatalog() {
        XCTAssertEqual(library.equipmentCounts().values.reduce(0, +), library.filter().count)
    }

    // MARK: - Display name

    func test_displayName_datasetVariant_movesIntoBrackets() throws {
        let bench = try XCTUnwrap(library.lookup(id: "Barbell_Bench_Press_-_Medium_Grip"))
        XCTAssertEqual(bench.displayName(in: .english), "Barbell Bench Press (Medium Grip)")
    }

    // MARK: - Swedish names

    func test_swedishNames_coverEveryBundledExercise() {
        let missing = library.bundled.filter { ExerciseNames.swedish[$0.id]?.isEmpty ?? true }.map(\.id)
        XCTAssertTrue(missing.isEmpty, "Exercises without a Swedish name: \(missing.sorted())")
        XCTAssertEqual(Set(ExerciseNames.swedish.keys), Set(library.bundled.map(\.id)),
                       "exercise-names.sv.json lists ids the dataset doesn't have")
    }

    func test_displayName_swedish_namesWhatTheExerciseIs() throws {
        let airBike = try XCTUnwrap(library.lookup(id: "Air_Bike"))
        XCTAssertEqual(airBike.displayName(in: .swedish), "Cykelcrunch")
        XCTAssertEqual(airBike.displayName(in: .english), "Bicycle Crunch")
    }

    func test_search_datasetNameStillFindsRenamedExercise() {
        let ids = library.filter(query: "air bike").map(\.id)
        XCTAssertTrue(ids.contains("Air_Bike"))
    }

    func test_displayName_customExercise_staysAsTypedInSwedish() {
        let custom = CustomExercise(name: "Row - Kroc", primaryMuscles: ["lats"]).asExercise()
        XCTAssertEqual(custom.displayName(in: .swedish), "Row - Kroc")
    }

    func test_filter_byQuery_findsBothSwedishAndEnglishNames() {
        let swedish = library.filter(query: "bänkpress").map(\.id)
        let english = library.filter(query: "bench press").map(\.id)
        XCTAssertTrue(swedish.contains("Barbell_Bench_Press_-_Medium_Grip"))
        XCTAssertTrue(english.contains("Barbell_Bench_Press_-_Medium_Grip"))
    }

    func test_nameLanguage_followsAppLanguageUntilPicked() {
        XCTAssertEqual(ExerciseNames.language(stored: nil, appLanguage: "sv"), .swedish)
        XCTAssertEqual(ExerciseNames.language(stored: nil, appLanguage: "en"), .english)
        XCTAssertEqual(ExerciseNames.language(stored: "en", appLanguage: "sv"), .english)
        XCTAssertEqual(ExerciseNames.language(stored: "sv", appLanguage: "en"), .swedish)
    }

    func test_displayName_everyBundledExercise_hasNoDashedSuffix() {
        for exercise in library.bundled {
            XCTAssertFalse(exercise.displayName.contains(" - "), exercise.name)
            XCTAssertFalse(exercise.displayName.hasPrefix("-"), exercise.name)
        }
    }

    func test_displayName_customExercise_isShownAsTyped() {
        let custom = CustomExercise(name: "Row - Kroc", primaryMuscles: ["lats"]).asExercise()
        XCTAssertEqual(custom.displayName, "Row - Kroc")
    }
}
