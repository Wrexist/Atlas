import XCTest
@testable import Peptide

final class WatchDataTests: XCTestCase {

    /// Whole seconds: the pipeline's `.iso8601` strategy drops fractions.
    private let now = Date(timeIntervalSince1970: 1_760_166_000)

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private var vitals: WatchVitalsSnapshot {
        WatchVitalsSnapshot(
            recoveryScore: 82,
            restingHeartRate: 56,
            restingHeartRateBaseline: 58,
            hrv: 64,
            hrvBaseline: 59,
            sleep: WatchSleepSnapshot(
                score: 84,
                start: now.addingTimeInterval(-8 * 3600),
                end: now,
                deepMinutes: 72,
                coreMinutes: 236,
                remMinutes: 104,
                unspecifiedMinutes: 0,
                awakeMinutes: 18
            ),
            measuredAt: now
        )
    }

    private func entry(completed: Bool) -> WatchEntry {
        WatchEntry(id: UUID(), protocolId: UUID(), peptideName: "BPC-157", abbreviation: "BPC",
                   dose: "250 mcg", scheduledTime: now, completed: completed)
    }

    // MARK: - Wire format

    func test_roundTrip_withVitals_preservesVitals() throws {
        let data = WatchData(todayEntries: [], completedToday: 0, totalToday: 0,
                             lastUpdated: now, vitals: vitals)
        let decoded = try decoder.decode(WatchData.self, from: encoder.encode(data))
        XCTAssertEqual(decoded.vitals, vitals)
    }

    /// A phone on an older build never writes `vitals`. The Watch must
    /// still decode the rest rather than drop the whole push.
    func test_decode_payloadWithoutVitals_decodesWithNilVitals() throws {
        let json = #"{"todayEntries":[],"completedToday":0,"totalToday":0,"lastUpdated":"2025-10-11T07:00:00Z","atlasScore":142}"#
        let decoded = try decoder.decode(WatchData.self, from: Data(json.utf8))
        XCTAssertNil(decoded.vitals)
        XCTAssertEqual(decoded.atlasScore, 142)
    }

    func test_roundTrip_healthConnectedWithoutVitals_keepsConnectedFlag() throws {
        let data = WatchData(todayEntries: [], completedToday: 0, totalToday: 0,
                             lastUpdated: now, healthConnected: true)
        let decoded = try decoder.decode(WatchData.self, from: encoder.encode(data))
        XCTAssertEqual(decoded.healthConnected, true)
        XCTAssertNil(decoded.vitals)
    }

    // MARK: - Optimistic dose toggle

    func test_replacingEntries_recountsAndKeepsEveryOtherField() {
        let original = WatchData(
            todayEntries: [entry(completed: false), entry(completed: false)],
            completedToday: 0, totalToday: 2, lastUpdated: now,
            currentStreak: 5, nutrition: nil, atlasScore: 142, atlasTier: "gold",
            healthHabitsDone: 1, healthHabitsTotal: 3, measurementUnit: "metric",
            vitals: vitals
        )
        var toggled = original.todayEntries
        toggled[0].completed = true

        let updated = original.replacingEntries(toggled)

        XCTAssertEqual(updated.completedToday, 1)
        XCTAssertEqual(updated.totalToday, 2)
        XCTAssertEqual(updated.currentStreak, 5)
        XCTAssertEqual(updated.atlasScore, 142)
        XCTAssertEqual(updated.atlasTier, "gold")
        XCTAssertEqual(updated.healthHabitsTotal, 3)
        XCTAssertEqual(updated.measurementUnit, "metric")
        XCTAssertEqual(updated.vitals, vitals)
    }

    func test_replacingEntries_tickedDose_movesBelowOpenOnes() {
        let early = WatchEntry(id: UUID(), protocolId: UUID(), peptideName: "A", abbreviation: "A",
                               dose: "1", scheduledTime: now, completed: false)
        let late = WatchEntry(id: UUID(), protocolId: UUID(), peptideName: "B", abbreviation: "B",
                              dose: "1", scheduledTime: now.addingTimeInterval(3600), completed: false)
        let data = WatchData(todayEntries: [early, late], completedToday: 0, totalToday: 2, lastUpdated: now)
        var ticked = early
        ticked.completed = true

        let updated = data.replacingEntries([ticked, late])

        XCTAssertEqual(updated.todayEntries.map(\.id), [late.id, early.id])
    }

    // MARK: - Week rollover

    /// Gregorian, Monday-first, UTC, so the week edge doesn't depend on
    /// the runner's locale.
    private let utcMondayFirst: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        cal.firstWeekday = 2
        return cal
    }()

    private var lastWorkout: WidgetWorkoutSummary {
        WidgetWorkoutSummary(name: "Push", startedAt: now, finishedAt: now, setCount: 12, volumeKg: 4_000, durationMinutes: 50)
    }

    func test_forDisplay_snapshotFromLastWeek_zeroesTheWeekKeepsLastWorkout() throws {
        // `now` is Saturday 2025-10-11; the next Monday is two days on.
        let data = WatchData(todayEntries: [], completedToday: 0, totalToday: 0, lastUpdated: now,
                             training: WatchTrainingSnapshot(workoutsThisWeek: 4, lastWorkout: lastWorkout))
        let monday = now.addingTimeInterval(2 * 86_400)

        let shown = try XCTUnwrap(data.forDisplay(at: monday, calendar: utcMondayFirst).training)

        XCTAssertEqual(shown.workoutsThisWeek, 0)
        XCTAssertEqual(shown.lastWorkout, lastWorkout)
    }

    func test_forDisplay_sameWeek_keepsTheWeekCount() {
        let data = WatchData(todayEntries: [], completedToday: 0, totalToday: 0, lastUpdated: now,
                             training: WatchTrainingSnapshot(workoutsThisWeek: 4, lastWorkout: lastWorkout))
        XCTAssertEqual(data.forDisplay(at: now.addingTimeInterval(86_400), calendar: utcMondayFirst).training?.workoutsThisWeek, 4)
    }

    func test_dayLabel_withinSixDays_isWeekday_olderIsDate() {
        let english = Locale(identifier: "en_US")
        XCTAssertEqual(lastWorkout.dayLabel(at: now.addingTimeInterval(2 * 86_400), calendar: utcMondayFirst, locale: english), "Sat")
        let old = lastWorkout.dayLabel(at: now.addingTimeInterval(10 * 86_400), calendar: utcMondayFirst, locale: english)
        XCTAssertNotEqual(old, "Sat")
        XCTAssertTrue(old.contains("Oct"), old)
        XCTAssertTrue(old.contains("11"), old)
    }

    // MARK: - Day rollover and staleness

    private var nutrition: WatchNutritionSnapshot {
        WatchNutritionSnapshot(caloriesToday: 1800, calorieTarget: 2400, proteinToday: 120,
                               proteinTarget: 160, mealLoggingStreak: 4, mealEntriesToday: 3)
    }

    private var workout: WatchWorkoutSnapshot {
        WatchWorkoutSnapshot(sessionId: UUID(), name: "Push", timerStartedAt: now, pausedElapsedSeconds: nil,
                             exercises: [], selectedExerciseID: nil, rest: nil)
    }

    private func fullDay(workout: WatchWorkoutSnapshot? = nil) -> WatchData {
        WatchData(
            todayEntries: [entry(completed: true), entry(completed: false)],
            completedToday: 1, totalToday: 2, lastUpdated: now,
            currentStreak: 5, nutrition: nutrition, atlasScore: 142, atlasTodayEarned: 6,
            healthHabitsDone: 2, healthHabitsTotal: 3, trainingHabitsDone: 1, trainingHabitsTotal: 2,
            vitals: vitals, workout: workout
        )
    }

    func test_forDisplay_sameDay_keepsTheDaysProgress() {
        let shown = fullDay().forDisplay(at: now.addingTimeInterval(60))
        XCTAssertEqual(shown.totalToday, 2)
        XCTAssertEqual(shown.completedToday, 1)
        XCTAssertEqual(shown.atlasTodayEarned, 6)
        XCTAssertEqual(shown.healthHabitsDone, 2)
        XCTAssertEqual(shown.nutrition, nutrition)
    }

    /// After midnight, yesterday's doses must not be listed or tappable,
    /// the score starts the new day at zero, and yesterday's habit due
    /// counts are not passed off as today's: habits due on set weekdays
    /// differ from day to day.
    func test_forDisplay_snapshotFromEarlierDay_clearsDayProgressAndHabitCounts() {
        let shown = fullDay().forDisplay(at: now.addingTimeInterval(24 * 3600))
        XCTAssertTrue(shown.todayEntries.isEmpty)
        XCTAssertEqual(shown.completedToday, 0)
        XCTAssertEqual(shown.totalToday, 0)
        XCTAssertEqual(shown.atlasTodayEarned, 0)
        XCTAssertNil(shown.healthHabitsDone)
        XCTAssertNil(shown.healthHabitsTotal)
        XCTAssertNil(shown.trainingHabitsDone)
        XCTAssertNil(shown.trainingHabitsTotal)
        XCTAssertEqual(shown.nutrition?.caloriesToday, 0)
        XCTAssertEqual(shown.nutrition?.calorieTarget, 2400)
        XCTAssertEqual(shown.currentStreak, 5)
        XCTAssertEqual(shown.atlasScore, 142)
        XCTAssertEqual(shown.vitals?.recoveryScore, 82)
    }

    func test_awaitsToday_snapshotFromEarlierDay_isTrue() {
        XCTAssertTrue(fullDay().awaitsToday(at: now.addingTimeInterval(24 * 3600)))
        XCTAssertTrue(fullDay().forDisplay(at: now.addingTimeInterval(24 * 3600))
            .awaitsToday(at: now.addingTimeInterval(24 * 3600)))
    }

    func test_awaitsToday_sameDayOrNeverSynced_isFalse() {
        XCTAssertFalse(fullDay().awaitsToday(at: now.addingTimeInterval(60)))
        XCTAssertFalse(WatchData.empty.awaitsToday(at: now))
    }

    private let stockholm: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Stockholm") ?? .current
        return cal
    }()

    private func stockholmDate(day: Int, hour: Int, minute: Int = 0) -> Date {
        stockholm.date(from: DateComponents(year: 2025, month: 10, day: day, hour: hour, minute: minute)) ?? now
    }

    private func vitalsSnapshot(measuredAt: Date, sleepEnd: Date) -> WatchVitalsSnapshot {
        WatchVitalsSnapshot(
            recoveryScore: 82, restingHeartRate: 56, restingHeartRateBaseline: 58, hrv: 64, hrvBaseline: 59,
            sleep: WatchSleepSnapshot(score: 84, start: sleepEnd.addingTimeInterval(-8 * 3600), end: sleepEnd,
                                      deepMinutes: 72, coreMinutes: 236, remMinutes: 104,
                                      unspecifiedMinutes: 0, awakeMinutes: 18),
            measuredAt: measuredAt
        )
    }

    /// The phone re-reads vitals only when its app is opened, so the
    /// morning after, yesterday's score must not read as today's even
    /// though fewer than 24 hours have passed.
    func test_vitalsIsStale_measuredYesterdayMorning_isTrueTheNextMorning() {
        let snapshot = vitalsSnapshot(measuredAt: stockholmDate(day: 13, hour: 8), sleepEnd: stockholmDate(day: 13, hour: 7))
        XCTAssertTrue(snapshot.isStale(at: stockholmDate(day: 14, hour: 7, minute: 30), calendar: stockholm))
    }

    func test_vitalsIsStale_measuredEarlierToday_isFalse() {
        let snapshot = vitalsSnapshot(measuredAt: stockholmDate(day: 13, hour: 8), sleepEnd: stockholmDate(day: 13, hour: 7))
        XCTAssertFalse(snapshot.isStale(at: stockholmDate(day: 13, hour: 23), calendar: stockholm))
    }

    func test_vitalsIsStale_pastTwentyFourHours_isTrue() {
        XCTAssertTrue(vitals.isStale(at: now.addingTimeInterval(WatchData.vitalsStaleAfter + 60), calendar: stockholm))
    }

    func test_forDisplay_workoutPushedHoursAgo_dropsTheWorkout() {
        let data = fullDay(workout: workout)
        XCTAssertNotNil(data.forDisplay(at: now.addingTimeInterval(3600)).workout)
        XCTAssertNil(data.forDisplay(at: now.addingTimeInterval(WatchData.workoutStaleAfter + 1)).workout)
    }

    /// The phone refreshes vitals only when its app is opened, so the
    /// morning after, yesterday's night must not be shown as last night.
    /// Recovery stays, for the page to show with its age.
    func test_forDisplay_sleepEndedYesterday_dropsOnlyTheSleep() {
        let measured = stockholmDate(day: 13, hour: 8)
        let data = WatchData(todayEntries: [], completedToday: 0, totalToday: 0, lastUpdated: measured,
                             vitals: vitalsSnapshot(measuredAt: measured, sleepEnd: stockholmDate(day: 13, hour: 7)))
        XCTAssertNotNil(data.forDisplay(at: stockholmDate(day: 13, hour: 23, minute: 50), calendar: stockholm).vitals?.sleep)
        let shown = data.forDisplay(at: stockholmDate(day: 14, hour: 7, minute: 30), calendar: stockholm)
        XCTAssertNil(shown.vitals?.sleep)
        XCTAssertEqual(shown.vitals?.recoveryScore, 82)
        XCTAssertEqual(shown.vitals?.measuredAt, measured)
    }

    /// The Watch Next Dose complication flags a missed dose with the same
    /// five-minute grace as the iPhone Protocol widgets.
    func test_doseOverdueAt_fiveMinutesAfterTheDose_isTheOverdueInstant() {
        let due = stockholmDate(day: 13, hour: 8)
        XCTAssertEqual(WatchData.doseOverdueAt(due), stockholmDate(day: 13, hour: 8, minute: 5))
    }

    // MARK: - Push change detection

    func test_hasSameContent_differentStampOnly_isTrue() {
        let data = fullDay()
        XCTAssertTrue(data.stamped(now.addingTimeInterval(300)).hasSameContent(as: data))
    }

    func test_hasSameContent_doseToggled_isFalse() {
        let data = fullDay()
        var entries = data.todayEntries
        entries[1].completed = true
        XCTAssertFalse(data.replacingEntries(entries).hasSameContent(as: data))
    }

    func test_changesComplications_doseCountOrWorkoutStartChanges_isTrue() {
        let data = fullDay()
        var entries = data.todayEntries
        entries[1].completed = true
        XCTAssertTrue(data.replacingEntries(entries).changesComplications(from: data))
        XCTAssertTrue(data.replacingWorkout(workout).changesComplications(from: data))
    }

    private var energy: EnergyWidgetSnapshot {
        EnergyWidgetSnapshot(
            updated: now,
            now: 64,
            ahead: [.init(date: now.addingTimeInterval(3600), value: 58), .init(date: now.addingTimeInterval(8 * 3600), value: 31)],
            dip: nil
        )
    }

    private func withEnergy(_ energy: EnergyWidgetSnapshot?) -> WatchData {
        WatchData(todayEntries: [], completedToday: 0, totalToday: 0, lastUpdated: now, energy: energy)
    }

    func test_energy_roundTripsThroughThePipeline() throws {
        let decoded = try decoder.decode(WatchData.self, from: encoder.encode(withEnergy(energy)))
        XCTAssertEqual(decoded.energy, energy)
        XCTAssertEqual(decoded.energy?.value(at: now.addingTimeInterval(2 * 3600)), 58)
    }

    func test_energy_unreadableCurve_keepsTheRestOfTheSnapshot() throws {
        var json = try JSONSerialization.jsonObject(with: encoder.encode(withEnergy(energy))) as! [String: Any]
        json["energy"] = ["now": "broken"]
        let decoded = try decoder.decode(WatchData.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.energy)
        XCTAssertEqual(decoded.lastUpdated, now)
    }

    func test_changesComplications_newEnergyCurve_isTrue() {
        XCTAssertTrue(withEnergy(energy).changesComplications(from: withEnergy(nil)))
        XCTAssertFalse(withEnergy(energy).changesComplications(from: withEnergy(energy)))
    }

    /// Set edits arrive many times a minute and must not spend the daily
    /// complication-transfer budget.
    func test_changesComplications_sameWorkoutEdited_isFalse() {
        let started = workout
        let running = fullDay(workout: started)
        let edited = WatchWorkoutSnapshot(sessionId: started.sessionId, name: "Push day", timerStartedAt: now,
                                          pausedElapsedSeconds: 30, exercises: [], selectedExerciseID: nil, rest: nil)
        XCTAssertFalse(running.replacingWorkout(edited).changesComplications(from: running))
    }

    /// The phone stamps each workout push so the Watch can tell it from an
    /// older one; the Watch's optimistic copy keeps the push's date.
    func test_replacingWorkout_stampsOnlyWhenGivenADate() {
        let later = now.addingTimeInterval(30)
        XCTAssertEqual(fullDay().replacingWorkout(workout).lastUpdated, now)
        XCTAssertEqual(fullDay().replacingWorkout(workout, updatedAt: later).lastUpdated, later)
    }

    func test_decode_payloadWithoutHapticsSetting_decodesWithNil() throws {
        let json = #"{"todayEntries":[],"completedToday":0,"totalToday":0,"lastUpdated":"2025-10-11T07:00:00Z"}"#
        let decoded = try decoder.decode(WatchData.self, from: Data(json.utf8))
        XCTAssertNil(decoded.hapticsEnabled)
    }

    // MARK: - Sleep snapshot

    func test_sleepBand_matchesScoreCutPoints() {
        let cases: [(Int, SleepBand)] = [
            (40, .veryLow), (41, .low), (60, .low), (61, .ok),
            (80, .ok), (81, .high), (95, .high), (96, .veryHigh),
        ]
        for (score, band) in cases {
            XCTAssertEqual(SleepBand(score: score), band, "score \(score)")
        }
    }

    func test_sleepSnapshot_asleepMinutes_excludesAwake() {
        XCTAssertEqual(vitals.sleep?.asleepMinutes, 412)
        XCTAssertEqual(vitals.sleep?.hasStages, true)
    }

    func test_stressSnapshot_freshForAnHourOnly() {
        let at = Date(timeIntervalSince1970: 1_760_166_000)
        let stress = WatchStressSnapshot(level: 62, zone: "raised", at: at)
        XCTAssertTrue(stress.isFresh(at: at.addingTimeInterval(59 * 60)))
        XCTAssertFalse(stress.isFresh(at: at.addingTimeInterval(61 * 60)))
    }

    func test_vitalsFromAnOlderPhone_decodeWithoutStress() throws {
        let json = #"{"measuredAt":0}"#
        let vitals = try JSONDecoder().decode(WatchVitalsSnapshot.self, from: Data(json.utf8))
        XCTAssertNil(vitals.stress)
    }

    func test_vitalsFromAnOlderPhone_decodeWithoutTrainingPlan() throws {
        let json = #"{"measuredAt":0,"recoveryScore":82}"#
        let vitals = try JSONDecoder().decode(WatchVitalsSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(vitals.recoveryScore, 82)
        XCTAssertNil(vitals.trainingPlan)
    }

    func test_vitalsTrainingPlan_roundTripsAndSurvivesDroppingTheNight() throws {
        var vitals = WatchVitalsSnapshot(recoveryScore: 82, restingHeartRate: nil, restingHeartRateBaseline: nil,
                                         hrv: nil, hrvBaseline: nil, sleep: nil, measuredAt: now)
        vitals.trainingPlan = WatchVitalsSnapshot.restPlan

        let decoded = try decoder.decode(WatchVitalsSnapshot.self, from: encoder.encode(vitals))

        XCTAssertEqual(decoded.trainingPlan, WatchVitalsSnapshot.restPlan)
        XCTAssertEqual(decoded.withoutSleep.trainingPlan, WatchVitalsSnapshot.restPlan)
    }
}
