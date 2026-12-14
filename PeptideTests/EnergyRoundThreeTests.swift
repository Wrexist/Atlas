import XCTest
@testable import Peptide

/// Caffeine tolerance and timing, alcohol, illness, the curve ahead and
/// its dip, the check-in fit's slope, the weekly drains and the widget's
/// snapshot.
final class EnergyRoundThreeTests: XCTestCase {

    /// 2025-10-11 06:00 UTC.
    private let wake = Date(timeIntervalSince1970: 1_760_162_400)

    private func at(hours: Double) -> Date { wake.addingTimeInterval(hours * 3600) }

    private func inputs(hours: Double, configure: (inout BodyEnergyEngine.Inputs) -> Void = { _ in }) -> BodyEnergyEngine.Inputs {
        var inputs = BodyEnergyEngine.Inputs(wake: wake, startEnergy: 80, now: at(hours: hours))
        configure(&inputs)
        return inputs
    }

    private func points(_ day: BodyEnergyEngine.Day, _ factor: BodyEnergyEngine.Factor) -> Int {
        day.factors.first { $0.factor == factor }?.points ?? 0
    }

    // MARK: - Caffeine

    func test_caffeineLift_isSmallerForADailyDrinker() {
        let cup = [CaffeineEngine.Dose(date: at(hours: 1), milligrams: 100)]
        let fresh = CaffeineEngine.lift(cup, at: at(hours: 2))
        let habitual = CaffeineEngine.lift(cup, at: at(hours: 2), habit: 400)
        XCTAssertEqual(habitual, fresh * CaffeineEngine.minimumResponse, accuracy: 0.01)
        XCTAssertEqual(CaffeineEngine.response(habit: 200), 0.75, accuracy: 0.001)
    }

    func test_withdrawal_weighsOnADailyDrinkerWithoutCoffee() {
        XCTAssertEqual(CaffeineEngine.withdrawal([], at: at(hours: 1), wake: wake, habit: 300), 0)
        XCTAssertEqual(CaffeineEngine.withdrawal([], at: at(hours: 4), wake: wake, habit: 300), -CaffeineEngine.maxWithdrawal, accuracy: 0.01)
        XCTAssertEqual(CaffeineEngine.withdrawal([], at: at(hours: 4), wake: wake, habit: 100), 0)
        let cup = [CaffeineEngine.Dose(date: at(hours: 1), milligrams: 80)]
        XCTAssertEqual(CaffeineEngine.withdrawal(cup, at: at(hours: 4), wake: wake, habit: 300), 0)
    }

    func test_withdrawal_waitsSixteenHoursAfterTheLastCup() {
        // A morning cup that has worn off by bedtime is not withdrawal.
        let cup = [CaffeineEngine.Dose(date: at(hours: 0.5), milligrams: 150)]
        XCTAssertEqual(CaffeineEngine.withdrawal(cup, at: at(hours: 16), wake: wake, habit: 300), 0)
        // Yesterday's last cup, 18 hours before: it has set in.
        let yesterday = [CaffeineEngine.Dose(date: at(hours: -18), milligrams: 150)]
        XCTAssertEqual(CaffeineEngine.withdrawal(yesterday, at: at(hours: 4), wake: wake, habit: 300), -CaffeineEngine.maxWithdrawal, accuracy: 0.01)
    }

    func test_day_withdrawal_isBookedUnderCaffeineButIsNoDip() {
        let day = BodyEnergyEngine.day(inputs(hours: 5) {
            $0.caffeineHabit = 300
            $0.bedtime = self.at(hours: 16.5)
        })
        XCTAssertEqual(points(day, .caffeine), -Int(CaffeineEngine.maxWithdrawal))
        XCTAssertNil(day.dip)
    }

    func test_habit_needsCaffeineOnMostDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let daily = (1...7).map { CaffeineEngine.Dose(date: at(hours: Double(-24 * $0)), milligrams: 200) }
        XCTAssertEqual(CaffeineEngine.habit(daily, days: 7, calendar: calendar), 200, accuracy: 0.01)
        let fewDays = (1...3).map { CaffeineEngine.Dose(date: at(hours: Double(-24 * $0)), milligrams: 400) }
        XCTAssertEqual(CaffeineEngine.habit(fewDays, days: 7, calendar: calendar), 0)
    }

    func test_lastCup_leavesLessThanACupsShareAtBedtime() throws {
        let bedtime = at(hours: 16)
        let last = try XCTUnwrap(CaffeineEngine.lastCup([], now: at(hours: 2), bedtime: bedtime))
        let left = CaffeineEngine.milligrams([.init(date: last, milligrams: CaffeineEngine.usualCupMilligrams)], at: bedtime)
        XCTAssertLessThan(left, CaffeineEngine.lastCupMilligrams)
        let later = CaffeineEngine.milligrams([.init(date: last.addingTimeInterval(15 * 60), milligrams: CaffeineEngine.usualCupMilligrams)], at: bedtime)
        XCTAssertGreaterThanOrEqual(later, CaffeineEngine.lastCupMilligrams)
        // 80 mg falls under 25 about 8.4 hours later, so the last quarter
        // hour that works is 8.5 hours before bed.
        XCTAssertEqual(bedtime.timeIntervalSince(last) / 3600, 8.5, accuracy: 0.01)
    }

    func test_lastCup_isEarlierAfterAnAfternoonCoffeeAndNilWhenTooLate() throws {
        let bedtime = at(hours: 16)
        let plain = try XCTUnwrap(CaffeineEngine.lastCup([], now: at(hours: 2), bedtime: bedtime))
        // Two morning coffees leave the time alone; a big early-afternoon
        // energy drink pulls it earlier.
        let mornings: [CaffeineEngine.Dose] = [.init(date: at(hours: 0.5), milligrams: 80), .init(date: at(hours: 2.5), milligrams: 80)]
        XCTAssertEqual(CaffeineEngine.lastCup(mornings, now: at(hours: 3), bedtime: bedtime), plain)
        XCTAssertNil(CaffeineEngine.leftAtBedtime(mornings, bedtime: bedtime))
        let afterCoffee = try XCTUnwrap(CaffeineEngine.lastCup([.init(date: at(hours: 5), milligrams: 150)], now: at(hours: 2), bedtime: bedtime))
        XCTAssertLessThan(afterCoffee, plain)
        XCTAssertNil(CaffeineEngine.lastCup([], now: at(hours: 14), bedtime: bedtime))
        XCTAssertNil(CaffeineEngine.lastCup([], now: at(hours: 2), bedtime: nil))
    }

    func test_brandCans_setTheUsualVolume() throws {
        let redBull = try XCTUnwrap(CaffeineEngine.drink(named: "Red Bull"))
        XCTAssertEqual(CaffeineEngine.milligrams(in: redBull, millilitres: nil, name: "Red Bull"), 80, accuracy: 0.01)
        let monster = try XCTUnwrap(CaffeineEngine.drink(named: "Monster Energy Ultra"))
        XCTAssertEqual(CaffeineEngine.milligrams(in: monster, millilitres: nil, name: "Monster Energy Ultra"), 160, accuracy: 0.01)
        let celsius = try XCTUnwrap(CaffeineEngine.drink(named: "Celsius"))
        XCTAssertEqual(CaffeineEngine.milligrams(in: celsius, millilitres: nil, name: "Celsius"), 195, accuracy: 1)
        // A logged volume still wins.
        XCTAssertEqual(CaffeineEngine.milligrams(in: monster, millilitres: 250, name: "Monster"), 80, accuracy: 0.01)
    }

    // MARK: - Alcohol

    func test_alcoholDrinks_areRecognised() throws {
        XCTAssertEqual(AlcoholEngine.drink(named: "Rödvin"), .wine)
        XCTAssertEqual(AlcoholEngine.drink(named: "Starköl"), .strongBeer)
        XCTAssertEqual(AlcoholEngine.drink(named: "Gin och tonic"), .cocktail)
        XCTAssertEqual(AlcoholEngine.drink(named: "Whisky"), .spirits)
        XCTAssertNil(AlcoholEngine.drink(named: "Alkoholfri öl"))
        XCTAssertNil(AlcoholEngine.drink(named: "Rödvinssås"))
        XCTAssertNil(AlcoholEngine.drink(named: "Vinäger"))
        XCTAssertNil(AlcoholEngine.drink(named: "Ginger shot"))
        XCTAssertNil(AlcoholEngine.drink(named: "Löjrom"))
        XCTAssertNil(AlcoholEngine.drink(named: "Protein drink"))
        XCTAssertNil(AlcoholEngine.drink(named: "Ginger ale"))
        XCTAssertNil(AlcoholEngine.drink(named: "Ginger beer"))
        XCTAssertEqual(AlcoholEngine.drink(named: "Glass of wine"), .wine)
        XCTAssertNotNil(AlcoholEngine.drink(named: "Rum and ginger beer"))
        // 15 cl wine at 12.5 %: about 15 g, a standard glass.
        XCTAssertEqual(AlcoholEngine.grams(in: .wine, millilitres: nil), 14.8, accuracy: 0.1)
        XCTAssertEqual(AlcoholEngine.grams(in: .beer, millilitres: 500), 17.8, accuracy: 0.1)
    }

    func test_alcohol_isClearedAtASteadyRate() {
        let drinks = [AlcoholEngine.Dose(date: at(hours: 0), grams: 24)]
        // 95 % taken up within the hour, 7 g cleared.
        XCTAssertEqual(AlcoholEngine.grams(drinks, at: at(hours: 1)), 24 * 0.95 - 7, accuracy: 1)
        XCTAssertEqual(AlcoholEngine.grams(drinks, at: at(hours: 5)), 0, accuracy: 0.01)
    }

    func test_day_alcohol_makesDrowsyThenPasses() {
        let evening = BodyEnergyEngine.day(inputs(hours: 12) {
            $0.alcohol = [.init(date: self.at(hours: 11), grams: 24), .init(date: self.at(hours: 11.2), grams: 12)]
        })
        XCTAssertLessThan(points(evening, .alcohol), -3)
        let later = BodyEnergyEngine.day(inputs(hours: 17) {
            $0.alcohol = [.init(date: self.at(hours: 11), grams: 24)]
        })
        XCTAssertEqual(points(later, .alcohol), 0)
    }

    func test_hangover_onlyAfterAHeavyEveningAndFades() {
        let light = [AlcoholEngine.Dose(date: at(hours: -9), grams: 24)]
        XCTAssertEqual(AlcoholEngine.hangover(light, wake: wake, at: wake), 0)
        // Six drinks from 20:00 to 22:30: 72 g, cleared about 06:17, so
        // the hangover peaks at waking and fades over ten hours.
        let heavy = (0..<6).map { AlcoholEngine.Dose(date: at(hours: -10 + Double($0) * 0.5), grams: 12) }
        XCTAssertEqual(AlcoholEngine.hangover(heavy, wake: wake, at: wake), -3, accuracy: 0.01)
        XCTAssertEqual(AlcoholEngine.hangover(heavy, wake: wake, at: at(hours: 5)), -1.5, accuracy: 0.1)
        XCTAssertEqual(AlcoholEngine.hangover(heavy, wake: wake, at: at(hours: 11)), 0)
        // A late night still clearing at waking: full until it is gone.
        let late = (0..<8).map { AlcoholEngine.Dose(date: at(hours: -6 + Double($0) * 0.5), grams: 12) }
        XCTAssertEqual(AlcoholEngine.hangover(late, wake: wake, at: at(hours: 6)), -AlcoholEngine.maxHangover, accuracy: 0.01)
    }

    func test_alcoholMerge_takesAHealthDrinkNearAnAppDrinkAsTheSame() {
        let app = [AlcoholEngine.Dose(date: at(hours: 12), grams: 15)]
        let health = [AlcoholEngine.Dose(date: at(hours: 12.2), grams: 12), AlcoholEngine.Dose(date: at(hours: 14), grams: 12)]
        XCTAssertEqual(AlcoholEngine.merged(app, health: health).map(\.grams), [15, 12])
    }

    // MARK: - Illness

    func test_day_illness_drainsFasterAndNamesIt() {
        let plain = BodyEnergyEngine.day(inputs(hours: 10))
        let ill = BodyEnergyEngine.day(inputs(hours: 10) {
            $0.illness = .init(signals: [.restingHeartRate, .wristTemperature], twoNights: false)
        })
        let worse = BodyEnergyEngine.day(inputs(hours: 10) {
            $0.illness = .init(signals: [.restingHeartRate, .wristTemperature, .respiratoryRate], twoNights: false)
        })
        XCTAssertEqual(points(ill, .illness), -5)
        XCTAssertEqual(points(worse, .illness), -8)
        XCTAssertEqual(ill.now, plain.now - 5)
        XCTAssertNotNil(ill.illness)
    }

    // MARK: - Ahead and dip

    func test_ahead_runsToBedtimeAndEndsAtTheForecast() throws {
        let day = BodyEnergyEngine.day(inputs(hours: 4) { $0.bedtime = self.at(hours: 16) })
        XCTAssertEqual(day.ahead.last?.date, at(hours: 16))
        XCTAssertEqual(day.ahead.last, day.forecast)
        XCTAssertEqual(day.ahead.first?.date, at(hours: 4.25))
        XCTAssertTrue(zip(day.ahead, day.ahead.dropFirst()).allSatisfy { $0.date < $1.date })
    }

    func test_dip_theAfternoonLowAloneIsNoDip() {
        let day = BodyEnergyEngine.day(inputs(hours: 4) { $0.bedtime = self.at(hours: 16.5) })
        XCTAssertNil(day.dip)
    }

    func test_dip_aMorningCoffeeWearingOffIsNoDip() {
        let cups: [CaffeineEngine.Dose] = [.init(date: at(hours: 0.5), milligrams: 90), .init(date: at(hours: 2.5), milligrams: 90)]
        for refresh in [1.5, 2.0, 4.0] {
            let logged = cups.filter { cup in cup.date <= self.at(hours: refresh) }
            let day = BodyEnergyEngine.day(inputs(hours: refresh) { inputs in
                inputs.bedtime = self.at(hours: 16.5)
                inputs.caffeineHabit = 200
                inputs.caffeine = logged
            })
            XCTAssertNil(day.dip, "refresh at \(refresh) h")
        }
    }

    func test_dip_aSmallSnackUnderABigCoffeeIsNoDip() {
        let day = BodyEnergyEngine.day(inputs(hours: 5) {
            $0.bedtime = self.at(hours: 16.5)
            $0.calorieTarget = 2500
            $0.caffeine = [.init(date: self.at(hours: 4.5), milligrams: 200)]
            $0.meals = [.init(date: self.at(hours: 4.8), calories: 180, carbsG: 5, proteinG: 25, fatG: 5)]
        })
        XCTAssertNil(day.dip)
    }

    func test_dip_aLunchUnderACoffeeIsNamedForTheLunch() throws {
        let day = BodyEnergyEngine.day(inputs(hours: 5) {
            $0.bedtime = self.at(hours: 16.5)
            $0.calorieTarget = 2500
            $0.caffeine = [.init(date: self.at(hours: 4.5), milligrams: 200)]
            $0.meals = [.init(date: self.at(hours: 4.8), calories: 800, carbsG: 70, proteinG: 30, fatG: 30)]
        })
        let dip = try XCTUnwrap(day.dip)
        XCTAssertTrue([.meal, .sugar].contains(dip.cause))
    }

    func test_dip_staysPutBetweenRefreshes() {
        func dip(at hours: Double) -> Date? {
            BodyEnergyEngine.day(inputs(hours: hours) {
                $0.bedtime = self.at(hours: 16.5)
                $0.calorieTarget = 2500
                $0.meals = [.init(date: self.at(hours: 5.8), calories: 1200, carbsG: 120, proteinG: 50, fatG: 50)]
            }).dip?.date
        }
        XCTAssertNotNil(dip(at: 6))
        XCTAssertEqual(dip(at: 6), dip(at: 6 + 5.0 / 60))
    }

    func test_dip_namesABigLunch() throws {
        let day = BodyEnergyEngine.day(inputs(hours: 6) {
            $0.bedtime = self.at(hours: 16.5)
            $0.calorieTarget = 2500
            $0.meals = [.init(date: self.at(hours: 5.8), calories: 1200, carbsG: 120, proteinG: 50, fatG: 50)]
        })
        let dip = try XCTUnwrap(day.dip)
        XCTAssertTrue([.meal, .sugar].contains(dip.cause))
    }

    func test_dip_noneLateInTheEvening() {
        let day = BodyEnergyEngine.day(inputs(hours: 14) { $0.bedtime = self.at(hours: 16.5) })
        XCTAssertNil(day.dip)
    }

    func test_energyHistory_recordsADayAndReadsItBack() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "EnergyHistoryTests"))
        defaults.removePersistentDomain(forName: "EnergyHistoryTests")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let day = BodyEnergyEngine.day(inputs(hours: 6) {
            $0.calorieTarget = 2500
            $0.meals = [.init(date: self.at(hours: 4), calories: 1200, carbsG: 120, proteinG: 50, fatG: 50)]
        })
        EnergyHistory.record(day, on: wake, calendar: calendar, in: defaults)
        let stored = EnergyHistory.days(in: defaults)
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored[DayKey.dashed(wake, calendar: calendar)]?.isEmpty, false)
        EnergyHistory.erase(in: defaults)
        XCTAssertTrue(EnergyHistory.days(in: defaults).isEmpty)
    }

    func test_dipReminder_firesHalfAnHourBeforeIfThereIsTime() {
        let dip = BodyEnergyEngine.Dip(date: at(hours: 7.5), depth: 6, cause: .meal)
        XCTAssertEqual(EnergyDipReminderScheduler.fireDate(dip, now: at(hours: 4)), at(hours: 7))
        XCTAssertNil(EnergyDipReminderScheduler.fireDate(dip, now: at(hours: 6.95)))
        XCTAssertNil(EnergyDipReminderScheduler.fireDate(nil, now: at(hours: 4)))
    }

    // MARK: - Check-in fit

    private func pair(_ index: Int, modelled: Double, rating: Int) -> EnergyCalibrationEngine.Pair {
        .init(day: "d\(index)", modelled: modelled, rating: rating)
    }

    func test_personal_fitsASlopeOnlyAfterAMonth() {
        // Someone whose days swing wider than the model: low days lower,
        // good days higher.
        let swingy = (0..<40).map { index -> EnergyCalibrationEngine.Pair in
            index.isMultiple(of: 2) ? pair(index, modelled: 40, rating: 1) : pair(index, modelled: 60, rating: 5)
        }
        let month = EnergyCalibrationEngine.personal(Array(swingy.prefix(29)))
        XCTAssertEqual(month.slope, 1)
        let fitted = EnergyCalibrationEngine.personal(swingy)
        XCTAssertGreaterThan(fitted.slope, 1.1)
        XCTAssertLessThanOrEqual(fitted.slope, EnergyCalibrationEngine.slopeRange.upperBound)
        XCTAssertEqual(fitted.pivot, 50, accuracy: 0.5)
    }

    func test_personal_modelReadingInvertsTheAdjustment() {
        let fit = EnergyCalibrationEngine.Personal(offset: 4, slope: 1.25, pivot: 48)
        for reading in [12.0, 48, 77] {
            XCTAssertEqual(fit.modelReading(reading + fit.adjustment(reading)), reading, accuracy: 0.0001)
        }
    }

    // MARK: - Weekly drains

    func test_energyFact_namesTheBiggestDrainsBesidesTimeAwake() throws {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let weekStart = calendar.startOfDay(for: wake)
        let days = Dictionary(uniqueKeysWithValues: (0..<4).map { offset in
            (weekStart.addingTimeInterval(Double(offset) * 86_400), ["awake": -30, "meal": -6, "training": -12, "hydration": -1, "rhythm": -3])
        })
        let fact = try XCTUnwrap(WeeklyBodyEngine.energyFact(days, thisWeek: weekStart..<weekStart.addingTimeInterval(7 * 86_400)))
        XCTAssertEqual(fact.drains, ["training", "meal"])
        XCTAssertEqual(fact.value, 12, accuracy: 0.01)
        XCTAssertNil(WeeklyBodyEngine.energyFact(Dictionary(uniqueKeysWithValues: Array(days).prefix(2).map { ($0.key, $0.value) }),
                                                 thisWeek: weekStart..<weekStart.addingTimeInterval(7 * 86_400)))
    }

    // MARK: - Widget

    func test_widgetSnapshot_stepsAlongTheCurveAndEndsAtBedtime() {
        let snapshot = EnergyWidgetSnapshot(
            updated: at(hours: 4),
            now: 62,
            ahead: [.init(date: at(hours: 4.25), value: 60), .init(date: at(hours: 4.5), value: 58), .init(date: at(hours: 16), value: 30)],
            dip: nil
        )
        XCTAssertEqual(snapshot.value(at: at(hours: 4.1)), 62)
        XCTAssertEqual(snapshot.value(at: at(hours: 4.6)), 58)
        XCTAssertEqual(snapshot.value(at: at(hours: 16)), 30)
        XCTAssertNil(snapshot.value(at: at(hours: 16.1)))
        let noCurve = EnergyWidgetSnapshot(updated: at(hours: 4), now: 62, ahead: [], dip: nil)
        XCTAssertEqual(noCurve.value(at: at(hours: 5)), 62)
        XCTAssertNil(noCurve.value(at: at(hours: 7)))
    }

    func test_widgetPublisher_skipsARewriteThatTellsTheSameStory() {
        let stored = EnergyWidgetSnapshot(
            updated: at(hours: 4),
            now: 62,
            ahead: [.init(date: at(hours: 5), value: 58), .init(date: at(hours: 16), value: 30)],
            dip: nil
        )
        let same = EnergyWidgetSnapshot(updated: at(hours: 5.1), now: 57, ahead: [.init(date: at(hours: 16), value: 31)], dip: nil)
        let moved = EnergyWidgetSnapshot(updated: at(hours: 5.1), now: 50, ahead: [.init(date: at(hours: 16), value: 25)], dip: nil)
        XCTAssertTrue(EnergyWidgetPublisher.isClose(stored, same))
        XCTAssertFalse(EnergyWidgetPublisher.isClose(stored, moved))
    }
}
