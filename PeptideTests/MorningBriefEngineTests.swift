import XCTest
@testable import Peptide

final class MorningBriefEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    /// 2026-12-15 at the given Stockholm clock time.
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 15) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func night(
        endingAt end: Date,
        asleepMinutes: Double,
        deepRemShare: Double = 0.30,
        awakeMinutes: Double = 10,
        staged: Bool = true
    ) -> SleepScoreEngine.Night {
        let asleep = asleepMinutes * 60
        let restorative = asleep * deepRemShare
        return SleepScoreEngine.Night(
            start: end.addingTimeInterval(-(asleep + awakeMinutes * 60)),
            end: end,
            deep: staged ? restorative / 2 : 0,
            core: staged ? asleep - restorative : 0,
            rem: staged ? restorative / 2 : 0,
            unspecified: staged ? 0 : asleep,
            awake: awakeMinutes * 60
        )
    }

    private func paragraph(
        now: Date,
        night: SleepScoreEngine.Night?,
        recovery: RecoveryScoreEngine.Components? = nil,
        advice: String? = "Advice.",
        pushes: Bool = false
    ) -> String? {
        MorningBriefEngine.paragraph(.init(
            now: now,
            lastNight: night,
            sleepTargetHours: 8,
            recovery: recovery,
            advice: advice,
            advicePushes: pushes
        ), calendar: calendar)
    }

    // MARK: - Push advice

    func test_pushAdvice_afterShortNight_isSoftened() {
        let text = paragraph(now: at(8), night: night(endingAt: at(7), asleepMinutes: 400), advice: "Go hard.", pushes: true)
        XCTAssertFalse(text?.contains("Go hard.") ?? true)
        XCTAssertTrue(text?.contains("ease off") ?? false)
    }

    func test_pushAdvice_afterFullNight_isKept() {
        let text = paragraph(now: at(8), night: night(endingAt: at(7), asleepMinutes: 480), advice: "Go hard.", pushes: true)
        XCTAssertTrue(text?.hasSuffix("Go hard.") ?? false)
    }

    func test_calmAdvice_afterShortNight_isKept() {
        let text = paragraph(now: at(8), night: night(endingAt: at(7), asleepMinutes: 400), advice: "Rest up.")
        XCTAssertTrue(text?.hasSuffix("Rest up.") ?? false)
    }

    // MARK: - Window

    func test_paragraph_noNight_returnsNil() {
        XCTAssertNil(paragraph(now: at(8), night: nil))
    }

    func test_paragraph_afterLunch_returnsNil() {
        XCTAssertNil(paragraph(now: at(13, 5), night: night(endingAt: at(10), asleepMinutes: 480)))
    }

    /// After a night shift the user sleeps by day: the paragraph greets
    /// that wake-up too, past lunch.
    func test_paragraph_afterDaySleepFollowingNightShift_shows() {
        XCTAssertNotNil(paragraph(now: at(15), night: night(endingAt: at(14), asleepMinutes: 420)))
    }

    func test_paragraph_daySleepMoreThanSixHoursAgo_returnsNil() {
        XCTAssertNil(paragraph(now: at(21), night: night(endingAt: at(14), asleepMinutes: 420)))
    }

    func test_paragraph_moreThanSixHoursAfterWaking_returnsNil() {
        XCTAssertNil(paragraph(now: at(12, 30), night: night(endingAt: at(6), asleepMinutes: 480)))
    }

    func test_paragraph_nightFromYesterday_returnsNil() {
        let lastNight = night(endingAt: at(23, day: 14), asleepMinutes: 120)
        XCTAssertNil(paragraph(now: at(1), night: lastNight))
    }

    func test_paragraph_endsWithCardAdvice() {
        let text = paragraph(now: at(8), night: night(endingAt: at(7), asleepMinutes: 480), advice: "Go train.")
        XCTAssertEqual(text?.hasSuffix("Go train."), true)
    }

    // MARK: - Sleep

    func test_sleepSentence_withinTenMinutesOfGoal_countsAsHit() {
        let text = MorningBriefEngine.sleepSentence(night(endingAt: at(7), asleepMinutes: 472), targetHours: 8)
        XCTAssertEqual(text, "You hit your sleep goal with 7 h 50 min asleep.")
    }

    func test_sleepSentence_shortNight_namesShortfall() {
        let text = MorningBriefEngine.sleepSentence(night(endingAt: at(7), asleepMinutes: 415), targetHours: 8)
        XCTAssertEqual(text, "You slept 6 h 55 min, 1 h 5 min under your goal.")
    }

    func test_stageSentence_restlessNight_outranksStages() {
        let restless = night(endingAt: at(7), asleepMinutes: 400, deepRemShare: 0.45, awakeMinutes: 60)
        XCTAssertEqual(MorningBriefEngine.stageSentence(restless), "You were awake a fair bit during the night.")
    }

    func test_stageSentence_solidMix_saysSolid() {
        let solid = night(endingAt: at(7), asleepMinutes: 450, deepRemShare: 0.40)
        XCTAssertEqual(MorningBriefEngine.stageSentence(solid), "Deep and REM sleep were solid.")
    }

    func test_stageSentence_lightMix_saysLight() {
        let light = night(endingAt: at(7), asleepMinutes: 450, deepRemShare: 0.20)
        XCTAssertEqual(MorningBriefEngine.stageSentence(light), "Deep and REM sleep were on the light side.")
    }

    func test_stageSentence_middleMix_staysQuiet() {
        XCTAssertNil(MorningBriefEngine.stageSentence(night(endingAt: at(7), asleepMinutes: 450, deepRemShare: 0.30)))
    }

    func test_stageSentence_noStages_staysQuiet() {
        XCTAssertNil(MorningBriefEngine.stageSentence(night(endingAt: at(7), asleepMinutes: 450, staged: false)))
    }

    // MARK: - Body

    func test_bodySentence_vitalOutsideRange_comesFirst() {
        let parts = RecoveryScoreEngine.Components(hrv: 0.9, sleep: 1, rhr: 0.9, strainSignals: [.wristTemperature])
        XCTAssertEqual(
            MorningBriefEngine.bodySentence(parts),
            "Wrist temperature was outside your normal overnight, worth watching if it stays that way."
        )
    }

    func test_bodySentence_lowHRV_saysStillRecovering() {
        let parts = RecoveryScoreEngine.Components(hrv: 0.2, sleep: 1, rhr: 0.2)
        XCTAssertEqual(MorningBriefEngine.bodySentence(parts), "HRV is below your normal, so your body is still recovering.")
    }

    func test_bodySentence_bothStrong_saysStrongSigns() {
        let parts = RecoveryScoreEngine.Components(hrv: 0.8, sleep: 1, rhr: 0.8)
        XCTAssertEqual(
            MorningBriefEngine.bodySentence(parts),
            "HRV is up and resting heart rate is low, strong signs of recovery."
        )
    }

    func test_bodySentence_onlyHRVStrong_staysQuiet() {
        XCTAssertNil(MorningBriefEngine.bodySentence(.init(hrv: 0.9, sleep: 1, rhr: nil)))
    }

    // MARK: - Evening before

    private func evening(
        night: SleepScoreEngine.Night,
        alcohol: [AlcoholEngine.Dose] = [],
        caffeine: [CaffeineEngine.Dose] = []
    ) -> String? {
        MorningBriefEngine.paragraph(.init(
            now: at(8),
            lastNight: night,
            sleepTargetHours: 8,
            recovery: nil,
            advice: nil,
            alcohol: alcohol,
            caffeine: caffeine
        ), calendar: calendar)
    }

    func test_eveningReasons_drinkStillClearingAtOnset_namesAlcohol() {
        let short = night(endingAt: at(7), asleepMinutes: 400)
        let drinks = [AlcoholEngine.Dose(date: at(23, day: 14), grams: 14)]
        XCTAssertEqual(MorningBriefEngine.eveningReasons(short, alcohol: drinks, caffeine: []), [.alcohol])
    }

    func test_eveningReasons_oneDrinkClearedBeforeSleep_staysQuiet() {
        let short = night(endingAt: at(7), asleepMinutes: 400)
        let drinks = [AlcoholEngine.Dose(date: at(17, day: 14), grams: 12)]
        XCTAssertEqual(MorningBriefEngine.eveningReasons(short, alcohol: drinks, caffeine: []), [])
    }

    func test_eveningReasons_coffeeAfterCutoff_namesTheCutoff() {
        // Onset 00:10: a usual cup after 15:45 still leaves enough at bedtime.
        let short = night(endingAt: at(7), asleepMinutes: 400)
        let coffee = [CaffeineEngine.Dose(date: at(17, day: 14), milligrams: 90)]
        XCTAssertEqual(
            MorningBriefEngine.eveningReasons(short, alcohol: [], caffeine: coffee),
            [.lateCaffeine(cutoff: at(15, 45, day: 14))]
        )
    }

    func test_eveningReasons_coffeeBeforeCutoff_staysQuiet() {
        let short = night(endingAt: at(7), asleepMinutes: 400)
        let coffee = [CaffeineEngine.Dose(date: at(13, day: 14), milligrams: 90)]
        XCTAssertEqual(MorningBriefEngine.eveningReasons(short, alcohol: [], caffeine: coffee), [])
    }

    func test_eveningReasons_drinkAfterOnset_isIgnored() {
        // Onset 00:10. With the 00:20 drink counted, the evening's 21 g
        // would still be clearing at onset; the 23:00 drink alone is not.
        let short = night(endingAt: at(7), asleepMinutes: 400)
        let drinks = [AlcoholEngine.Dose(date: at(23, day: 14), grams: 7),
                      AlcoholEngine.Dose(date: at(0, 20), grams: 14)]
        XCTAssertEqual(MorningBriefEngine.eveningReasons(short, alcohol: drinks, caffeine: []), [])
    }

    func test_eveningReasons_awakeBeforeFallingAsleep_judgesFromOnset() {
        // In bed 23:00, asleep 00:30: a drink at 23:45 came before sleep.
        let start = at(23, day: 14)
        let onset = at(0, 30)
        var lateOnset = SleepScoreEngine.Night(
            start: start, end: at(7), deep: 3600, core: 4 * 3600, rem: 3600 + 30 * 60, unspecified: 0, awake: 90 * 60
        )
        lateOnset.awakeSpans = [DateInterval(start: start, end: onset)]
        let drinks = [AlcoholEngine.Dose(date: at(23, 45, day: 14), grams: 14)]
        XCTAssertEqual(MorningBriefEngine.eveningReasons(lateOnset, alcohol: drinks, caffeine: []), [.alcohol])
    }

    func test_eveningReasons_alcoholAndLateCoffee_namesAlcoholFirst() {
        let short = night(endingAt: at(7), asleepMinutes: 400)
        XCTAssertEqual(
            MorningBriefEngine.eveningReasons(
                short,
                alcohol: [.init(date: at(23, day: 14), grams: 14)],
                caffeine: [.init(date: at(17, day: 14), milligrams: 90)]
            ),
            [.alcohol, .lateCaffeine(cutoff: at(15, 45, day: 14))]
        )
    }

    func test_paragraph_alcoholAndLateCoffee_alcoholSentenceComesFirst() {
        let text = evening(night: night(endingAt: at(7), asleepMinutes: 400),
                           alcohol: [.init(date: at(23, day: 14), grams: 14)],
                           caffeine: [.init(date: at(17, day: 14), milligrams: 90)]) ?? ""
        let alcohol = text.range(of: "You logged alcohol last night.")
        let caffeine = text.range(of: "You had caffeine after")
        XCTAssertNotNil(alcohol)
        XCTAssertNotNil(caffeine)
        if let alcohol, let caffeine {
            XCTAssertLessThan(alcohol.lowerBound, caffeine.lowerBound)
        }
    }

    func test_paragraph_daySleep_namesNoEvening() {
        // Woke 14:00 after a night shift, short: no "last night" to name.
        let daySleep = night(endingAt: at(14), asleepMinutes: 300)
        let text = MorningBriefEngine.paragraph(.init(
            now: at(15),
            lastNight: daySleep,
            sleepTargetHours: 8,
            recovery: nil,
            advice: nil,
            alcohol: [.init(date: at(7), grams: 14)]
        ), calendar: calendar)
        XCTAssertNotNil(text)
        XCTAssertFalse(text?.contains("alcohol") ?? true)
    }

    func test_paragraph_alcoholBeforeShortNight_namesIt() {
        let text = evening(night: night(endingAt: at(7), asleepMinutes: 400), alcohol: [.init(date: at(23, day: 14), grams: 14)])
        XCTAssertTrue(text?.contains("You logged alcohol last night.") ?? false)
    }

    func test_paragraph_alcoholBeforeRestlessNight_namesIt() {
        let restless = night(endingAt: at(7), asleepMinutes: 470, awakeMinutes: 60)
        let text = evening(night: restless, alcohol: [.init(date: at(21, 30, day: 14), grams: 14)])
        XCTAssertTrue(text?.contains("You logged alcohol last night.") ?? false)
    }

    func test_paragraph_alcoholBeforeGoodNight_staysQuiet() {
        let good = night(endingAt: at(7), asleepMinutes: 480)
        let text = evening(night: good, alcohol: [.init(date: at(22, day: 14), grams: 14)],
                           caffeine: [.init(date: at(17, day: 14), milligrams: 90)])
        XCTAssertFalse(text?.contains("alcohol") ?? true)
        XCTAssertFalse(text?.contains("caffeine") ?? true)
    }

    // MARK: - Duration

    func test_duration_roundsToFiveMinutes() {
        XCTAssertEqual(MorningBriefEngine.duration(43 * 60), "45 min")
        XCTAssertEqual(MorningBriefEngine.duration(8 * 3600 + 60), "8 h")
        XCTAssertEqual(MorningBriefEngine.duration(7 * 3600 + 38 * 60), "7 h 40 min")
    }
}
