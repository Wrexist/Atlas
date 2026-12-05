import HealthKit
import UIKit
import XCTest
@testable import Peptide

final class CardioWorkoutEngineTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        c.firstWeekday = 2
        return c
    }()

    private func october(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour)) ?? Date()
    }

    private func workout(
        start: Date,
        minutes: Double,
        meters: Double? = nil,
        kcal: Double? = nil,
        source: String = "Strava"
    ) -> ImportedCardioWorkout {
        ImportedCardioWorkout(
            id: UUID(),
            activity: .running,
            start: start,
            end: start.addingTimeInterval(minutes * 60),
            duration: minutes * 60,
            distanceMeters: meters,
            activeKilocalories: kcal,
            averageHeartRate: nil,
            sourceName: source
        )
    }

    // MARK: - Activity mapping

    func test_durationLabel_matchesTheRecapFormat() {
        XCTAssertEqual(CardioWorkoutEngine.durationLabel(3_900), WorkoutRecapEngine.Duration.tracked(3_900).label)
        XCTAssertEqual(CardioWorkoutEngine.durationLabel(20), WorkoutRecapEngine.Duration.tracked(60).label,
                       "A short workout still reads as a minute")
    }

    func test_commonCardioTypes_mapToTheirOwnActivity() {
        XCTAssertEqual(CardioActivity(.running), .running)
        XCTAssertEqual(CardioActivity(.walking), .walking)
        XCTAssertEqual(CardioActivity(.cycling), .cycling)
        XCTAssertEqual(CardioActivity(.swimming), .swimming)
        XCTAssertEqual(CardioActivity(.highIntensityIntervalTraining), .hiit)
    }

    func test_relatedTypes_shareOneActivity() {
        XCTAssertEqual(CardioActivity(.handCycling), .cycling)
        XCTAssertEqual(CardioActivity(.stairClimbing), .stairs)
        XCTAssertEqual(CardioActivity(.stepTraining), .stairs)
        XCTAssertEqual(CardioActivity(.functionalStrengthTraining), .strength)
        XCTAssertEqual(CardioActivity(.pickleball), .racketSports)
        XCTAssertEqual(CardioActivity(.rugby), .teamSports)
    }

    func test_underwaterDiving_mapsToDiving() {
        XCTAssertEqual(CardioActivity(.underwaterDiving), .diving)
    }

    func test_waterAndSkatingTypes_haveTheirOwnActivity() {
        XCTAssertEqual(CardioActivity(.waterPolo), .waterSports)
        XCTAssertEqual(CardioActivity(.waterFitness), .waterSports)
        XCTAssertEqual(CardioActivity(.skatingSports), .skating)
    }

    // MARK: - Type picker

    func test_typePicker_listsEveryTypeButWorkoutExactlyOnce() {
        let listed = CardioWorkoutEngine.suggestedTypes + CardioWorkoutEngine.moreTypes()
        XCTAssertEqual(listed.count, Set(listed).count)
        XCTAssertEqual(Set(listed), Set(CardioActivity.allCases).subtracting([.other]))
    }

    func test_typePicker_suggestsDivingFirst() {
        XCTAssertEqual(CardioWorkoutEngine.suggestedTypes.first, .diving)
    }

    // MARK: - Logging exercises on a Health workout

    func test_gymLikeTypes_canLogExercises_cardioCannot() {
        XCTAssertTrue(CardioWorkoutEngine.canLogExercises(.strength))
        XCTAssertTrue(CardioWorkoutEngine.canLogExercises(.other))
        XCTAssertFalse(CardioWorkoutEngine.canLogExercises(.running))
        XCTAssertFalse(CardioWorkoutEngine.canLogExercises(.diving))
    }

    func test_loggedSession_takesTheHealthWorkoutsExactTime() {
        let watch = workout(start: october(7, 10), minutes: 25)

        let session = CardioWorkoutEngine.session(loggingExercisesFor: watch.categorized(as: .strength))

        XCTAssertEqual(session.startedAt, watch.start)
        XCTAssertEqual(session.finishedAt, watch.end)
        XCTAssertEqual(session.name, CardioActivity.strength.name)
        XCTAssertTrue(session.exercises.isEmpty)
    }

    func test_pausedHealthWorkout_loggedSessionEndsAtHealthsEndDate() {
        let start = october(7, 10)
        let paused = ImportedCardioWorkout(
            id: UUID(), activity: .strength, start: start, end: start.addingTimeInterval(3_600),
            duration: 3_000, distanceMeters: nil, activeKilocalories: nil, averageHeartRate: nil,
            sourceName: "Apple Watch"
        )

        let session = CardioWorkoutEngine.session(loggingExercisesFor: paused)

        XCTAssertEqual(session.finishedAt, start.addingTimeInterval(3_600),
                       "Ten paused minutes still pass on the clock")
    }

    func test_untypedHealthWorkout_logsAnUnnamedSession() {
        let watch = workout(start: october(7, 10), minutes: 25).categorized(as: .other)
        XCTAssertNil(CardioWorkoutEngine.session(loggingExercisesFor: watch).name)
    }

    func test_healthWorkoutWithLoggedExercises_leavesTheHealthList() {
        let logged = workout(start: october(7, 10), minutes: 25)
        let other = workout(start: october(8, 10), minutes: 40)
        let session = WorkoutSession(startedAt: logged.start, finishedAt: logged.end)
        let unrelated = WorkoutSession(startedAt: october(8, 12), finishedAt: october(8, 13))

        let shown = CardioWorkoutEngine.unlogged([logged, other], sessions: [session, unrelated])

        XCTAssertEqual(shown.map(\.id), [other.id])
    }

    func test_watchStrengthWorkoutOverlappingAtlasWorkout_leavesTheHealthList() {
        let watch = workout(start: october(7, 18), minutes: 60).categorized(as: .strength)
        let atlas = WorkoutSession(startedAt: october(7, 18).addingTimeInterval(36),
                                   finishedAt: october(7, 18).addingTimeInterval(55 * 60))

        XCTAssertTrue(CardioWorkoutEngine.unlogged([watch], sessions: [atlas]).isEmpty)
    }

    func test_runOverlappingAtlasWorkout_staysInTheHealthList() {
        let run = workout(start: october(7, 18), minutes: 60)
        // Offset start: a start matching to the second means "exercises
        // logged from this Health workout", a different rule.
        let atlas = WorkoutSession(startedAt: october(7, 18).addingTimeInterval(36),
                                   finishedAt: october(7, 19).addingTimeInterval(-60))

        XCTAssertEqual(CardioWorkoutEngine.unlogged([run], sessions: [atlas]).map(\.id), [run.id])
    }

    func test_strengthWorkoutBarelyOverlappingAtlasWorkout_staysInTheHealthList() {
        let watch = workout(start: october(7, 18), minutes: 60).categorized(as: .strength)
        let atlas = WorkoutSession(startedAt: october(7, 18).addingTimeInterval(50 * 60),
                                   finishedAt: october(7, 20))

        XCTAssertEqual(CardioWorkoutEngine.unlogged([watch], sessions: [atlas]).map(\.id), [watch.id])
    }

    func test_watchStrengthWorkoutToday_countsAsTrained() {
        let watch = workout(start: october(7, 18), minutes: 60).categorized(as: .strength)
        let today = october(7, 0)..<october(8, 0)

        XCTAssertTrue(CardioWorkoutEngine.hasUnloggedGymWorkout([watch], sessions: [], in: today))
    }

    func test_runOrYesterdaysLift_doesNotCountAsTrained() {
        let run = workout(start: october(7, 7), minutes: 30)
        let yesterday = workout(start: october(6, 18), minutes: 60).categorized(as: .strength)
        let today = october(7, 0)..<october(8, 0)

        XCTAssertFalse(CardioWorkoutEngine.hasUnloggedGymWorkout([run, yesterday], sessions: [], in: today))
    }

    func test_strengthWorkoutAlreadyInAtlas_isNotCountedAgain() {
        let watch = workout(start: october(7, 18), minutes: 60).categorized(as: .strength)
        let atlas = WorkoutSession(startedAt: october(7, 18), finishedAt: october(7, 19))
        let today = october(7, 0)..<october(8, 0)

        XCTAssertFalse(CardioWorkoutEngine.hasUnloggedGymWorkout([watch], sessions: [atlas], in: today))
    }

    func test_unlistedType_mapsToOther() {
        XCTAssertEqual(CardioActivity(.archery), .other)
        XCTAssertEqual(CardioActivity(.fishing), .other)
    }

    func test_everyActivity_hasANameAndAnExistingSymbol() {
        for activity in CardioActivity.allCases {
            XCTAssertFalse(activity.name.isEmpty, "\(activity) has no name")
            XCTAssertNotNil(UIImage(systemName: activity.symbol), "\(activity) symbol \(activity.symbol) doesn't exist")
        }
    }

    func test_activityNames_areDistinct() {
        let names = CardioActivity.allCases.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
    }

    // MARK: - Distance

    func test_metricDistance_isInKilometres() throws {
        let distance = try XCTUnwrap(CardioWorkoutEngine.distance(meters: 5_230, unit: .metric))
        XCTAssertEqual(distance.unit, .kilometers)
        XCTAssertEqual(distance.value, 5.23, accuracy: 0.0001)
    }

    func test_imperialDistance_isInMiles() throws {
        let distance = try XCTUnwrap(CardioWorkoutEngine.distance(meters: 1_609.344, unit: .imperial))
        XCTAssertEqual(distance.unit, .miles)
        XCTAssertEqual(distance.value, 1, accuracy: 0.0001)
    }

    func test_missingOrZeroDistance_hasNoLabel() {
        XCTAssertNil(CardioWorkoutEngine.distanceLabel(meters: nil, unit: .metric))
        XCTAssertNil(CardioWorkoutEngine.distanceLabel(meters: 0, unit: .metric))
    }

    func test_shortDistanceLabel_showsTwoDecimalsInTheLocale() throws {
        let label = try XCTUnwrap(
            CardioWorkoutEngine.distanceLabel(meters: 5_230, unit: .metric, locale: Locale(identifier: "sv_SE"))
        )
        XCTAssertTrue(label.contains("5,23"), label)
        XCTAssertTrue(label.contains("km"), label)
    }

    func test_longDistanceLabel_showsOneDecimal() throws {
        let label = try XCTUnwrap(
            CardioWorkoutEngine.distanceLabel(meters: 42_195, unit: .metric, locale: Locale(identifier: "en_US"))
        )
        XCTAssertTrue(label.contains("42.2"), label)
        XCTAssertFalse(label.contains("42.20"), label)
    }

    // MARK: - Weekly minutes

    func test_minutesThisWeek_countsOnlyWorkoutsStartedThisWeek() {
        // Wednesday 28 Oct 2026; the week runs Monday 26 Oct – Sunday 1 Nov.
        let now = october(28, 12)
        let workouts = [
            workout(start: october(26, 7), minutes: 30),
            workout(start: october(28, 6), minutes: 45.4),
            workout(start: october(25, 18), minutes: 60),
        ]

        XCTAssertEqual(CardioWorkoutEngine.minutesThisWeek(workouts, now: now, calendar: calendar), 75)
    }

    func test_minutesThisWeek_withNoWorkouts_isZero() {
        XCTAssertEqual(CardioWorkoutEngine.minutesThisWeek([], now: october(28, 12), calendar: calendar), 0)
    }

    // MARK: - Labels

    func test_summary_leavesOutWhatWasNotRecorded() {
        let bare = workout(start: october(28, 6), minutes: 30, source: "Apple Watch")
        XCTAssertEqual(CardioWorkoutEngine.summary(of: bare, unit: .metric), "Apple Watch")
    }

    func test_summary_joinsDistanceEnergyAndSource() {
        let full = workout(start: october(28, 6), minutes: 30, meters: 5_000, kcal: 312.6, source: "Strava")
        let summary = CardioWorkoutEngine.summary(of: full, unit: .metric, locale: Locale(identifier: "en_US"))
        let parts = summary.components(separatedBy: " · ")

        guard parts.count == 3 else { return XCTFail("expected 3 parts, got \(parts.count): \(summary)") }
        XCTAssertTrue(parts[0].contains("5.00"), summary)
        XCTAssertTrue(parts[1].contains("313"), summary)
        XCTAssertEqual(parts[2], "Strava")
    }

    func test_energyAndHeartRate_withoutValues_haveNoLabel() {
        XCTAssertNil(CardioWorkoutEngine.energyLabel(nil))
        XCTAssertNil(CardioWorkoutEngine.energyLabel(0.4))
        XCTAssertNil(CardioWorkoutEngine.heartRateLabel(nil))
        XCTAssertNil(CardioWorkoutEngine.heartRateLabel(0))
    }
}
