import XCTest
@testable import Peptide

final class CaffeineEngineTests: XCTestCase {

    private let morning = Date(timeIntervalSince1970: 1_760_162_400)

    private func at(hours: Double) -> Date { morning.addingTimeInterval(hours * 3600) }

    func test_milligrams_peaksWithinTheHourThenHalvesInFiveHours() {
        let cup = [CaffeineEngine.Dose(date: morning, milligrams: 100)]
        let peak = CaffeineEngine.milligrams(cup, at: at(hours: 1))
        XCTAssertGreaterThan(peak, 85)
        XCTAssertEqual(CaffeineEngine.milligrams(cup, at: at(hours: 6)), peak / 2, accuracy: 2)
        XCTAssertEqual(CaffeineEngine.milligrams(cup, at: at(hours: -1)), 0)
    }

    func test_lift_isCapped() {
        let lots = (0..<5).map { CaffeineEngine.Dose(date: at(hours: Double($0) / 10), milligrams: 300) }
        XCTAssertEqual(CaffeineEngine.lift(lots, at: at(hours: 1.5)), CaffeineEngine.maxLift)
    }

    func test_lift_oneCoffee_isAFewPoints() {
        let cup = [CaffeineEngine.Dose(date: morning, milligrams: 80)]
        let lift = CaffeineEngine.lift(cup, at: at(hours: 1))
        XCTAssertGreaterThan(lift, 2)
        XCTAssertLessThan(lift, 4)
    }

    func test_leftAtBedtime_warnsAboutAnAfternoonEnergyDrink() {
        let afternoon = [CaffeineEngine.Dose(date: at(hours: 9), milligrams: 160)]
        XCTAssertNotNil(CaffeineEngine.leftAtBedtime(afternoon, bedtime: at(hours: 16)))
        let breakfast = [CaffeineEngine.Dose(date: morning, milligrams: 80)]
        XCTAssertNil(CaffeineEngine.leftAtBedtime(breakfast, bedtime: at(hours: 16)))
        XCTAssertNil(CaffeineEngine.leftAtBedtime(afternoon, bedtime: nil))
    }

    func test_merged_countsACupTwoSourcesLoggedOnce() {
        let app = [CaffeineEngine.Dose(date: morning, milligrams: 80)]
        let health = [
            CaffeineEngine.Dose(date: at(hours: 0.1), milligrams: 95),
            CaffeineEngine.Dose(date: at(hours: 5), milligrams: 60),
        ]
        let merged = CaffeineEngine.merged([app, health])
        XCTAssertEqual(merged.map(\.milligrams), [80, 60])
    }

    func test_merged_keepsDifferentDosesCloseInTime() {
        let preWorkout = [CaffeineEngine.Dose(date: morning, milligrams: 200)]
        let coffee = [CaffeineEngine.Dose(date: at(hours: 0.15), milligrams: 80)]
        XCTAssertEqual(CaffeineEngine.merged([preWorkout, coffee]).count, 2)
    }

    func test_merged_keepsTwoCupsFromOneSource() {
        let doubleShot = [
            CaffeineEngine.Dose(date: morning, milligrams: 80),
            CaffeineEngine.Dose(date: at(hours: 0.1), milligrams: 80),
        ]
        XCTAssertEqual(CaffeineEngine.merged([doubleShot]).count, 2)
    }

    func test_drink_readsSwedishAndEnglishNames() {
        XCTAssertEqual(CaffeineEngine.drink(named: "Bryggkaffe med mjölk"), .coffee)
        XCTAssertEqual(CaffeineEngine.drink(named: "Caffè latte"), .milkCoffee)
        XCTAssertEqual(CaffeineEngine.drink(named: "NOCCO BCAA Caribbean"), .strongEnergyDrink)
        XCTAssertEqual(CaffeineEngine.drink(named: "Red Bull"), .energyDrink)
        XCTAssertEqual(CaffeineEngine.drink(named: "Pre workout, citron"), .preWorkout)
        XCTAssertEqual(CaffeineEngine.drink(named: "Glass of cola"), .cola)
        XCTAssertEqual(CaffeineEngine.drink(named: "Grönt te"), .tea)
        XCTAssertEqual(CaffeineEngine.drink(named: "Coca-Cola Zero"), .cola)
        XCTAssertEqual(CaffeineEngine.drink(named: "Dubbel espresso"), .espresso)
        XCTAssertEqual(CaffeineEngine.drink(named: "Chai latte"), .tea)
        XCTAssertEqual(CaffeineEngine.drink(named: "Monster Ultra White"), .energyDrink)
    }

    func test_drink_ignoresDecafAndLookalikes() {
        XCTAssertNil(CaffeineEngine.drink(named: "Koffeinfritt kaffe"))
        XCTAssertNil(CaffeineEngine.drink(named: "Rooibos te"))
        XCTAssertNil(CaffeineEngine.drink(named: "Steak"))
        XCTAssertNil(CaffeineEngine.drink(named: "Tekaka"))
        XCTAssertNil(CaffeineEngine.drink(named: "Chokladboll"))
        XCTAssertNil(CaffeineEngine.drink(named: "Kaffekaka"))
        XCTAssertNil(CaffeineEngine.drink(named: "Coffee cake"))
        XCTAssertNil(CaffeineEngine.drink(named: "Mjölk till kaffe"))
    }

    func test_milligrams_followsTheLoggedAmount() {
        XCTAssertEqual(CaffeineEngine.milligrams(in: .coffee, millilitres: 400), 180)
        XCTAssertEqual(CaffeineEngine.milligrams(in: .coffee, millilitres: nil), 90)
        XCTAssertEqual(CaffeineEngine.milligrams(in: .energyDrink, millilitres: 0), 105.6, accuracy: 0.01)
        XCTAssertEqual(CaffeineEngine.milligrams(in: .strongEnergyDrink, millilitres: 330), 181.5, accuracy: 0.01)
        // A scoop logged as 10 g is still a full serving.
        XCTAssertEqual(CaffeineEngine.milligrams(in: .preWorkout, millilitres: 10), 200)
        XCTAssertEqual(CaffeineEngine.milligrams(in: .milkCoffee, millilitres: 400), 80)
        XCTAssertEqual(CaffeineEngine.milligrams(in: .espresso, millilitres: 110), 80)
    }
}
