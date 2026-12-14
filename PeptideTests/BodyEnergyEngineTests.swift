import XCTest
@testable import Peptide

final class BodyEnergyEngineTests: XCTestCase {

    /// 2025-10-11 06:00 UTC. Whole seconds, so nothing depends on rounding.
    private let wake = Date(timeIntervalSince1970: 1_760_162_400)

    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func at(hours: Double) -> Date { wake.addingTimeInterval(hours * 3600) }

    private func inputs(
        start: Double = 80,
        hours: Double,
        configure: (inout BodyEnergyEngine.Inputs) -> Void = { _ in }
    ) -> BodyEnergyEngine.Inputs {
        var inputs = BodyEnergyEngine.Inputs(wake: wake, startEnergy: start, now: at(hours: hours))
        inputs.calendar = utc
        configure(&inputs)
        return inputs
    }

    /// Steady readings every five minutes between two times.
    private func heartRate(_ bpm: Double, from: Double, to: Double) -> [HeartRateZoneEngine.Sample] {
        stride(from: from, to: to, by: 5.0 / 60).map { HeartRateZoneEngine.Sample(date: at(hours: $0), bpm: bpm) }
    }

    private func points(_ day: BodyEnergyEngine.Day, _ factor: BodyEnergyEngine.Factor) -> Int {
        day.factors.first { $0.factor == factor }?.points ?? 0
    }

    // MARK: - Awake drain

    func test_day_atWaking_isTheMorningCharge() {
        let day = BodyEnergyEngine.day(inputs(hours: 0))
        XCTAssertEqual(day.start, 80)
        XCTAssertEqual(day.now, 80)
    }

    func test_day_quietDay_drainsAboutTwoPointsAnHour() {
        let day = BodyEnergyEngine.day(inputs(hours: 10))
        XCTAssertEqual(day.now, 58)
        XCTAssertEqual(points(day, .awake), -22)
    }

    func test_day_neverGoesBelowEmpty() {
        let day = BodyEnergyEngine.day(inputs(start: 10, hours: 12))
        XCTAssertEqual(day.now, 0)
        XCTAssertEqual(day.curve.last?.value, 0)
    }

    // MARK: - Training

    func test_day_hardHour_costsAboutTwentyPoints() {
        let day = BodyEnergyEngine.day(inputs(hours: 3) {
            $0.workouts = [.init(start: self.at(hours: 1), end: self.at(hours: 2), effort: 7)]
        })
        XCTAssertEqual(points(day, .training), -21)
    }

    func test_day_harderWorkout_drainsMore() {
        let easy = BodyEnergyEngine.day(inputs(hours: 3) {
            $0.workouts = [.init(start: self.at(hours: 1), end: self.at(hours: 2), effort: 3)]
        })
        let hard = BodyEnergyEngine.day(inputs(hours: 3) {
            $0.workouts = [.init(start: self.at(hours: 1), end: self.at(hours: 2), effort: 9)]
        })
        XCTAssertLessThan(points(hard, .training), points(easy, .training))
    }

    /// No rating: the heart rate during the workout sets its effort.
    func test_day_unratedWorkout_readsEffortFromHeartRate() {
        let workout = BodyEnergyEngine.Workout(start: at(hours: 1), end: at(hours: 2), effort: nil)
        let calm = BodyEnergyEngine.day(inputs(hours: 3) {
            $0.workouts = [workout]
            $0.restingHeartRate = 55
            $0.heartRate = self.heartRate(95, from: 1, to: 2)
        })
        let intense = BodyEnergyEngine.day(inputs(hours: 3) {
            $0.workouts = [workout]
            $0.restingHeartRate = 55
            $0.heartRate = self.heartRate(170, from: 1, to: 2)
        })
        XCTAssertLessThan(points(intense, .training), points(calm, .training))
    }

    // MARK: - Heart rate outside workouts

    func test_day_raisedHeartRateOutsideAWorkout_drainsAsStrain() {
        let day = BodyEnergyEngine.day(inputs(hours: 2) {
            $0.restingHeartRate = 55
            $0.heartRate = self.heartRate(100, from: 0, to: 2)
        })
        XCTAssertLessThan(points(day, .strain), 0)
    }

    func test_day_calmRest_chargesFasterThanTheAwakeDrain() {
        let day = BodyEnergyEngine.day(inputs(start: 50, hours: 2) {
            $0.restingHeartRate = 55
            $0.heartRate = self.heartRate(58, from: 0, to: 2)
        })
        XCTAssertGreaterThan(day.now, 50)
        XCTAssertGreaterThan(points(day, .rest), 0)
    }

    func test_day_staleHeartRate_countsNeitherWay() {
        let day = BodyEnergyEngine.day(inputs(hours: 3) {
            $0.restingHeartRate = 55
            $0.heartRate = [.init(date: self.wake.addingTimeInterval(-3600), bpm: 120)]
        })
        XCTAssertEqual(points(day, .strain), 0)
    }

    // MARK: - Naps

    func test_day_nap_recharges() {
        let day = BodyEnergyEngine.day(inputs(start: 40, hours: 8) {
            $0.naps = [DateInterval(start: self.at(hours: 6), duration: 3600)]
        })
        XCTAssertEqual(points(day, .nap), 9)
    }

    func test_day_neverChargesPastFull() {
        let day = BodyEnergyEngine.day(inputs(start: 98, hours: 3) {
            $0.naps = [DateInterval(start: self.wake, duration: 3 * 3600)]
        })
        XCTAssertEqual(day.now, 100)
    }

    // MARK: - Food and water

    private func meal(_ hours: Double, _ calories: Int, carbs: Double = 0, protein: Double = 0, fat: Double = 0) -> BodyEnergyEngine.Meal {
        BodyEnergyEngine.Meal(date: at(hours: hours), calories: calories, carbsG: carbs, proteinG: protein, fatG: fat)
    }

    func test_day_foodNotLogged_bringsNoHunger() {
        let day = BodyEnergyEngine.day(inputs(hours: 9))
        XCTAssertEqual(points(day, .hunger), 0)
    }

    func test_day_hunger_startsThreeHoursAfterWaking() {
        let early = BodyEnergyEngine.day(inputs(hours: 3) { $0.tracksFood = true })
        let later = BodyEnergyEngine.day(inputs(hours: 4) { $0.tracksFood = true })
        XCTAssertEqual(points(early, .hunger), 0)
        XCTAssertLessThan(points(later, .hunger), 0)
    }

    func test_day_fasting_hungerLevelsOff() {
        let day = BodyEnergyEngine.day(inputs(hours: 15) { $0.tracksFood = true })
        XCTAssertEqual(points(day, .hunger), -Int(BodyEnergyEngine.maxHunger))
    }

    func test_day_lateMeal_paysBackTheHunger() {
        let day = BodyEnergyEngine.day(inputs(hours: 10) {
            $0.tracksFood = true
            $0.meals = [self.meal(5.5, 950, carbs: 95, protein: 45, fat: 40)]
        })
        XCTAssertLessThan(points(day, .hunger), 0)
        XCTAssertEqual(points(day, .food), -points(day, .hunger))
    }

    func test_day_breakfast_addsNothingWithoutHunger() {
        let day = BodyEnergyEngine.day(inputs(hours: 3) {
            $0.tracksFood = true
            $0.meals = [self.meal(0.5, 550, carbs: 60, protein: 35, fat: 18)]
        })
        XCTAssertEqual(points(day, .food), 0)
        XCTAssertEqual(points(day, .hunger), 0)
    }

    func test_day_smallSnack_doesNotResetHunger() {
        let plain = BodyEnergyEngine.day(inputs(hours: 8) { $0.tracksFood = true })
        let snacked = BodyEnergyEngine.day(inputs(hours: 8) {
            $0.tracksFood = true
            $0.meals = [self.meal(4, 60)]
        })
        XCTAssertEqual(points(snacked, .hunger), points(plain, .hunger))
    }

    func test_day_zeroCalorieEntry_isIgnored() {
        let plain = BodyEnergyEngine.day(inputs(hours: 8) { $0.tracksFood = true })
        let water = BodyEnergyEngine.day(inputs(hours: 8) {
            $0.tracksFood = true
            $0.meals = [self.meal(7.9, 0)]
        })
        XCTAssertEqual(water, plain)
        XCTAssertNil(water.digesting)
    }

    func test_day_bigMeal_slumpsAndThenPasses() {
        let lunch = meal(5, 1100, carbs: 150, protein: 30, fat: 35)
        let during = BodyEnergyEngine.day(inputs(hours: 6.5) { $0.meals = [lunch]; $0.calorieTarget = 2500 })
        let after = BodyEnergyEngine.day(inputs(hours: 10) { $0.meals = [lunch]; $0.calorieTarget = 2500 })
        XCTAssertLessThan(points(during, .meal), 0)
        XCTAssertEqual(points(after, .meal), 0)
        XCTAssertEqual(points(after, .sugar), 0)
    }

    func test_day_overlappingFeasts_slumpStaysCapped() {
        let day = BodyEnergyEngine.day(inputs(hours: 7.5) {
            $0.meals = [self.meal(5, 1500, fat: 80), self.meal(6, 1500, fat: 80)]
            $0.calorieTarget = 2000
        })
        XCTAssertGreaterThanOrEqual(points(day, .meal), -Int(MealDigestionEngine.maxSlump))
    }

    func test_day_digesting_showsWhatIsLeft() throws {
        let breakfast = meal(1, 600, carbs: 70, protein: 30, fat: 20)
        let day = BodyEnergyEngine.day(inputs(hours: 2) { $0.meals = [breakfast] })
        let digesting = try XCTUnwrap(day.digesting)
        XCTAssertEqual(digesting.until, MealDigestionEngine.absorption(breakfast).end)
        XCTAssertGreaterThan(digesting.calories, 300)
        XCTAssertLessThan(digesting.calories, 600)
    }

    func test_day_littleWaterByAfternoon_costsAFewPoints() {
        let day = BodyEnergyEngine.day(inputs(hours: 9) { $0.waterShare = 0.1 })
        XCTAssertEqual(points(day, .hydration), -Int(BodyEnergyEngine.hydrationPenalty))
        let early = BodyEnergyEngine.day(inputs(hours: 3) { $0.waterShare = 0 })
        XCTAssertEqual(points(early, .hydration), 0)
    }

    // MARK: - Forecast and curve

    func test_forecast_drainsToBedtime() throws {
        let day = BodyEnergyEngine.day(inputs(hours: 8) { $0.bedtime = self.at(hours: 16) })
        let forecast = try XCTUnwrap(day.forecast)
        XCTAssertEqual(forecast.value, Double(day.now) - 8 * BodyEnergyEngine.awakeDrainPerHour, accuracy: 1)
    }

    func test_forecast_afterBedtime_isNil() {
        XCTAssertNil(BodyEnergyEngine.day(inputs(hours: 8) { $0.bedtime = self.at(hours: 7) }).forecast)
    }

    func test_curve_runsFromWakingToNow() {
        let day = BodyEnergyEngine.day(inputs(hours: 1))
        XCTAssertEqual(day.curve.first?.date, wake)
        XCTAssertEqual(day.curve.last?.date, at(hours: 1))
        XCTAssertEqual(day.curve.count, 13)
    }

    func test_maxHeartRate_followsAge() {
        XCTAssertEqual(BodyEnergyEngine.maxHeartRate(age: 30), 187, accuracy: 0.01)
        XCTAssertEqual(BodyEnergyEngine.maxHeartRate(age: nil), BodyEnergyEngine.fallbackMaxHeartRate)
    }
}
