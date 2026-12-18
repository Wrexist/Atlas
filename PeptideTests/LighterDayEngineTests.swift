import XCTest
@testable import Peptide

final class LighterDayEngineTests: XCTestCase {

    private func shift(_ start: Int, _ end: Int) -> WorkSchedule.Shift {
        WorkSchedule.Shift(start: start * 60, end: end * 60, breakStart: nil, breakMinutes: 0)
    }

    private func reason(
        yesterday: WorkSchedule.Shift? = nil,
        commute: Int = 0,
        asleep: Int? = nil,
        energy: Int? = nil,
        feel: ReadinessEngine.Feel = .none,
        readiness: ReadinessEngine.Assessment = .unknown
    ) -> LighterDayEngine.Reason? {
        var feel = feel
        feel.energy = energy ?? feel.energy
        return LighterDayEngine.reason(
            yesterday: yesterday, commuteMinutes: commute, asleepMinutes: asleep, feel: feel, readiness: readiness
        )
    }

    private let mild = ReadinessEngine.Assessment(level: .normal, reason: .typical, mildSignal: true)
    private let lowHRV = ReadinessEngine.Assessment(level: .low, reason: .hrvBelowBaseline)

    func test_usualDay_isNotLighter() {
        XCTAssertNil(reason(yesterday: shift(8, 17), commute: 30, asleep: 7 * 60, energy: 4))
    }

    func test_eveningShiftHomeAfterTen_isLateShift() {
        XCTAssertEqual(reason(yesterday: shift(14, 22), commute: 20), .lateShift)
    }

    func test_eveningShiftHomeAtTen_isNotLate() {
        XCTAssertNil(reason(yesterday: shift(13, 21), commute: 60))
    }

    func test_nightShiftEndingThisMorning_isLateShift() {
        XCTAssertEqual(reason(yesterday: shift(22, 6)), .lateShift)
    }

    func test_nightUnderSixHours_isShortSleep() {
        XCTAssertEqual(reason(asleep: 5 * 60 + 30), .shortSleep)
    }

    func test_sixHourNight_isNotShort() {
        XCTAssertNil(reason(asleep: 6 * 60))
    }

    func test_shortNight_usesReadinessThreshold() {
        XCTAssertEqual(Double(LighterDayEngine.shortSleepMinutes), ReadinessEngine.shortSleepHours * 60)
    }

    func test_lowHRVReadiness_isLowRecovery() {
        let low = ReadinessEngine.Assessment(level: .low, reason: .hrvBelowBaseline)
        XCTAssertEqual(reason(asleep: 8 * 60, energy: 4, readiness: low), .lowRecovery)
    }

    func test_lowVitalsReadiness_isLowRecovery() {
        let low = ReadinessEngine.Assessment(level: .low, reason: .vitalsOutsideRange)
        XCTAssertEqual(reason(readiness: low), .lowRecovery)
    }

    func test_shortSleepReadinessWithoutNightData_isShortSleep() {
        let low = ReadinessEngine.Assessment(level: .low, reason: .shortSleep)
        XCTAssertEqual(reason(readiness: low), .shortSleep)
    }

    func test_normalOrReadyReadiness_isNotLighter() {
        XCTAssertNil(reason(readiness: ReadinessEngine.Assessment(level: .normal, reason: .typical)))
        XCTAssertNil(reason(readiness: ReadinessEngine.Assessment(level: .ready, reason: .hrvAboveBaseline)))
    }

    func test_lowRecoveryAndLowEnergy_namesRecovery() {
        let low = ReadinessEngine.Assessment(level: .low, reason: .restingHeartRateAboveBaseline)
        XCTAssertEqual(reason(energy: 1, readiness: low), .lowRecovery)
    }

    func test_nightWithNoAsleepData_isNotShort() {
        XCTAssertNil(reason(asleep: 0))
    }

    func test_lowCheckInEnergyWithMildSign_isLowEnergy() {
        XCTAssertEqual(reason(energy: 2, readiness: mild), .lowEnergy)
        XCTAssertEqual(reason(energy: 1, readiness: mild), .lowEnergy)
        XCTAssertNil(reason(energy: 3, readiness: mild))
    }

    // MARK: - Check-in and effort

    func test_lowCheckInAlone_noLighterDay() {
        XCTAssertNil(reason(energy: 1))
        XCTAssertNil(reason(feel: ReadinessEngine.Feel(sleepQuality: 2, recovery: 1)))
    }

    func test_lowCheckInPlusLowHRV_lighterDay() {
        XCTAssertEqual(reason(feel: ReadinessEngine.Feel(recovery: 2), readiness: lowHRV), .lowRecovery)
    }

    func test_lowCheckInPlusMildSign_lighterDay() {
        XCTAssertEqual(reason(feel: ReadinessEngine.Feel(sleepQuality: 2), readiness: mild), .lowRecovery)
    }

    func test_lowCheckInPlusHardSessions_noLighterDay() {
        let feel = ReadinessEngine.Feel(recovery: 1, lastEffort: 5, effortBefore: 5)
        XCTAssertEqual(ReadinessEngine.subjectiveSignals(feel), 2)
        XCTAssertNil(reason(feel: feel), "two subjective signals and nothing from Health")
    }

    func test_hardSessionsPlusMildSign_lighterDay() {
        XCTAssertEqual(reason(feel: ReadinessEngine.Feel(lastEffort: 5, effortBefore: 4), readiness: mild), .lowRecovery)
    }

    func test_mildSignAlone_noLighterDay() {
        XCTAssertNil(reason(readiness: mild))
        XCTAssertNil(reason(feel: ReadinessEngine.Feel(energy: 3, sleepQuality: 3, recovery: 3), readiness: mild))
    }

    func test_oneHardSession_isNotASignal() {
        XCTAssertEqual(ReadinessEngine.subjectiveSignals(ReadinessEngine.Feel(lastEffort: 5, effortBefore: 3)), 0)
        XCTAssertEqual(ReadinessEngine.subjectiveSignals(ReadinessEngine.Feel(lastEffort: 4, effortBefore: 5)), 0)
        XCTAssertEqual(ReadinessEngine.subjectiveSignals(ReadinessEngine.Feel(lastEffort: 5)), 0, "missing effort is neutral")
    }

    func test_lateShiftAndShortNight_namesTheShift() {
        XCTAssertEqual(reason(yesterday: shift(15, 23), asleep: 4 * 60, energy: 1), .lateShift)
    }

    // MARK: - After a night shift

    private func afterNight(feel: ReadinessEngine.Feel = .none, asleep: Int? = nil, _ readiness: ReadinessEngine.Assessment) -> LighterDayEngine.Reason? {
        LighterDayEngine.reason(
            yesterday: nil, commuteMinutes: 0, asleepMinutes: asleep, feel: feel, readiness: readiness, afterNightShift: true
        )
    }

    func test_postNightShiftLowHRVOnly_noLighterDay() {
        XCTAssertNil(afterNight(lowHRV))
        XCTAssertNil(afterNight(ReadinessEngine.Assessment(level: .low, reason: .hrvBelowBaseline, restingHeartRateRose: false)))
        XCTAssertNil(afterNight(feel: ReadinessEngine.Feel(recovery: 1), lowHRV), "a low check-in doesn't back it up either")
    }

    func test_postNightShiftLowHRVAndRestingRise_lighterDay() {
        let backed = ReadinessEngine.Assessment(level: .low, reason: .hrvBelowBaseline, restingHeartRateRose: true)
        XCTAssertEqual(afterNight(backed), .lowRecovery)
    }

    func test_postNightShiftLowHRVAndShortNight_lighterDay() {
        XCTAssertEqual(afterNight(asleep: 5 * 60, lowHRV), .shortSleep)
    }

    func test_postNightShiftHighRestingHeartRate_stillCounts() {
        XCTAssertEqual(afterNight(ReadinessEngine.Assessment(level: .low, reason: .restingHeartRateAboveBaseline)), .lowRecovery)
    }

    func test_nightShiftEndingYesterday_isAfterNightShift() {
        XCTAssertTrue(LighterDayEngine.isAfterNightShift(dayBefore: shift(22, 6)))
        XCTAssertFalse(LighterDayEngine.isAfterNightShift(dayBefore: shift(14, 22)))
    }

    func test_nightShiftEndingThisMorning_isALateShift() {
        XCTAssertEqual(LighterDayEngine.reason(yesterday: shift(22, 6), commuteMinutes: 0, asleepMinutes: nil, readiness: lowHRV), .lateShift)
    }

    // MARK: - Session builder length

    func test_lighterDay_buildsTheShortestLength() {
        let fit = WorkFit.today(schedule: nil, lighterDay: .shortSleep, options: [30, 45, 60, 75])
        XCTAssertEqual(fit?.minutes, 30)
    }

    func test_lowRecoveryDay_buildsTheShortestLength() {
        let fit = WorkFit.today(schedule: nil, lighterDay: .lowRecovery, options: [30, 45, 60, 75])
        XCTAssertEqual(fit?.minutes, 30)
    }

    func test_usualDayWithoutWork_keepsTheSavedLength() {
        XCTAssertNil(WorkFit.today(schedule: nil, lighterDay: nil, options: [30, 45, 60, 75]))
    }

    // MARK: - Illness watch

    private func illnessReadiness(last: Set<IllnessWatchEngine.Signal>, before: Set<IllnessWatchEngine.Signal> = []) -> ReadinessEngine.Assessment {
        var readiness = ReadinessEngine.Assessment(level: .normal, reason: .typical)
        readiness.illness = IllnessWatchEngine.Nights(lastNight: last, nightBefore: before)
        return readiness
    }

    func test_rhrAndTempUp_lighterDayIllness() {
        let readiness = illnessReadiness(last: [.wristTemperature, .restingHeartRate])

        XCTAssertEqual(reason(asleep: 8 * 60, readiness: readiness), .illness([.restingHeartRate, .wristTemperature]))
    }

    func test_onlyRhrUp_noIllness() {
        XCTAssertNil(reason(asleep: 8 * 60, readiness: illnessReadiness(last: [.restingHeartRate])))
    }

    func test_twoNights_restOrWalk() {
        let readiness = illnessReadiness(last: [.restingHeartRate, .respiratoryRate], before: [.restingHeartRate, .wristTemperature])

        XCTAssertEqual(reason(readiness: readiness), .illnessRest([.restingHeartRate, .respiratoryRate]))
    }

    func test_illnessAfterNightShiftWithoutTemperature_isNotIllness() {
        let result = LighterDayEngine.reason(
            yesterday: nil, commuteMinutes: 0, asleepMinutes: 8 * 60,
            readiness: illnessReadiness(last: [.restingHeartRate, .respiratoryRate]), afterNightShift: true
        )

        XCTAssertNil(result)
    }

    func test_illnessAfterNightShiftWithTemperature_isIllness() {
        let result = LighterDayEngine.reason(
            yesterday: nil, commuteMinutes: 0, asleepMinutes: 8 * 60,
            readiness: illnessReadiness(last: [.restingHeartRate, .wristTemperature]), afterNightShift: true
        )

        XCTAssertEqual(result, .illness([.restingHeartRate, .wristTemperature]))
    }

    func test_lateShiftAndIllness_staysLateShift() {
        let readiness = illnessReadiness(last: [.restingHeartRate, .wristTemperature])

        XCTAssertEqual(reason(yesterday: shift(14, 22), commute: 20, readiness: readiness), .lateShift)
    }

    func test_illnessBeforeShortSleep() {
        let readiness = illnessReadiness(last: [.restingHeartRate, .wristTemperature])

        XCTAssertEqual(reason(asleep: 4 * 60, readiness: readiness), .illness([.restingHeartRate, .wristTemperature]))
    }

    // MARK: - Short rest between shifts

    func test_underElevenHoursBetweenShifts_homeBeforeTen_isLateShift() {
        let reason = LighterDayEngine.reason(
            yesterday: shift(12, 21), today: shift(6, 14), commuteMinutes: 15, asleepMinutes: 7 * 60
        )
        XCTAssertEqual(reason, .lateShift)
    }

    func test_elevenHoursOrMoreBetweenShifts_isNotLighter() {
        XCTAssertNil(LighterDayEngine.reason(
            yesterday: shift(10, 19), today: shift(6, 14), commuteMinutes: 0, asleepMinutes: 7 * 60
        ))
    }
    // MARK: - Stress

    private func stressReason(_ stress: LighterDayEngine.Stress, readiness: ReadinessEngine.Assessment = .unknown) -> LighterDayEngine.Reason? {
        LighterDayEngine.reason(yesterday: nil, commuteMinutes: 0, asleepMinutes: nil, readiness: readiness, stress: stress)
    }

    func test_feltStressedThreeDaysAndHighYesterday_isHighStress() {
        XCTAssertEqual(stressReason(.init(feltDays: 3, highMinutesYesterday: 75)), .highStress)
    }

    func test_feltStressAlone_isNotLighter() {
        XCTAssertNil(stressReason(.init(feltDays: 5, highMinutesYesterday: 20)))
        XCTAssertNil(stressReason(.init(feltDays: 5)))
    }

    func test_measuredStressAlone_isNotLighter() {
        XCTAssertNil(stressReason(.init(feltDays: 2, highMinutesYesterday: 180)))
    }

    func test_veryStressedTodayWithLowHRV_isHighStress() {
        let hrvDip = ReadinessEngine.Assessment(level: .normal, reason: .hrvBelowBaseline)
        XCTAssertEqual(stressReason(.init(feltVeryStressedToday: true), readiness: hrvDip), .highStress)
    }

    func test_lowRecovery_winsOverStress() {
        XCTAssertEqual(stressReason(.init(feltDays: 4, highMinutesYesterday: 90), readiness: lowHRV), .lowRecovery)
    }

    // MARK: - Felt stress days

    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// 2026-03-10 18:00 UTC.
    private var now: Date { Date(timeIntervalSince1970: 1_773_165_600) }

    private func daysAgo(_ days: Int, hour: Int = 9) -> Date {
        let day = utc.date(byAdding: .day, value: -days, to: utc.startOfDay(for: now))!
        return day.addingTimeInterval(TimeInterval(hour * 3600))
    }

    private func checkIn(daysAgo days: Int, mood: Int) -> OutcomeEntry {
        OutcomeEntry(date: utc.startOfDay(for: daysAgo(days)), energy: 3, sleepQuality: 3, recovery: 3, mood: mood, focus: 3)
    }

    private func journal(daysAgo days: Int, _ feelings: [Feeling]) -> HealthJournalEntry {
        HealthJournalEntry(day: utc.startOfDay(for: daysAgo(days)), mood: .okay, feelings: feelings.map(\.rawValue), calendar: utc)
    }

    private func feltDays(
        checkIns: [OutcomeEntry] = [],
        health: [Date] = [],
        journal: [HealthJournalEntry] = []
    ) -> Int {
        LighterDayEngine.feltStressDays(
            checkIns: checkIns,
            healthStressedDays: Set(health.map { utc.startOfDay(for: $0) }),
            journal: journal,
            now: now,
            calendar: utc
        )
    }

    func test_stressedWordInCheckInOnly_countsEachDay() {
        let entries = [journal(daysAgo: 0, [.stressed]), journal(daysAgo: 1, [.drained, .stressed]), journal(daysAgo: 2, [.stressed])]
        XCTAssertEqual(feltDays(journal: entries), 3)
    }

    func test_otherFeelingWords_doNotCount() {
        let entries = [journal(daysAgo: 0, [.drained]), journal(daysAgo: 1, [.irritated, .sad]), journal(daysAgo: 2, [.calm])]
        XCTAssertEqual(feltDays(journal: entries), 0)
    }

    func test_healthStateOfMindOnly_countsEachDay() {
        XCTAssertEqual(feltDays(health: [daysAgo(0), daysAgo(3, hour: 21)]), 2)
    }

    func test_wordAndHealthAndLowMoodOnSameDay_countOnce() {
        let count = feltDays(
            checkIns: [checkIn(daysAgo: 1, mood: 2)],
            health: [daysAgo(1, hour: 20)],
            journal: [journal(daysAgo: 1, [.stressed])]
        )
        XCTAssertEqual(count, 1)
    }

    func test_stressedWordOutsideWindow_isLeftOut() {
        let entries = [journal(daysAgo: LighterDayEngine.stressWindowDays, [.stressed]), journal(daysAgo: 0, [.stressed])]
        XCTAssertEqual(feltDays(journal: entries), 1)
    }

    func test_stressedWordsWithoutBodySignal_isNotLighter() {
        let days = feltDays(journal: (0..<LighterDayEngine.stressWindowDays).map { journal(daysAgo: $0, [.stressed]) })
        XCTAssertEqual(days, LighterDayEngine.stressWindowDays)
        XCTAssertNil(stressReason(.init(feltDays: days, highMinutesYesterday: 20)))
        XCTAssertNil(stressReason(.init(feltDays: days)))
    }

    func test_stressedWordsWithHighMinutesYesterday_isHighStress() {
        let days = feltDays(journal: (0..<3).map { journal(daysAgo: $0, [.stressed]) })
        XCTAssertEqual(stressReason(.init(feltDays: days, highMinutesYesterday: 75)), .highStress)
    }

    func test_advisesRest_onlyForTheTwoNightRise() {
        XCTAssertTrue(LighterDayEngine.Reason.illnessRest([.restingHeartRate]).advisesRest)
        XCTAssertFalse(LighterDayEngine.Reason.illness([.restingHeartRate]).advisesRest)
        XCTAssertFalse(LighterDayEngine.Reason.lateShift.advisesRest)
        XCTAssertFalse(LighterDayEngine.Reason.highStress.advisesRest)
    }
}
