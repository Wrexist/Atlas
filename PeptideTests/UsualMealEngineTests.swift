import XCTest
@testable import Peptide

/// Which meal counts as the user's usual in a slot.
final class UsualMealEngineTests: XCTestCase {

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return c
    }()

    /// 2026-10-`day` at `hour`; the 19th is a Monday.
    private func october(_ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour)) ?? Date()
    }

    private func meal(_ name: String, _ day: Int, _ category: MealCategory = .lunch, hour: Int = 12) -> MealEntry {
        MealEntry(date: october(day, hour), category: category, name: name, calories: 500, proteinG: 30, carbsG: 50, fatG: 15, source: .manual)
    }

    func test_mealLoggedOnThreeDays_isTheUsual_newestDayWins() {
        let history = [meal("Chicken and rice", 12), meal("Chicken and rice", 14), meal("Chicken and rice", 16), meal("Pizza", 18)]

        let usual = UsualMealEngine.usualDay(for: .lunch, on: october(19), in: history, calendar: calendar)

        XCTAssertEqual(usual, calendar.startOfDay(for: october(16)))
    }

    func test_twoDaysOnly_isNoUsualYet() {
        let history = [meal("Chicken and rice", 14), meal("Chicken and rice", 16)]

        XCTAssertNil(UsualMealEngine.usualDay(for: .lunch, on: october(19), in: history, calendar: calendar))
    }

    func test_sameFoodsInAnyOrderOrCase_countAsOneMeal() {
        let history = [
            meal("Rice", 12), meal("Chicken", 12),
            meal("chicken ", 14), meal("rice", 14),
            meal("Chicken", 16), meal("Rice", 16),
        ]

        XCTAssertEqual(UsualMealEngine.usualDay(for: .lunch, on: october(19), in: history, calendar: calendar), calendar.startOfDay(for: october(16)))
    }

    func test_otherSlotsTodayAndOldDays_areIgnored() {
        let history = [meal("Oats", 12, .breakfast), meal("Oats", 14, .breakfast), meal("Oats", 16, .breakfast)]
            + [meal("Soup", 19), meal("Soup", 19, hour: 13), meal("Soup", 36)]
            + [1, 2, 3].map { meal("Stew", $0) }

        // November 5th: four weeks back reaches October 8th.
        XCTAssertNil(UsualMealEngine.usualDay(for: .lunch, on: october(36), in: history, calendar: calendar))
    }

    func test_moreFrequentMeal_beatsANewerOne() {
        let history = [4, 6, 8, 10].map { meal("Box", $0) } + [13, 15, 17].map { meal("Salad", $0) }

        XCTAssertEqual(UsualMealEngine.usualDay(for: .lunch, on: october(19), in: history, calendar: calendar), calendar.startOfDay(for: october(10)))
    }

    func test_workdaysAndDaysOff_keepTheirOwnUsual() {
        let workdays = [12, 13, 14, 15, 16].map { meal("Lunch box", $0) }
        let weekends = [10, 11, 17].map { meal("Burger", $0) }
        let isWorkday: (Date) -> Bool = { ![1, 7].contains(self.calendar.component(.weekday, from: $0)) }

        let monday = UsualMealEngine.usualDay(for: .lunch, on: october(19), in: workdays + weekends, isWorkday: isWorkday, calendar: calendar)
        let saturday = UsualMealEngine.usualDay(for: .lunch, on: october(24), in: workdays + weekends, isWorkday: isWorkday, calendar: calendar)

        XCTAssertEqual(monday, calendar.startOfDay(for: october(16)))
        XCTAssertEqual(saturday, calendar.startOfDay(for: october(17)))
    }

    func test_unnamedMeals_areNeverTheUsual() {
        let history = [12, 14, 16].map { meal(" ", $0) }

        XCTAssertNil(UsualMealEngine.usualDay(for: .lunch, on: october(19), in: history, calendar: calendar))
    }

    func test_sourceDay_fallsBackToYesterdayWithoutAUsual() {
        let source = UsualMealEngine.sourceDay(for: .dinner, on: october(19, 18), in: [], schedule: nil, calendar: calendar)

        XCTAssertEqual(source?.day, calendar.startOfDay(for: october(18)))
        XCTAssertEqual(source?.isUsual, false)
    }

    func test_snacksOnFiveAfternoons_setTheUsualSnackTime() {
        let history = [15, 15, 16, 15, 16].enumerated().map { meal("Yoghurt", 12 + $0.offset, .snack, hour: $0.element) }
            + [meal("Apple", 12, .snack, hour: 9), meal("Bar", 12, .snack, hour: 17)]

        XCTAssertEqual(UsualMealEngine.usualSnackMinute(before: october(19), in: history, calendar: calendar), 15 * 60)
    }

    func test_fourAfternoons_isNoUsualSnackTimeYet() {
        let history = (12...15).map { meal("Yoghurt", $0, .snack, hour: 15) }

        XCTAssertNil(UsualMealEngine.usualSnackMinute(before: october(19), in: history, calendar: calendar))
    }

    func test_snacksTheClockFiledAsLunchOrDinner_countToo() {
        // Lunch at noon and dinner at 19:00 each day; the afternoon bite
        // logged with the default category lands in lunch at 15 and in
        // dinner at 16.
        let history = (12...16).flatMap { day -> [MealEntry] in
            let snack = day.isMultiple(of: 2)
                ? MealEntry(date: october(day, 15), category: .lunch, name: "Yoghurt", calories: 150, proteinG: 15, carbsG: 10, fatG: 3, source: .manual)
                : MealEntry(date: october(day, 16), category: .dinner, name: "Yoghurt", calories: 150, proteinG: 15, carbsG: 10, fatG: 3, source: .manual)
            return [meal("Chicken and rice", day), meal("Salmon", day, .dinner, hour: 19), snack]
        }

        XCTAssertEqual(UsualMealEngine.usualSnackMinute(before: october(19), in: history, calendar: calendar), 15 * 60)
    }

    func test_aLateLunchAlone_isNotASnack() {
        let history = (12...16).map { meal("Chicken and rice", $0, hour: 14) }

        XCTAssertNil(UsualMealEngine.usualSnackMinute(before: october(19), in: history, calendar: calendar))
    }
}
