import XCTest
@testable import Peptide

final class MealDigestionEngineTests: XCTestCase {

    /// 2025-10-11 08:00 UTC.
    private let eaten = Date(timeIntervalSince1970: 1_760_169_600)

    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func minutes(_ value: Double) -> Date { eaten.addingTimeInterval(value * 60) }

    private func meal(
        _ calories: Int,
        carbs: Double = 0,
        protein: Double = 0,
        fat: Double = 0,
        fiber: Double? = nil,
        drink: Bool = false,
        at date: Date? = nil
    ) -> MealDigestionEngine.Meal {
        MealDigestionEngine.Meal(
            date: date ?? eaten,
            calories: calories,
            carbsG: carbs,
            proteinG: protein,
            fatG: fat,
            fiberG: fiber,
            isDrink: drink
        )
    }

    // MARK: - Absorption

    func test_absorption_mixedMeal_takesAboutThreeAndAHalfHours() {
        let span = MealDigestionEngine.absorption(meal(600, carbs: 70, protein: 30, fat: 20))
        XCTAssertEqual(span.start, minutes(15))
        XCTAssertGreaterThan(span.duration, 3 * 3600)
        XCTAssertLessThan(span.duration, 4 * 3600)
    }

    func test_absorption_drink_startsAtOnceAndEndsSooner() {
        let drink = MealDigestionEngine.absorption(meal(200, carbs: 50, drink: true))
        let food = MealDigestionEngine.absorption(meal(200, carbs: 50))
        XCTAssertEqual(drink.start, eaten)
        XCTAssertLessThan(drink.end, food.end)
    }

    func test_absorption_biggerAndFattierMeals_lastLonger() {
        let small = MealDigestionEngine.absorption(meal(400, fat: 10))
        let big = MealDigestionEngine.absorption(meal(900, fat: 10))
        let fatty = MealDigestionEngine.absorption(meal(900, fat: 60))
        XCTAssertLessThan(small.duration, big.duration)
        XCTAssertLessThan(big.duration, fatty.duration)
    }

    func test_absorbedCalories_overTheWholeSpan_isTheMeal() {
        let lunch = meal(700, carbs: 80, protein: 40, fat: 25)
        let span = MealDigestionEngine.absorption(lunch)
        let total = MealDigestionEngine.absorbedCalories(lunch, in: eaten..<span.end.addingTimeInterval(3600))
        XCTAssertEqual(total, 700, accuracy: 0.001)
        XCTAssertEqual(MealDigestionEngine.remainingCalories(lunch, after: eaten), 700, accuracy: 0.001)
        XCTAssertEqual(MealDigestionEngine.remainingCalories(lunch, after: span.end), 0)
    }

    func test_isFood_skipsZeroCalorieEntries() {
        XCTAssertFalse(MealDigestionEngine.isFood(meal(0, drink: true)))
        XCTAssertTrue(MealDigestionEngine.isFood(meal(MealDigestionEngine.minimumCalories)))
    }

    // MARK: - Blood sugar

    func test_fastLoad_proteinFatAndFibre_flattenIt() {
        let plain = MealDigestionEngine.fastLoad(meal(400, carbs: 100, fiber: 0))
        let mixed = MealDigestionEngine.fastLoad(meal(700, carbs: 100, protein: 40, fat: 25, fiber: 8))
        XCTAssertEqual(plain, 60, accuracy: 0.001)
        XCTAssertLessThan(mixed, plain / 2)
    }

    func test_fastLoad_followsWhatTheFoodsAre() {
        var rice = meal(700, carbs: 100, protein: 30, fat: 15)
        rice.fastCarbsG = 80
        var lentils = rice
        lentils.fastCarbsG = 35
        XCTAssertGreaterThan(MealDigestionEngine.fastLoad(rice), MealDigestionEngine.fastLoad(meal(700, carbs: 100, protein: 30, fat: 15)))
        XCTAssertLessThan(MealDigestionEngine.fastLoad(lentils), MealDigestionEngine.fastLoad(meal(700, carbs: 100, protein: 30, fat: 15)))
    }

    func test_sugarDip_sodaDipsAroundTwoAndAHalfHours() {
        let soda = meal(210, carbs: 53, drink: true)
        XCTAssertEqual(MealDigestionEngine.sugarDip(soda, at: minutes(45)), 0)
        let deepest = MealDigestionEngine.sugarDip(soda, at: minutes(150))
        XCTAssertEqual(deepest, (0.8 * 53 - MealDigestionEngine.dipFreeGrams) * MealDigestionEngine.dipPerGram, accuracy: 0.001)
        XCTAssertEqual(MealDigestionEngine.sugarDip(soda, at: minutes(240)), 0)
    }

    func test_sugarDip_balancedMeal_doesNotDip() {
        let balanced = meal(600, carbs: 50, protein: 40, fat: 20)
        XCTAssertEqual(MealDigestionEngine.sugarDip(balanced, at: minutes(160)), 0)
    }

    func test_sugarDip_neverPastTheCap() {
        let candy = meal(1000, carbs: 250, fiber: 0, drink: true)
        XCTAssertEqual(MealDigestionEngine.sugarDip(candy, at: minutes(150)), MealDigestionEngine.maxDip, accuracy: 0.001)
    }

    // MARK: - Drowsiness

    func test_slump_usualSizedMeal_isSmall_bigMealIsMore() {
        let usual = MealDigestionEngine.slump(meal(300), at: minutes(75), calorieTarget: 2400, calendar: utc)
        let big = MealDigestionEngine.slump(meal(1200), at: minutes(80), calorieTarget: 2400, calendar: utc)
        XCTAssertEqual(usual, 0)
        XCTAssertGreaterThan(big, 2)
    }

    func test_slump_earlyAfternoon_isDeeper() {
        let morning = meal(1000, fat: 30, at: utc.date(bySettingHour: 8, minute: 0, second: 0, of: eaten))
        let lunch = meal(1000, fat: 30, at: utc.date(bySettingHour: 12, minute: 0, second: 0, of: eaten))
        let peak = 75 * MealDigestionEngine.slowdown(morning) * 60
        let atMorningPeak = MealDigestionEngine.slump(morning, at: morning.date.addingTimeInterval(peak), calorieTarget: 2400, calendar: utc)
        let atLunchPeak = MealDigestionEngine.slump(lunch, at: lunch.date.addingTimeInterval(peak), calorieTarget: 2400, calendar: utc)
        XCTAssertEqual(atLunchPeak, atMorningPeak * MealDigestionEngine.afternoonBoost, accuracy: 0.001)
    }

    func test_slump_isCapped_andPassesWithinFiveHours() {
        let feast = meal(2500, fat: 120)
        XCTAssertEqual(MealDigestionEngine.slump(feast, at: minutes(100), calorieTarget: 2000, calendar: utc), MealDigestionEngine.maxSlump, accuracy: 0.5)
        XCTAssertEqual(MealDigestionEngine.slump(feast, at: minutes(300), calorieTarget: 2000, calendar: utc), 0)
    }

    func test_slump_smallDrink_none() {
        let latte = meal(180, carbs: 15, protein: 9, fat: 8, drink: true)
        XCTAssertEqual(MealDigestionEngine.slump(latte, at: minutes(75), calorieTarget: 2400, calendar: utc), 0)
    }
}
