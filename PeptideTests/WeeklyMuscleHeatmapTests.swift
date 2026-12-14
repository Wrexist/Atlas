import XCTest
@testable import Peptide

@MainActor
final class WeeklyMuscleHeatmapTests: XCTestCase {

    private var library: ExerciseLibrary { ExerciseLibrary.shared }

    override func setUp() async throws {
        try await super.setUp()
        await ExerciseLibrary.shared.load()
    }

    override func tearDown() {
        ExerciseLibrary.shared.attachCustomExercises([])
        super.tearDown()
    }

    func test_windowStart_sevenDays_isStartOfDaySixCalendarDaysBack() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 23, minute: 50))!

        let start = WeeklyMuscleHeatmap.windowStart(days: 7, now: now, calendar: calendar)

        XCTAssertEqual(start, calendar.date(from: DateComponents(year: 2026, month: 3, day: 4)))
    }

    func test_windowStart_oneDay_isStartOfToday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 9))!

        XCTAssertEqual(WeeklyMuscleHeatmap.windowStart(days: 1, now: now, calendar: calendar),
                       calendar.startOfDay(for: now))
    }

    // MARK: - AnatomicalMuscle.regions(forRawMuscle:)

    func test_completedExercises_excludesPlannedWarmupAndUndoneWork() {
        var workout = WorkoutSession(exercises: [
            WorkoutExerciseEntry(exerciseID: "Incline_Dumbbell_Press", index: 0, sets: [
                SetEntry(index: 1, weightKg: 20, reps: 10, completed: true)
            ]),
            WorkoutExerciseEntry(exerciseID: "Barbell_Full_Squat", index: 1, sets: [
                SetEntry(index: 1, weightKg: 40, reps: 10, completed: true, isWarmup: true),
                SetEntry(index: 2, weightKg: 60, reps: 8, completed: false)
            ])
        ])
        XCTAssertEqual(WeeklyMuscleHeatmap.completedExercises(from: workout, library: library).map(\.id),
                       ["Incline_Dumbbell_Press"])
        workout.exercises[0].sets[0].completed = false
        XCTAssertTrue(WeeklyMuscleHeatmap.completedExercises(from: workout, library: library).isEmpty)
    }

    func test_periodHistory_matchesMapAndRejectsFutureSessions() {
        let today = session(daysAgo: 0, exerciseID: "Dumbbell_Bicep_Curl", workingSets: 2)
        let older = session(daysAgo: 10, exerciseID: "Dumbbell_Bicep_Curl", workingSets: 3)
        let future = session(daysAgo: -2, exerciseID: "Dumbbell_Bicep_Curl", workingSets: 20)
        let sessions = [today, older, future]
        XCTAssertEqual(WeeklyMuscleHeatmap.history(for: .biceps, from: sessions, library: library, days: 7).first?.sets, 2)
        XCTAssertEqual(WeeklyMuscleHeatmap.history(for: .biceps, from: sessions, library: library, days: 30).first?.sets, 5)
        XCTAssertEqual(WeeklyMuscleHeatmap.history(for: .biceps, from: sessions, library: library, days: nil).first?.sets, 5)
        XCTAssertTrue(WeeklyMuscleHeatmap.frequencies(from: [future], library: library).isEmpty)
        XCTAssertTrue(WeeklyMuscleHeatmap.frequencies(from: sessions, library: library, days: 0).isEmpty)
    }

    func test_regions_singleMuscle_resolvesToExpectedHeads() {
        XCTAssertEqual(AnatomicalMuscle.regions(forRawMuscle: "chest"),
                       [.pecSternal, .pecClavicular])
        XCTAssertEqual(AnatomicalMuscle.regions(forRawMuscle: "abdominals"), [.abdominals, .obliques])
        XCTAssertEqual(AnatomicalMuscle.regions(forRawMuscle: "lats"), [.lats])
    }

    func test_regions_multiHeadMuscle_resolvesToAllHeads() {
        XCTAssertEqual(AnatomicalMuscle.regions(forRawMuscle: "biceps"), [.biceps])
        XCTAssertEqual(AnatomicalMuscle.regions(forRawMuscle: "quadriceps"),
                       [.quadRectus, .quadLateralis, .quadMedialis])
        XCTAssertEqual(AnatomicalMuscle.regions(forRawMuscle: "glutes"), [.glutes])
    }

    func test_regions_shoulders_lightUpEveryDeltoidHead() {
        XCTAssertEqual(
            AnatomicalMuscle.regions(forRawMuscle: "shoulders"),
            [.deltAnterior, .deltLateralFront, .deltLateralBack, .deltPosterior]
        )
    }

    func test_regions_unknownMuscle_returnsEmpty() {
        XCTAssertTrue(AnatomicalMuscle.regions(forRawMuscle: "tendons").isEmpty)
    }

    func test_regions_isCaseInsensitive() {
        XCTAssertEqual(AnatomicalMuscle.regions(forRawMuscle: "CHEST"),
                       [.pecSternal, .pecClavicular])
        XCTAssertEqual(AnatomicalMuscle.regions(forRawMuscle: "Lats"), [.lats])
    }

    // MARK: - AnatomicalMuscle.headWeights (per-head emphasis)

    func test_headWeights_chest_inclineFavoursClavicular() {
        let incline = AnatomicalMuscle.headWeights(forRawMuscle: "chest",
                                                   exerciseName: "Incline Dumbbell Press")
        XCTAssertEqual(incline[.pecClavicular], 1.0)
        XCTAssertEqual(incline[.pecSternal], 0.55)
    }

    func test_headWeights_chest_flatFavoursSternal() {
        let flat = AnatomicalMuscle.headWeights(forRawMuscle: "chest",
                                                exerciseName: "Barbell Bench Press")
        XCTAssertEqual(flat[.pecSternal], 1.0)
        XCTAssertEqual(flat[.pecClavicular], 0.70)
    }

    func test_headWeights_triceps_pushdownVsOverhead() {
        let pushdown = AnatomicalMuscle.headWeights(forRawMuscle: "triceps",
                                                    exerciseName: "Cable Triceps Pushdown")
        XCTAssertEqual(pushdown[.tricepsLateral], 1.0)
        XCTAssertEqual(pushdown[.tricepsLong], 0.60)

        let overhead = AnatomicalMuscle.headWeights(forRawMuscle: "triceps",
                                                    exerciseName: "Overhead Triceps Extension")
        XCTAssertEqual(overhead[.tricepsLong], 1.0)
        XCTAssertEqual(overhead[.tricepsLateral], 0.60)
    }

    func test_headWeights_calves_seatedFavoursSoleus() {
        let seated = AnatomicalMuscle.headWeights(forRawMuscle: "calves",
                                                  exerciseName: "Seated Calf Raise")
        XCTAssertEqual(seated[.soleus], 1.0)
        XCTAssertEqual(seated[.gastrocnemius], 0.40)

        let standing = AnatomicalMuscle.headWeights(forRawMuscle: "calves",
                                                    exerciseName: "Standing Calf Raise")
        XCTAssertEqual(standing[.gastrocnemius], 1.0)
    }

    func test_headWeights_unknownRaw_isEmpty() {
        XCTAssertTrue(AnatomicalMuscle.headWeights(forRawMuscle: "tendons").isEmpty)
    }

    // MARK: - WeeklyMuscleHeatmap.frequencies

    private func session(daysAgo: Double, exerciseID: String,
                         workingSets: Int, warmupSets: Int = 0) -> WorkoutSession {
        let started = Date().addingTimeInterval(-daysAgo * 86_400)
        var sets: [SetEntry] = []
        for _ in 0..<warmupSets {
            sets.append(SetEntry(index: sets.count + 1, weightKg: 40, reps: 10,
                                 completed: true, isWarmup: true))
        }
        for _ in 0..<workingSets {
            sets.append(SetEntry(index: sets.count + 1, weightKg: 80, reps: 8,
                                 completed: true))
        }
        return WorkoutSession(
            startedAt: started,
            finishedAt: started.addingTimeInterval(3600),
            exercises: [
                WorkoutExerciseEntry(exerciseID: exerciseID, index: 0, sets: sets)
            ]
        )
    }

    func test_frequencies_sessionInsideWindow_contributesToPrimaryHead() {
        // Flat bench press: chest primary → sternal head at full weight.
        let s = session(daysAgo: 2, exerciseID: "Barbell_Bench_Press_-_Medium_Grip", workingSets: 4)
        let freqs = WeeklyMuscleHeatmap.frequencies(from: [s], library: library)
        XCTAssertEqual(freqs[.pecSternal], 4,
                       "Each working set on flat bench should fully light the sternal pec")
    }

    func test_frequencies_sessionOutsideWindow_isExcluded() {
        let s = session(daysAgo: 14, exerciseID: "Barbell_Bench_Press_-_Medium_Grip", workingSets: 4)
        let freqs = WeeklyMuscleHeatmap.frequencies(from: [s], library: library)
        XCTAssertTrue(freqs.isEmpty,
                      "Sessions older than the window should not contribute")
    }

    func test_frequencies_warmupAndIncompleteSets_excluded() {
        let s = session(daysAgo: 1, exerciseID: "Barbell_Bench_Press_-_Medium_Grip",
                        workingSets: 3, warmupSets: 5)
        let freqs = WeeklyMuscleHeatmap.frequencies(from: [s], library: library)
        XCTAssertEqual(freqs[.pecSternal], 3,
                       "Only working (non-warmup, completed) sets count")
    }

    func test_frequencies_secondaryMusclesGetHalfWeight() throws {
        // Bench Press secondary muscles include triceps (default head
        // weight 0.85): 4 sets × 0.5 × 0.85 = 1.7 per triceps head.
        let s = session(daysAgo: 1, exerciseID: "Barbell_Bench_Press_-_Medium_Grip", workingSets: 4)
        let freqs = WeeklyMuscleHeatmap.frequencies(from: [s], library: library)
        XCTAssertEqual(try XCTUnwrap(freqs[.tricepsLong]), 1.7, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(freqs[.tricepsLateral]), 1.7, accuracy: 0.0001)
    }

    func test_frequencies_completedHolds_countLikeRepSets() {
        let repsSession = session(daysAgo: 1, exerciseID: "Tuck_Front_Lever", workingSets: 3)
        var holdSession = repsSession
        holdSession.exercises[0].sets = (1...3).map { index in
            SetEntry(index: index, weightKg: 0, reps: 0, completed: true,
                     measurement: .init(kind: .timed, seconds: 12))
        } + [SetEntry.hold(index: 4, seconds: 12)]

        let holds = WeeklyMuscleHeatmap.frequencies(from: [holdSession], library: library)

        XCTAssertFalse(holds.isEmpty, "A held lever is training, not a skipped set")
        XCTAssertEqual(holds, WeeklyMuscleHeatmap.frequencies(from: [repsSession], library: library),
                       "Three completed holds count as three sets; the unchecked fourth doesn't")
    }

    func test_frequencies_emptySessionsListReturnsEmpty() {
        let freqs = WeeklyMuscleHeatmap.frequencies(from: [], library: library)
        XCTAssertTrue(freqs.isEmpty)
    }

    func test_frequencies_unknownExerciseID_doesNotCrash() {
        let s = session(daysAgo: 1, exerciseID: "definitely_not_real",
                        workingSets: 4)
        let freqs = WeeklyMuscleHeatmap.frequencies(from: [s], library: library)
        XCTAssertTrue(freqs.isEmpty,
                      "Unknown exercise IDs should be skipped, not crash")
    }

    func test_frequencies_sessionWithNoCompletedSets_isExcluded() {
        let started = Date().addingTimeInterval(-86_400)
        let s = WorkoutSession(
            startedAt: started,
            finishedAt: nil,
            exercises: [
                WorkoutExerciseEntry(
                    exerciseID: "Barbell_Bench_Press_-_Medium_Grip",
                    index: 0,
                    sets: [
                        SetEntry(index: 1, weightKg: 80, reps: 8, completed: false),
                        SetEntry(index: 2, weightKg: 80, reps: 8, completed: false),
                    ]
                )
            ]
        )
        XCTAssertTrue(WeeklyMuscleHeatmap.frequencies(from: [s], library: library).isEmpty)
    }

    // MARK: - Map and history agree

    func test_benchOnlyWeek_everyLitHead_hasHistory() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 10, hour: 18)))
        let started = now.addingTimeInterval(-2 * 86_400)
        let sets = (1...4).map { SetEntry(index: $0, weightKg: 80, reps: 8, completed: true) }
        let bench = WorkoutSession(
            startedAt: started,
            finishedAt: started.addingTimeInterval(3600),
            exercises: [WorkoutExerciseEntry(exerciseID: "Barbell_Bench_Press_-_Medium_Grip", index: 0, sets: sets)]
        )
        let lit = WeeklyMuscleHeatmap.frequencies(from: [bench], library: library, now: now, calendar: calendar)
        XCTAssertFalse(lit.isEmpty)
        XCTAssertNil(lit[.deltPosterior], "A 0.15 spill-over must not light the rear delt")
        for muscle in lit.keys {
            let history = WeeklyMuscleHeatmap.history(
                for: muscle, from: [bench], library: library, days: 7, now: now, calendar: calendar
            )
            XCTAssertFalse(history.isEmpty, "\(muscle) is lit but its history sheet is empty")
        }
    }

    func test_historyOfVariantLift_usesDisplayName() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 10, hour: 18)))
        let started = now.addingTimeInterval(-86_400)
        let bench = WorkoutSession(
            startedAt: started,
            finishedAt: started.addingTimeInterval(3600),
            exercises: [WorkoutExerciseEntry(
                exerciseID: "Barbell_Bench_Press_-_Medium_Grip", index: 0,
                sets: [SetEntry(index: 1, weightKg: 80, reps: 8, completed: true)]
            )]
        )
        let lit = WeeklyMuscleHeatmap.frequencies(from: [bench], library: library, now: now, calendar: calendar)
        let muscle = try XCTUnwrap(lit.keys.first)

        let history = WeeklyMuscleHeatmap.history(
            for: muscle, from: [bench], library: library, days: 7, now: now, calendar: calendar
        )

        XCTAssertEqual(history.first?.name, "Barbell Bench Press (Medium Grip)")
    }

    func test_customExerciseWithBicepsPrimary_lightsNoTricepsHead() {
        let curl = CustomExercise(name: "Bayesian cable curl", primaryMuscles: ["biceps"],
                                  secondaryMuscles: ["forearms"], equipment: "cable").asExercise()

        let heads = WeeklyMuscleHeatmap.stimulusHeads(for: curl)

        XCTAssertNotNil(heads.primary[.biceps])
        XCTAssertNil(heads.primary[.tricepsLong])
        XCTAssertNil(heads.primary[.tricepsLateral])
        XCTAssertNil(heads.secondary[.tricepsLong])
        XCTAssertNil(heads.secondary[.tricepsLateral])
    }

    func test_customExerciseMuscles_eachNameALitHeadOrAWholeBodyKind() {
        let wholeBody: Set<String> = [MuscleGroup.fullBody.rawValue, MuscleGroup.cardioMobility.rawValue,
                                      MuscleGroup.mobility.rawValue]
        for muscle in MuscleGroup.customExerciseMuscles where !wholeBody.contains(muscle) {
            XCTAssertNotNil(MuscleGroup.fromRaw(muscle), muscle)
            XCTAssertFalse(AnatomicalMuscle.headWeights(forRawMuscle: muscle, exerciseName: "").isEmpty, muscle)
        }
    }
}
