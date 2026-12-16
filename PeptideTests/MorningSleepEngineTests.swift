import XCTest
@testable import Peptide

final class MorningSleepEngineTests: XCTestCase {

    /// 2025-10-10 22:00 UTC. Whole seconds, so nothing depends on rounding.
    private let bedtime = Date(timeIntervalSince1970: 1_760_133_600)

    private func night(startingAt hour: Double = 0, asleepHours: Double = 8, awakeMinutes: Double = 0) -> SleepScoreEngine.Night {
        let start = bedtime.addingTimeInterval(hour * 3600)
        let asleep = asleepHours * 3600
        return SleepScoreEngine.Night(
            start: start,
            end: start.addingTimeInterval(asleep + awakeMinutes * 60),
            deep: asleep * 0.15,
            core: asleep * 0.6,
            rem: asleep * 0.25,
            unspecified: 0,
            awake: awakeMinutes * 60
        )
    }

    // MARK: - When to show

    func test_shouldShow_firstOpenAfterWaking_isTrue() {
        let night = night()
        XCTAssertTrue(MorningSleepEngine.shouldShow(night: night, lastShownEnd: nil, now: night.end.addingTimeInterval(20 * 60)))
    }

    func test_shouldShow_nightAlreadyShown_isFalse() {
        let night = night()
        XCTAssertFalse(MorningSleepEngine.shouldShow(night: night, lastShownEnd: night.end, now: night.end.addingTimeInterval(3600)))
    }

    /// A late watch sample stretches the shown night's end; it is still the
    /// same night and must not greet twice.
    func test_shouldShow_shownNightGrewByALateSample_isFalse() {
        let shown = night(asleepHours: 7)
        let grown = night(asleepHours: 7.5)
        XCTAssertFalse(MorningSleepEngine.shouldShow(night: grown, lastShownEnd: shown.end, now: grown.end.addingTimeInterval(600)))
    }

    func test_shouldShow_nextNightAfterAShownOne_isTrue() {
        let yesterday = night()
        let tonight = night(startingAt: 24)
        XCTAssertTrue(MorningSleepEngine.shouldShow(night: tonight, lastShownEnd: yesterday.end, now: tonight.end.addingTimeInterval(600)))
    }

    func test_shouldShow_napOrBrokenShortSleep_isFalse() {
        let nap = night(asleepHours: 1.5)
        XCTAssertFalse(MorningSleepEngine.shouldShow(night: nap, lastShownEnd: nil, now: nap.end.addingTimeInterval(600)))
    }

    func test_shouldShow_firstOpenLateInTheDay_isFalse() {
        let night = night()
        let evening = night.end.addingTimeInterval(MorningSleepEngine.maximumAge + 60)
        XCTAssertFalse(MorningSleepEngine.shouldShow(night: night, lastShownEnd: nil, now: evening))
    }

    func test_shouldShow_noNight_isFalse() {
        XCTAssertFalse(MorningSleepEngine.shouldShow(night: nil, lastShownEnd: nil, now: bedtime))
    }

    /// A shift worker's daytime sleep counts the same as a night.
    func test_shouldShow_daytimeSleepAfterANightShift_isTrue() {
        let lastNight = night()
        let daySleep = night(startingAt: 11, asleepHours: 6)
        XCTAssertTrue(MorningSleepEngine.shouldShow(night: daySleep, lastShownEnd: lastNight.end, now: daySleep.end.addingTimeInterval(900)))
    }

    // MARK: - Summary

    func test_energyLevel_bandsByRecoveryScore() {
        XCTAssertEqual(MorningSleepEngine.energyLevel(85), .charged)
        XCTAssertEqual(MorningSleepEngine.energyLevel(MorningSleepEngine.chargedFrom), .charged)
        XCTAssertEqual(MorningSleepEngine.energyLevel(60), .steady)
        XCTAssertEqual(MorningSleepEngine.energyLevel(MorningSleepEngine.lowBelow), .steady)
        XCTAssertEqual(MorningSleepEngine.energyLevel(MorningSleepEngine.lowBelow - 1), .low)
    }

    func test_summary_scoresTheNightLikeTheSleepCard() {
        let night = night(asleepHours: 7, awakeMinutes: 20)
        let summary = MorningSleepEngine.summary(night: night, energy: 64, targetHours: 8)
        XCTAssertEqual(summary.sleepScore, SleepScoreEngine.score(night, targetHours: 8))
        XCTAssertEqual(summary.energyLevel, .steady)
    }

    func test_summary_withoutRecoveryHistory_hasNoEnergy() {
        let summary = MorningSleepEngine.summary(night: night(), energy: nil, targetHours: 8)
        XCTAssertNil(summary.energy)
        XCTAssertNil(summary.energyLevel)
    }

    func test_summary_clampsEnergyToAPercentage() {
        XCTAssertEqual(MorningSleepEngine.summary(night: night(), energy: 130, targetHours: 8).energy, 100)
    }

    // MARK: - Headline follows today's plan

    func test_headline_chargedWithNothingLighter_pushes() {
        XCTAssertEqual(MorningSleepEngine.headline(MorningSleepEngine.summary(night: night(), energy: 85, targetHours: 8)), .charged)
    }

    /// A late shift or a short night lightens the plan even when the
    /// energy ring is full: the sheet must not say "push" beside it.
    func test_headline_chargedOnALighterDay_saysThePlanIsLighter() {
        let summary = MorningSleepEngine.summary(night: night(), energy: 85, targetHours: 8, lighterDay: .lateShift)
        XCTAssertEqual(MorningSleepEngine.headline(summary), .lighterPlan)
    }

    func test_headline_lowOnALighterDay_keepsTheLowLine() {
        let summary = MorningSleepEngine.summary(night: night(), energy: 30, targetHours: 8, lighterDay: .shortSleep)
        XCTAssertEqual(MorningSleepEngine.headline(summary), .low)
    }

    func test_headline_restOrWalkDay_beatsAnyEnergy() {
        let summary = MorningSleepEngine.summary(
            night: night(), energy: 90, targetHours: 8,
            lighterDay: .illnessRest([.restingHeartRate, .wristTemperature])
        )
        XCTAssertEqual(MorningSleepEngine.headline(summary), .restDay)
    }

    func test_headline_withoutEnergy_readsTheNight() {
        XCTAssertEqual(MorningSleepEngine.headline(MorningSleepEngine.summary(night: night(), energy: nil, targetHours: 8)), .goodNight)
    }

    // MARK: - Ledger

    func test_ledger_remembersTheShownNight() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "MorningSleepEngineTests"))
        defaults.removePersistentDomain(forName: "MorningSleepEngineTests")
        XCTAssertNil(MorningSleepLedger.lastShownEnd(in: defaults))
        let night = night()
        MorningSleepLedger.markShown(night, in: defaults)
        XCTAssertEqual(MorningSleepLedger.lastShownEnd(in: defaults), night.end)
    }
}
