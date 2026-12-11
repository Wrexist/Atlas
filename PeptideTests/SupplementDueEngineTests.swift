import XCTest
@testable import Peptide

final class SupplementDueEngineTests: XCTestCase {

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    /// 2026-12-15 at the given time, Stockholm.
    private func december(_ hour: Int, _ minute: Int = 0, day: Int = 15) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    private func supplement(
        _ name: String,
        at minuteOfDay: Int? = nil,
        moment: SupplementMoment? = nil,
        takenToday: Bool = false,
        createdOn createdDay: Int = 1
    ) -> Supplement {
        Supplement(
            name: name,
            minuteOfDay: minuteOfDay,
            takenDays: takenToday ? [SupplementEngine.dayKey(for: december(12), calendar: calendar)] : [],
            createdAt: december(0, day: createdDay),
            moment: moment
        )
    }

    private func selection(_ supplements: [Supplement], at now: Date, isTrainingOff: Bool = false) -> SupplementDueEngine.Selection {
        SupplementDueEngine.selection(supplements, now: now, calendar: calendar, isTrainingOff: isTrainingOff)
    }

    private func dueNames(_ selection: SupplementDueEngine.Selection) -> [String] {
        guard case .due(let supplements) = selection else { return [] }
        return supplements.map(\.name)
    }

    func test_pressAtBreakfast_marksOnlyTheBreakfastMoment() {
        let list = [
            supplement("Vitamin D", at: 8 * 60, moment: .breakfast),
            supplement("Omega-3", at: 8 * 60, moment: .breakfast),
            supplement("Magnesium", at: 22 * 60, moment: .bedtime),
        ]
        XCTAssertEqual(dueNames(selection(list, at: december(8, 5))), ["Vitamin D", "Omega-3"])
    }

    func test_pressShortlyBeforeTheMoment_countsAsThatMoment() {
        let list = [supplement("Vitamin D", at: 8 * 60)]
        XCTAssertEqual(dueNames(selection(list, at: december(7, 40))), ["Vitamin D"])
    }

    func test_pressLongBeforeTheFirstMoment_findsNothingDue() {
        let list = [supplement("Vitamin D", at: 8 * 60)]
        XCTAssertEqual(selection(list, at: december(6)), .nothingDue)
    }

    func test_pressAtLunch_leavesAForgottenMorningOneOpen() {
        let list = [
            supplement("Vitamin D", at: 8 * 60),
            supplement("Iron", at: 12 * 60),
        ]
        XCTAssertEqual(dueNames(selection(list, at: december(12, 10))), ["Iron"])
    }

    func test_currentMomentAlreadyTaken_reportsAlreadyTakenWithoutReachingBack() {
        let list = [
            supplement("Vitamin D", at: 8 * 60),
            supplement("Iron", at: 12 * 60, takenToday: true),
        ]
        XCTAssertEqual(selection(list, at: december(13)), .alreadyTaken)
    }

    func test_partlyTakenMoment_marksOnlyTheOpenOnes() {
        let list = [
            supplement("Vitamin D", at: 8 * 60, takenToday: true),
            supplement("Omega-3", at: 8 * 60),
        ]
        XCTAssertEqual(dueNames(selection(list, at: december(8))), ["Omega-3"])
    }

    func test_timesWithinHalfAnHour_countAsOneMoment() {
        let list = [
            supplement("Creatine", at: 7 * 60 + 40),
            supplement("Vitamin D", at: 8 * 60),
        ]
        XCTAssertEqual(dueNames(selection(list, at: december(8, 5))), ["Creatine", "Vitamin D"])
    }

    func test_preWorkoutOnATrainingOffDay_isHeld() {
        let list = [
            supplement("Caffeine", at: 17 * 60, moment: .preWorkout),
            supplement("Iron", at: 12 * 60),
        ]
        XCTAssertEqual(dueNames(selection(list, at: december(17), isTrainingOff: true)), ["Iron"])
        XCTAssertEqual(dueNames(selection(list, at: december(17))), ["Caffeine"])
    }

    func test_listWithoutTimes_marksEveryOpenOne() {
        let list = [
            supplement("Creatine"),
            supplement("Zinc", takenToday: true),
        ]
        XCTAssertEqual(dueNames(selection(list, at: december(9))), ["Creatine"])
    }

    func test_timedList_leavesItsUntimedOnesToTheApp() {
        let list = [
            supplement("Creatine"),
            supplement("Vitamin D", at: 8 * 60),
        ]
        XCTAssertEqual(dueNames(selection(list, at: december(8))), ["Vitamin D"])
    }

    func test_supplementAddedAfterToday_isNotDue() {
        let list = [supplement("Vitamin D", at: 8 * 60, createdOn: 16)]
        XCTAssertEqual(selection(list, at: december(8)), .nothingDue)
    }

    func test_emptyList_findsNothingDue() {
        XCTAssertEqual(selection([], at: december(8)), .nothingDue)
    }
}
