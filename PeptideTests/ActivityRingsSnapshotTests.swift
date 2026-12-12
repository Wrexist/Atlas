import HealthKit
import XCTest
@testable import Peptide

final class ActivityRingsSnapshotTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .gmt
        return calendar
    }

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)) ?? .distantPast
    }

    private func snapshot(day: Int) -> ActivityRingsSnapshot {
        ActivityRingsSnapshot(
            day: calendar.startOfDay(for: date(day, 12)),
            move: .init(value: 712, goal: 600),
            moveUnit: .kilocalories,
            exercise: .init(value: 24, goal: 30),
            stand: .init(value: 8, goal: 12)
        )
    }

    func test_forDisplay_sameDay_keepsTheRings() {
        let rings = snapshot(day: 11)
        XCTAssertEqual(rings.forDisplay(at: date(11, 23), calendar: calendar), rings)
    }

    func test_forDisplay_afterMidnight_emptiesRingsButKeepsGoals() {
        let shown = snapshot(day: 11).forDisplay(at: date(12, 0), calendar: calendar)
        XCTAssertEqual(shown.day, calendar.startOfDay(for: date(12, 0)))
        XCTAssertEqual(shown.move, .init(value: 0, goal: 600))
        XCTAssertEqual(shown.exercise, .init(value: 0, goal: 30))
        XCTAssertEqual(shown.stand, .init(value: 0, goal: 12))
        XCTAssertEqual(shown.moveUnit, .kilocalories)
    }

    func test_progress_pastGoal_runsASecondLap() {
        XCTAssertEqual(snapshot(day: 11).move.progress, 712.0 / 600.0, accuracy: 0.0001)
    }

    func test_progress_withoutGoal_isEmptyNotInfinite() {
        XCTAssertEqual(ActivityRingsSnapshot.Ring(value: 40, goal: 0).progress, 0)
    }

    func test_encodedSnapshot_decodesUnchanged() throws {
        let rings = snapshot(day: 11)
        XCTAssertEqual(try ActivityRingsSnapshot.decoded(from: rings.encoded()), rings)
    }

    func test_activityRings_fromCalorieSummary_roundsToWholeFigures() {
        let summary = HKActivitySummary()
        summary.activityMoveMode = .activeEnergy
        summary.activeEnergyBurned = HKQuantity(unit: .kilocalorie(), doubleValue: 412.6)
        summary.activeEnergyBurnedGoal = HKQuantity(unit: .kilocalorie(), doubleValue: 600)
        summary.appleExerciseTime = HKQuantity(unit: .minute(), doubleValue: 23.7)
        summary.exerciseTimeGoal = HKQuantity(unit: .minute(), doubleValue: 30)
        summary.appleStandHours = HKQuantity(unit: .count(), doubleValue: 8)
        summary.standHoursGoal = HKQuantity(unit: .count(), doubleValue: 12)
        let day = calendar.startOfDay(for: date(11, 12))

        let rings = HealthKitService.activityRings(from: summary, day: day)

        XCTAssertEqual(rings.moveUnit, .kilocalories)
        XCTAssertEqual(rings.move, .init(value: 413, goal: 600))
        XCTAssertEqual(rings.exercise, .init(value: 24, goal: 30))
        XCTAssertEqual(rings.stand, .init(value: 8, goal: 12))
        XCTAssertEqual(rings.day, day)
    }

    func test_activityRings_fromMoveTimeSummary_countsMoveInMinutes() {
        let summary = HKActivitySummary()
        summary.activityMoveMode = .appleMoveTime
        summary.appleMoveTime = HKQuantity(unit: .minute(), doubleValue: 45)
        summary.appleMoveTimeGoal = HKQuantity(unit: .minute(), doubleValue: 60)
        summary.appleExerciseTime = HKQuantity(unit: .minute(), doubleValue: 10)
        summary.exerciseTimeGoal = HKQuantity(unit: .minute(), doubleValue: 30)
        summary.appleStandHours = HKQuantity(unit: .count(), doubleValue: 3)
        summary.standHoursGoal = HKQuantity(unit: .count(), doubleValue: 12)

        let rings = HealthKitService.activityRings(from: summary, day: date(11, 0))

        XCTAssertEqual(rings.moveUnit, .minutes)
        XCTAssertEqual(rings.move, .init(value: 45, goal: 60))
    }
}
