import XCTest
@testable import Peptide

/// The exercise page's "142 kg e1RM, +6 kg since day 1" row and its curve.
final class StrengthCurveEngineTests: XCTestCase {

    private let squat = "Barbell_Squat"
    private let day = 86_400.0
    private let origin = Date(timeIntervalSince1970: 1_798_761_600) // 2027-01-01 00:00 UTC

    private func session(dayOffset: Double, _ sets: [SetEntry], exerciseID: String? = nil) -> WorkoutSession {
        let start = origin.addingTimeInterval(dayOffset * day + 3_600)
        return WorkoutSession(startedAt: start, finishedAt: start.addingTimeInterval(3_600), exercises: [
            WorkoutExerciseEntry(exerciseID: exerciseID ?? squat, index: 0, sets: sets),
        ])
    }

    private func set(_ kg: Double, _ reps: Int, warmup: Bool = false, completed: Bool = true) -> SetEntry {
        SetEntry(index: 1, weightKg: kg, reps: reps, completed: completed, isWarmup: warmup)
    }

    func test_curve_fewerThanThreeWorkouts_isNil() {
        let sessions = [session(dayOffset: 0, [set(100, 5)]), session(dayOffset: 2, [set(100, 6)])]
        XCTAssertNil(StrengthCurveEngine.curve(sessions, exerciseID: squat, isBodyweight: false, programStart: nil))
    }

    func test_points_bestEstimatedMaxPerWorkout_ignoresWarmupsAndHighReps() throws {
        let points = StrengthCurveEngine.points(
            [session(dayOffset: 0, [set(140, 1, warmup: true), set(100, 5), set(60, 20)])],
            exerciseID: squat,
            metric: .oneRepMax
        )
        let best = try XCTUnwrap(points.first?.value)
        XCTAssertEqual(best, 100 * (1 + 5.0 / 30), accuracy: 0.001)
    }

    func test_curve_measuresFromFirstWorkoutOnOrAfterDayOne() throws {
        let sessions = [
            session(dayOffset: -10, [set(90, 5)]),
            session(dayOffset: 1, [set(100, 1)]),
            session(dayOffset: 8, [set(104, 1)]),
            session(dayOffset: 15, [set(106, 1)]),
        ]
        let curve = try XCTUnwrap(StrengthCurveEngine.curve(sessions, exerciseID: squat, isBodyweight: false, programStart: origin))
        XCTAssertTrue(curve.fromDayOne)
        XCTAssertEqual(curve.baseline.value, 100)
        XCTAssertEqual(try XCTUnwrap(curve.change), 6, accuracy: 0.001)
    }

    func test_curve_liftFirstDoneWeeksIntoThePeriod_isNotCalledDayOne() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let sessions = [
            session(dayOffset: 40, [set(100, 1)]),
            session(dayOffset: 44, [set(104, 1)]),
            session(dayOffset: 48, [set(106, 1)]),
        ]
        let curve = try XCTUnwrap(StrengthCurveEngine.curve(
            sessions, exerciseID: squat, isBodyweight: false, programStart: origin, calendar: calendar
        ))
        XCTAssertFalse(curve.fromDayOne)
        XCTAssertEqual(curve.baseline.value, 100)
        XCTAssertEqual(try XCTUnwrap(curve.change), 6, accuracy: 0.001)
    }

    func test_curve_noProgram_measuresFromFirstWorkout() throws {
        let sessions = [
            session(dayOffset: 0, [set(100, 1)]),
            session(dayOffset: 3, [set(102, 1)]),
            session(dayOffset: 6, [set(103, 1)]),
        ]
        let curve = try XCTUnwrap(StrengthCurveEngine.curve(sessions, exerciseID: squat, isBodyweight: false, programStart: nil))
        XCTAssertFalse(curve.fromDayOne)
        XCTAssertEqual(try XCTUnwrap(curve.change), 3, accuracy: 0.001)
    }

    func test_curve_dayOneIsLatestWorkout_hasNoChange() throws {
        let sessions = [
            session(dayOffset: -9, [set(100, 1)]),
            session(dayOffset: -5, [set(101, 1)]),
            session(dayOffset: 0, [set(102, 1)]),
        ]
        let curve = try XCTUnwrap(StrengthCurveEngine.curve(sessions, exerciseID: squat, isBodyweight: false, programStart: origin))
        XCTAssertNil(curve.change)
    }

    func test_curve_bodyweightLift_countsMostReps() throws {
        let pullUp = "Pullups"
        let sessions = [
            session(dayOffset: 0, [set(0, 8), set(0, 10)], exerciseID: pullUp),
            session(dayOffset: 3, [set(0, 11)], exerciseID: pullUp),
            session(dayOffset: 6, [set(0, 12), set(0, 30, completed: false)], exerciseID: pullUp),
        ]
        let curve = try XCTUnwrap(StrengthCurveEngine.curve(sessions, exerciseID: pullUp, isBodyweight: true, programStart: nil))
        XCTAssertEqual(curve.metric, .reps)
        XCTAssertEqual(curve.points.map(\.value), [10, 11, 12])
        XCTAssertEqual(curve.change, 2)
    }

    func test_points_otherExercisesAndUnfinishedWorkouts_areSkipped() {
        var open = session(dayOffset: 2, [set(120, 1)])
        open.finishedAt = nil
        let points = StrengthCurveEngine.points(
            [session(dayOffset: 0, [set(100, 1)], exerciseID: "Bench"), open],
            exerciseID: squat,
            metric: .oneRepMax
        )
        XCTAssertTrue(points.isEmpty)
    }
}
