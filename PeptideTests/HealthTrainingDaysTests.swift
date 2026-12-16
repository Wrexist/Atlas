import XCTest
@testable import Peptide

@MainActor
final class HealthTrainingDaysTests: XCTestCase {

    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 12) -> Date {
        stockholm.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func workout(_ activity: CardioActivity, on day: Int) -> ImportedCardioWorkout {
        ImportedCardioWorkout(
            id: UUID(), activity: activity, start: date(day, 7), end: date(day, 8),
            duration: 3600, distanceMeters: nil, activeKilocalories: nil, averageHeartRate: nil,
            sourceName: "Apple Watch"
        )
    }

    func test_trainingDays_leaveOutWalksAndCooldowns() {
        let read = ExternalWorkoutRead(
            [workout(.running, on: 10), workout(.walking, on: 11), workout(.cooldown, on: 12), workout(.strength, on: 13)],
            at: date(14), calendar: stockholm
        )
        XCTAssertEqual(read.trainingDays, [stockholm.startOfDay(for: date(10)), stockholm.startOfDay(for: date(13))])
        XCTAssertEqual(read.days.count, 4)
    }

    /// A week of runs only Health has counts as trained in the weekly
    /// check-in, not as "book your 4 workouts".
    func test_withHealthTrainingDays_weekOfRunsCounts() {
        let health = Set([9, 11, 13].map { stockholm.startOfDay(for: date($0)) })
        let dates = DataStore.withHealthTrainingDays([], health: health, in: date(8, 0)..<date(15), calendar: stockholm)
        XCTAssertEqual(dates.count, 3)
    }

    func test_withHealthTrainingDays_dayTrainedInBoth_countsOnce() {
        let atlas = [date(11, 17)]
        let health: Set<Date> = [stockholm.startOfDay(for: date(11)), stockholm.startOfDay(for: date(12))]
        let dates = DataStore.withHealthTrainingDays(atlas, health: health, in: date(8, 0)..<date(15), calendar: stockholm)
        XCTAssertEqual(dates, [date(11, 17), stockholm.startOfDay(for: date(12))])
    }

    func test_withHealthTrainingDays_outsideTheWindow_isLeftOut() {
        let health: Set<Date> = [stockholm.startOfDay(for: date(2))]
        XCTAssertTrue(DataStore.withHealthTrainingDays([], health: health, in: date(8, 0)..<date(15), calendar: stockholm).isEmpty)
    }
}
