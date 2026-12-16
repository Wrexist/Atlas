import XCTest
@testable import Peptide

final class BodyEnergyEngineTests: XCTestCase {

    /// 2025-10-11 06:00 UTC. Whole seconds, so nothing depends on rounding.
    private let wake = Date(timeIntervalSince1970: 1_760_162_400)

    private func at(hours: Double) -> Date { wake.addingTimeInterval(hours * 3600) }

    private func inputs(
        start: Double = 80,
        hours: Double,
        configure: (inout BodyEnergyEngine.Inputs) -> Void = { _ in }
    ) -> BodyEnergyEngine.Inputs {
        var inputs = BodyEnergyEngine.Inputs(wake: wake, startEnergy: start, now: at(hours: hours))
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
        // Just awake, grogginess still weighs on the morning's charge.
        XCTAssertEqual(day.now, 80 - Int(BodyEnergyEngine.wakeGrogginess))
    }

    func test_day_quietDay_drainsGentlyForMostOfTheDay() {
        let day = BodyEnergyEngine.day(inputs(hours: 10))
        XCTAssertEqual(day.now, 60)
        XCTAssertEqual(points(day, .awake), -20)
    }

    func test_awakeDrain_steepensLateInTheDay() {
        XCTAssertEqual(BodyEnergyEngine.awakeDrain(hoursAwake: 6), BodyEnergyEngine.awakeDrainPerHour)
        XCTAssertEqual(BodyEnergyEngine.awakeDrain(hoursAwake: 14), BodyEnergyEngine.awakeDrainPerHour)
        XCTAssertEqual(BodyEnergyEngine.awakeDrain(hoursAwake: 17), BodyEnergyEngine.awakeDrainPerHour + 2, accuracy: 0.001)
        XCTAssertEqual(BodyEnergyEngine.awakeDrain(hoursAwake: 30), BodyEnergyEngine.maxAwakeDrainPerHour)
        // A quiet 16-hour day costs about 35 points.
        XCTAssertEqual(BodyEnergyEngine.awakeCost(fromHours: 0, toHours: 16), 32.5, accuracy: 0.5)
    }

    func test_awakeDrain_steepensFromAnHourBeforeUsualBedtime() {
        let given = inputs(hours: 1) { $0.bedtime = self.at(hours: 14) }
        XCTAssertEqual(BodyEnergyEngine.lateDrainStart(given), 13, accuracy: 0.001)
        XCTAssertEqual(BodyEnergyEngine.lateDrainStart(inputs(hours: 1)), BodyEnergyEngine.lateDrainFallbackHours)
    }

    func test_day_neverGoesBelowEmpty() {
        let day = BodyEnergyEngine.day(inputs(start: 10, hours: 12))
        XCTAssertEqual(day.now, 0)
        XCTAssertEqual(day.curve.last?.value, 0)
    }

    // MARK: - Training

    func test_day_hardHour_costsAboutTwentyPoints() {
        let day = BodyEnergyEngine.day(inputs(hours: 2) {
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
            $0.heartRate = self.heartRate(150, from: 0, to: 2)
        })
        XCTAssertLessThan(points(day, .strain), 0)
    }

    func test_day_easyWalking_isNotStrain() {
        let day = BodyEnergyEngine.day(inputs(hours: 2) {
            $0.restingHeartRate = 55
            $0.heartRate = self.heartRate(95, from: 0, to: 2)
        })
        XCTAssertEqual(points(day, .strain), 0)
        XCTAssertEqual(points(day, .rest), 0)
    }

    // MARK: - Stress

    /// Every 5-minute slot between two times in one stress zone.
    private func stress(_ zone: StressEngine.Zone, from: Double, to: Double) -> [Int: StressEngine.Zone] {
        Dictionary(uniqueKeysWithValues: stride(from: from, to: to, by: 5.0 / 60).map { (StressEngine.key(at(hours: $0)), zone) })
    }

    func test_day_highStressWhileStill_drainsAsStress() {
        let stressed = BodyEnergyEngine.day(inputs(hours: 2) {
            $0.restingHeartRate = 55
            $0.heartRate = self.heartRate(72, from: 0, to: 2)
            $0.stress = self.stress(.high, from: 0, to: 2)
        })
        let calm = BodyEnergyEngine.day(inputs(hours: 2) {
            $0.restingHeartRate = 55
            $0.heartRate = self.heartRate(72, from: 0, to: 2)
        })
        XCTAssertEqual(points(stressed, .stress), -8)
        XCTAssertEqual(points(stressed, .strain), 0)
        XCTAssertLessThan(stressed.now, calm.now)
    }

    func test_day_highStressWhileFightingIllness_isNotChargedTwice() {
        let day = BodyEnergyEngine.day(inputs(hours: 2) {
            $0.stress = self.stress(.high, from: 0, to: 2)
            $0.illness = .init(signals: [.restingHeartRate, .wristTemperature], twoNights: false)
        })
        XCTAssertEqual(points(day, .stress), 0)
        XCTAssertLessThan(points(day, .illness), 0)
    }

    func test_day_raisedStress_drainsLessThanHigh() {
        let raised = BodyEnergyEngine.day(inputs(hours: 2) { $0.stress = self.stress(.raised, from: 0, to: 2) })
        let high = BodyEnergyEngine.day(inputs(hours: 2) { $0.stress = self.stress(.high, from: 0, to: 2) })
        XCTAssertLessThan(points(raised, .stress), 0)
        XCTAssertGreaterThan(points(raised, .stress), points(high, .stress))
    }

    func test_day_restStressZone_chargesAsRest() {
        let day = BodyEnergyEngine.day(inputs(hours: 2) { $0.stress = self.stress(.rest, from: 0, to: 2) })
        XCTAssertEqual(points(day, .rest), 2)
    }

    func test_day_calmStressZone_keepsTheHeartRateRules() {
        let day = BodyEnergyEngine.day(inputs(hours: 2) {
            $0.restingHeartRate = 55
            $0.heartRate = self.heartRate(58, from: 0, to: 2)
            $0.stress = self.stress(.calm, from: 0, to: 2)
        })
        XCTAssertGreaterThan(points(day, .rest), 0)
        XCTAssertEqual(points(day, .stress), 0)
    }

    func test_day_calmRest_slowsTheDrainButDoesNotReverseIt() {
        let calm = BodyEnergyEngine.day(inputs(start: 50, hours: 4) {
            $0.restingHeartRate = 55
            $0.heartRate = self.heartRate(58, from: 0, to: 4)
        })
        let quiet = BodyEnergyEngine.day(inputs(start: 50, hours: 4))
        XCTAssertGreaterThan(points(calm, .rest), 0)
        XCTAssertGreaterThan(calm.now, quiet.now)
        XCTAssertLessThan(calm.now, 50)
    }

    func test_day_lightWorkout_endsAboutWhereItStarted() throws {
        let day = BodyEnergyEngine.day(inputs(hours: 2.25) {
            $0.workouts = [.init(start: self.at(hours: 1), end: self.at(hours: 2), effort: 3)]
        })
        let before = try XCTUnwrap(day.curve.first { $0.date == self.at(hours: 1) })
        XCTAssertGreaterThanOrEqual(Double(day.now), before.value - 1)
        XCTAssertGreaterThan(points(day, .training), -3)
    }

    func test_day_hardWorkout_partlyComesBackWithinHours() {
        let workout = BodyEnergyEngine.Workout(start: at(hours: 1), end: at(hours: 2), effort: 8)
        let justAfter = BodyEnergyEngine.day(inputs(hours: 2.25) { $0.workouts = [workout] })
        let later = BodyEnergyEngine.day(inputs(hours: 6) { $0.workouts = [workout] })
        XCTAssertLessThan(points(justAfter, .training), -20)
        // Half of it returns, two hours a step: most of that by four hours on.
        XCTAssertGreaterThan(points(later, .training), points(justAfter, .training) + 8)
        XCTAssertLessThan(points(later, .training), points(justAfter, .training) / 2 + 2)
    }

    func test_napBouts_joinStagesAndKeepOneSource() {
        func segment(_ from: Double, _ to: Double, _ source: String, _ stage: SleepScoreEngine.Stage = .core) -> SleepScoreEngine.Segment {
            SleepScoreEngine.Segment(stage: stage, start: at(hours: from), end: at(hours: to), source: source)
        }
        let segments = [
            segment(-1, 0, "watch"),
            segment(6, 6.3, "watch"), segment(6.3, 6.6, "watch", .rem), segment(6.62, 7, "watch"),
            segment(6, 6.5, "ring"),
        ]
        let bouts = BodyEnergyEngine.napBouts(segments, from: wake, to: at(hours: 8))
        XCTAssertEqual(bouts, [DateInterval(start: at(hours: 6), end: at(hours: 7))])
    }

    func test_day_runningUnratedWorkout_hasNoAfterglow() {
        let running = BodyEnergyEngine.day(inputs(hours: 2) {
            $0.workouts = [.init(start: self.at(hours: 1), end: self.at(hours: 2), effort: nil)]
        })
        let cost = -Int(((BodyEnergyEngine.trainingBase + BodyEnergyEngine.trainingScale * pow(0.5, 1.5)) * 60).rounded())
        XCTAssertEqual(points(running, .training), cost)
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
        XCTAssertEqual(points(day, .nap), 2)
        XCTAssertLessThanOrEqual(day.curve.map(\.value).max() ?? 0, 100)
    }

    func test_day_justAfterANap_isGroggy() {
        let nap = DateInterval(start: at(hours: 6), duration: 3600)
        let groggy = BodyEnergyEngine.day(inputs(start: 40, hours: 7) { $0.naps = [nap] })
        let later = BodyEnergyEngine.day(inputs(start: 40, hours: 7.75) { $0.naps = [nap] })
        XCTAssertLessThan(BodyEnergyEngine.rhythm(at: at(hours: 7), inputs: inputs(hours: 7) { $0.naps = [nap] }), -3)
        XCTAssertGreaterThan(later.now, groggy.now)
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

    // MARK: - Caffeine, sleep debt, daylight, body clock, check-ins

    func test_day_coffee_liftsForAFewHours() {
        let plain = BodyEnergyEngine.day(inputs(hours: 3))
        let coffee = BodyEnergyEngine.day(inputs(hours: 3) {
            $0.caffeine = [CaffeineEngine.Dose(date: self.at(hours: 2), milligrams: 100)]
        })
        XCTAssertGreaterThan(points(coffee, .caffeine), 2)
        XCTAssertEqual(Double(coffee.now - plain.now), Double(points(coffee, .caffeine)), accuracy: 1.5)
    }

    func test_day_morningCoffee_isNearlyGoneByBedtime() throws {
        let plain = BodyEnergyEngine.day(inputs(hours: 3) { $0.bedtime = self.at(hours: 16) })
        let coffee = BodyEnergyEngine.day(inputs(hours: 3) {
            $0.bedtime = self.at(hours: 16)
            $0.caffeine = [CaffeineEngine.Dose(date: self.at(hours: 2), milligrams: 100)]
        })
        XCTAssertEqual(try XCTUnwrap(coffee.forecast).value, try XCTUnwrap(plain.forecast).value, accuracy: 1)
    }

    func test_day_lateEnergyDrink_warnsAtBedtime() {
        let day = BodyEnergyEngine.day(inputs(hours: 10) {
            $0.bedtime = self.at(hours: 16)
            $0.caffeine = [CaffeineEngine.Dose(date: self.at(hours: 9.5), milligrams: 160)]
        })
        XCTAssertNotNil(day.caffeineAtBedtime)
        XCTAssertNil(BodyEnergyEngine.day(inputs(hours: 10) { $0.bedtime = self.at(hours: 16) }).caffeineAtBedtime)
    }

    func test_day_sleepDebt_drainsFasterPastTheFreeHours() {
        let rested = BodyEnergyEngine.day(inputs(hours: 10) { $0.sleepDebtHours = 0.5 })
        let short = BodyEnergyEngine.day(inputs(hours: 10) { $0.sleepDebtHours = 6 })
        XCTAssertEqual(points(rested, .sleepDebt), 0)
        // (6 − 1) × 0.1 = 0.5 points an hour over ten hours.
        XCTAssertEqual(points(short, .sleepDebt), -5)
        XCTAssertLessThan(short.now, rested.now)
    }

    func test_day_sleepDebt_isCapped() {
        let day = BodyEnergyEngine.day(inputs(hours: 10) { $0.sleepDebtHours = 40 })
        XCTAssertEqual(points(day, .sleepDebt), -Int(BodyEnergyEngine.maxSleepDebtDrain * 10))
    }

    private func daylight(_ minutes: Double, endingAt hours: Double) -> [BodyEnergyEngine.Reading] {
        [BodyEnergyEngine.Reading(date: at(hours: hours), value: minutes)]
    }

    func test_day_daylight_addsAFewPointsAtMost() {
        let some = BodyEnergyEngine.day(inputs(hours: 5) { $0.daylight = self.daylight(20, endingAt: 5) })
        let lots = BodyEnergyEngine.day(inputs(hours: 5) { $0.daylight = self.daylight(300, endingAt: 5) })
        XCTAssertEqual(points(some, .daylight), 1)
        XCTAssertEqual(points(lots, .daylight), Int(BodyEnergyEngine.maxDaylight))
    }

    func test_day_daylight_fadesOverTheHourAfter() throws {
        let fresh = BodyEnergyEngine.day(inputs(hours: 5) { $0.daylight = self.daylight(40, endingAt: 5) })
        let earlier = BodyEnergyEngine.day(inputs(hours: 5) { $0.daylight = self.daylight(40, endingAt: 2) })
        XCTAssertEqual(points(fresh, .daylight), 2)
        XCTAssertEqual(points(earlier, .daylight), 0)
        // The curve shows when it helped.
        let walk = try XCTUnwrap(earlier.curve.first { $0.date == self.at(hours: 2) })
        let plain = try XCTUnwrap(BodyEnergyEngine.day(inputs(hours: 5)).curve.first { $0.date == self.at(hours: 2) })
        XCTAssertEqual(walk.value - plain.value, 2, accuracy: 0.01)
    }

    func test_day_daylight_isLeftOutOfTheForecast() throws {
        let plain = BodyEnergyEngine.day(inputs(hours: 5) { $0.bedtime = self.at(hours: 16) })
        let bright = BodyEnergyEngine.day(inputs(hours: 5) {
            $0.bedtime = self.at(hours: 16)
            $0.daylight = self.daylight(60, endingAt: 5)
        })
        XCTAssertEqual(bright.now, plain.now + Int(BodyEnergyEngine.maxDaylight))
        XCTAssertEqual(try XCTUnwrap(bright.forecast).value, try XCTUnwrap(plain.forecast).value, accuracy: 0.01)
    }

    func test_day_caffeineAfterBedtime_isNotWarnedAbout() {
        let day = BodyEnergyEngine.day(inputs(hours: 17) {
            $0.bedtime = self.at(hours: 16)
            $0.caffeine = [CaffeineEngine.Dose(date: self.at(hours: 15), milligrams: 200)]
        })
        XCTAssertNil(day.caffeineAtBedtime)
    }

    func test_rhythm_dipsEarlyAfternoonAndLiftsBeforeBed() {
        let given = inputs(hours: 16) { $0.bedtime = self.at(hours: 16.5) }
        XCTAssertEqual(BodyEnergyEngine.rhythm(at: at(hours: 7.5), inputs: given), -BodyEnergyEngine.afternoonDip, accuracy: 0.01)
        XCTAssertEqual(BodyEnergyEngine.rhythm(at: at(hours: 13.5), inputs: given), BodyEnergyEngine.eveningLift, accuracy: 0.01)
        XCTAssertEqual(BodyEnergyEngine.rhythm(at: at(hours: 4), inputs: given), 0, accuracy: 0.01)
        XCTAssertEqual(BodyEnergyEngine.rhythm(at: wake, inputs: given), -BodyEnergyEngine.wakeGrogginess, accuracy: 0.01)
    }

    func test_day_personalOffset_shiftsTheDay() {
        let plain = BodyEnergyEngine.day(inputs(hours: 5))
        let tuned = BodyEnergyEngine.day(inputs(hours: 5) { $0.personal = .init(offset: -8) })
        XCTAssertEqual(points(tuned, .personal), -8)
        XCTAssertEqual(tuned.now, plain.now - 8)
        XCTAssertEqual(tuned.start, plain.start)
    }

    func test_calibration_readsTheModelWithoutItsOwnFit() throws {
        let fit = EnergyCalibrationEngine.Personal(offset: -8, slope: 1.2, pivot: 55)
        let tuned = BodyEnergyEngine.day(inputs(hours: 5) { $0.personal = fit })
        let plain = BodyEnergyEngine.day(inputs(hours: 5))
        let modelled = try XCTUnwrap(EnergyCalibrationEngine.modelled(tuned, at: at(hours: 5)))
        // This moment, as the check-in asks about right now.
        XCTAssertEqual(modelled, Double(plain.now), accuracy: 0.6)
        XCTAssertEqual(modelled, try XCTUnwrap(EnergyCalibrationEngine.modelled(plain, at: at(hours: 5))), accuracy: 0.6)
    }

    func test_day_personalSlope_stretchesAroundThePivot() {
        let plain = BodyEnergyEngine.day(inputs(hours: 5))
        let tuned = BodyEnergyEngine.day(inputs(hours: 5) { $0.personal = .init(offset: 0, slope: 1.5, pivot: 50) })
        let expected = Double(plain.now) + 0.5 * (Double(plain.now) - 50)
        XCTAssertEqual(Double(tuned.now), expected, accuracy: 1.5)
    }

    func test_sleepDebtHours_countsTheWeekBeforeLastNight() {
        func night(endingDaysAgo days: Double, hours: Double) -> SleepScoreEngine.Night {
            let end = wake.addingTimeInterval(-days * 86_400)
            return SleepScoreEngine.Night(start: end.addingTimeInterval(-hours * 3600), end: end, deep: 0, core: hours * 3600, rem: 0, unspecified: 0, awake: 0)
        }
        let lastNight = night(endingDaysAgo: 0, hours: 5)
        let nights = [lastNight, night(endingDaysAgo: 1, hours: 6), night(endingDaysAgo: 2, hours: 9), night(endingDaysAgo: 8, hours: 3)]
        // Last night is in Recovery; a long night doesn't cancel a short
        // one; a night over a week back no longer counts.
        let debt = BodyEnergyEngine.sleepDebtHours(nights: nights, lastNight: lastNight, targetHours: 8)
        XCTAssertEqual(debt, 2, accuracy: 0.01)
        XCTAssertEqual(BodyEnergyEngine.sleepDebtHours(nights: nights, lastNight: nil, targetHours: 8), 0)
    }

    // MARK: - Forecast and curve

    func test_forecast_drainsToBedtime() throws {
        let given = inputs(hours: 8) { $0.bedtime = self.at(hours: 16) }
        let day = BodyEnergyEngine.day(given)
        let forecast = try XCTUnwrap(day.forecast)
        // The afternoon dip passes, so the forecast starts from without it.
        let carried = Double(day.now) - BodyEnergyEngine.rhythm(at: given.now, inputs: given)
        let drain = BodyEnergyEngine.awakeCost(fromHours: 8, toHours: 16, lateAfter: BodyEnergyEngine.lateDrainStart(given))
        XCTAssertEqual(forecast.value, carried - drain, accuracy: 1)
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
