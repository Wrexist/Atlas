import XCTest
@testable import Peptide

final class SelfCompassionEngineTests: XCTestCase {

    private var stockholm: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    /// 16 December 2026 at `hour`, Stockholm.
    private func date(_ hour: Int, day: Int = 16) -> Date {
        stockholm.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private var skippedSession: SelfCompassionEngine.Yesterday {
        var yesterday = SelfCompassionEngine.Yesterday()
        yesterday.workoutMissed = true
        return yesterday
    }

    private var shortProtein: SelfCompassionEngine.Yesterday {
        var yesterday = SelfCompassionEngine.Yesterday()
        yesterday.proteinEatenG = 80
        yesterday.proteinTargetG = 150
        yesterday.mealsLogged = 3
        return yesterday
    }

    private func trigger(_ yesterday: SelfCompassionEngine.Yesterday, at now: Date, dismissedDay: String? = nil) -> SelfCompassionEngine.Trigger? {
        SelfCompassionEngine.trigger(yesterday: yesterday, now: now, calendar: stockholm, dismissedDay: dismissedDay)
    }

    // MARK: - Triggers

    func test_trigger_plannedSessionNotDone_morning_isWorkout() {
        XCTAssertEqual(trigger(skippedSession, at: date(8)), .workout)
    }


    func test_trigger_proteinClearlyShort_isProtein() {
        XCTAssertEqual(trigger(shortProtein, at: date(8)), .protein)
    }

    func test_trigger_proteinJustUnderTarget_isNone() {
        var yesterday = shortProtein
        yesterday.proteinEatenG = 140
        XCTAssertNil(trigger(yesterday, at: date(8)))
    }

    func test_trigger_proteinWithOneMealLogged_isNone() {
        var yesterday = shortProtein
        yesterday.mealsLogged = 1
        XCTAssertNil(trigger(yesterday, at: date(8)))
    }

    func test_trigger_bothShort_workoutComesFirst() {
        var yesterday = shortProtein
        yesterday.workoutMissed = true
        XCTAssertEqual(trigger(yesterday, at: date(8)), .workout)
    }

    // MARK: - Whether yesterday's session was missed

    /// Last night's close picked training for 15 December; Health is
    /// connected and read at 07:00 on the 16th with nothing in it.
    private var pickedTraining: SelfCompassionEngine.WorkoutEvidence {
        SelfCompassionEngine.WorkoutEvidence(
            closePlannedRest: false,
            healthConnected: true,
            healthRead: ExternalWorkoutRead(days: [], at: date(7))
        )
    }

    private func missed(_ evidence: SelfCompassionEngine.WorkoutEvidence) -> Bool {
        SelfCompassionEngine.missedPlannedWorkout(evidence, yesterday: date(0, day: 15), now: date(8), calendar: stockholm)
    }

    func test_missed_explicitPlanAndFreshEmptyRead_isMissed() {
        XCTAssertTrue(missed(pickedTraining))
    }

    func test_missed_healthConnectedButNeverRead_isSilent() {
        var evidence = pickedTraining
        evidence.healthRead = nil
        XCTAssertFalse(missed(evidence))
    }

    func test_missed_readBeforeToday_isSilent() {
        var evidence = pickedTraining
        evidence.healthRead = ExternalWorkoutRead(days: [], at: date(22, day: 15))
        XCTAssertFalse(missed(evidence))
    }

    func test_missed_readHoldsYesterday_isSilent() {
        var evidence = pickedTraining
        evidence.healthRead = ExternalWorkoutRead(days: [stockholm.startOfDay(for: date(18, day: 15))], at: date(7))
        XCTAssertFalse(missed(evidence))
    }

    func test_missed_noClose_isSilent() {
        var evidence = pickedTraining
        evidence.closePlannedRest = nil
        XCTAssertFalse(missed(evidence))
    }

    func test_missed_trainedInAtlas_isSilent() {
        var evidence = pickedTraining
        evidence.trainedInAtlas = true
        XCTAssertFalse(missed(evidence))
    }

    func test_missed_withoutHealth_explicitPlan_isMissed() {
        let evidence = SelfCompassionEngine.WorkoutEvidence(closePlannedRest: false)
        XCTAssertTrue(missed(evidence))
    }

    func test_externalWorkoutRead_countsStartAndEndDays() {
        let workout = ImportedCardioWorkout(
            id: UUID(),
            activity: .other,
            start: date(23, day: 15),
            end: date(1),
            duration: 7200,
            distanceMeters: nil,
            activeKilocalories: nil,
            averageHeartRate: nil,
            sourceName: "Watch"
        )
        let read = ExternalWorkoutRead([workout], at: date(7), calendar: stockholm)
        XCTAssertEqual(read.days, [stockholm.startOfDay(for: date(12, day: 15)), stockholm.startOfDay(for: date(12))])
    }

    // MARK: - Never after a day let go on purpose

    func test_trigger_afterPlannedRestDay_isNone() {
        var yesterday = shortProtein
        yesterday.plannedRest = true
        XCTAssertNil(trigger(yesterday, at: date(8)))
    }

    func test_trigger_afterHabitLetGoWithNotToday_isNone() {
        var yesterday = skippedSession
        yesterday.habitLetGo = true
        XCTAssertNil(trigger(yesterday, at: date(8)))
    }

    // MARK: - Morning only, once a day

    func test_trigger_midDay_isNone() {
        XCTAssertNil(trigger(skippedSession, at: date(12)))
        XCTAssertNil(trigger(skippedSession, at: date(15)))
    }

    func test_trigger_beforeFive_isNone() {
        XCTAssertNil(trigger(skippedSession, at: date(4)))
    }

    func test_trigger_dismissedThisMorning_staysAwayTheRestOfTheDay() {
        let dismissed = DayKey.dashed(date(8), calendar: stockholm)
        XCTAssertNil(trigger(skippedSession, at: date(9), dismissedDay: dismissed))
    }

    func test_trigger_dismissedYesterday_showsAgainToday() {
        let dismissed = DayKey.dashed(date(8, day: 15), calendar: stockholm)
        XCTAssertEqual(trigger(skippedSession, at: date(8), dismissedDay: dismissed), .workout)
    }

    // MARK: - Copy

    func test_messages_neverUseBlameWords() {
        let messages = [
            SelfCompassionEngine.message(for: .workout),
            SelfCompassionEngine.message(for: .protein),
            SelfCompassionEngine.shortSleepMessage(isRestDay: false),
            SelfCompassionEngine.shortSleepMessage(isRestDay: true),
        ]
        for message in messages {
            let text = (message.title + " " + (message.body ?? "")).lowercased()
            for word in ["missed", "failed", "streak", "!"] {
                XCTAssertFalse(text.contains(word), "\(word) in \(text)")
            }
        }
    }

    func test_workoutMessage_namesItThenCommonHumanityThenNextStep() {
        let message = SelfCompassionEngine.message(for: .workout)
        XCTAssertEqual(message.kind, .selfCompassion)
        XCTAssertEqual(message.action, .dismissForToday)
        XCTAssertTrue(message.body?.contains("Smallest next step") ?? false)
    }

    // MARK: - Through the coaching cascade

    private func coaching(
        recovery: Int? = 60,
        sleep: Double? = 7.5,
        hour: Int = 8,
        selfCompassion: SelfCompassionEngine.Trigger? = .workout
    ) -> CoachingMessageEngine.Context {
        CoachingMessageEngine.Context(
            hasProtocols: false,
            healthConnected: true,
            recoveryScore: recovery,
            sleepHours: sleep,
            hourOfDay: hour,
            memberDays: 60,
            selfCompassion: selfCompassion
        )
    }

    func test_cascade_selfCompassion_outranksStrongRecovery() {
        XCTAssertEqual(CoachingMessageEngine.pick(context: coaching(recovery: 90)).kind, .selfCompassion)
    }

    func test_cascade_weakRecovery_outranksSelfCompassion() {
        XCTAssertEqual(CoachingMessageEngine.pick(context: coaching(recovery: 30)).kind, .weakRecovery)
    }

    func test_cascade_shortSleepMorning_isSleepMoodLineAheadOfSelfCompassion() {
        XCTAssertEqual(CoachingMessageEngine.pick(context: coaching(sleep: 5.2)).kind, .sleepMood)
    }

    func test_cascade_shortSleepAfternoon_keepsShortSleepLine() {
        XCTAssertEqual(CoachingMessageEngine.pick(context: coaching(sleep: 5.2, hour: 15, selfCompassion: nil)).kind, .shortSleep)
    }

    func test_primaryReason_selfCompassion_outranksHabitsButNotSafety() {
        let kind = PrimaryReasonEngine.pick(context: .init(coaching: coaching(), habitsDueCount: 3)).message.kind
        XCTAssertEqual(kind, .selfCompassion)
        let safety = PrimaryReasonEngine.pick(context: .init(coaching: coaching(sleep: 5.0), habitsDueCount: 3))
        XCTAssertEqual(safety.message.kind, .sleepMood)
        XCTAssertEqual(safety.priority, .critical)
    }

    func test_onDeviceSummary_kindLines_areNeverRephrased() {
        let context = coaching()
        XCTAssertNil(OnDeviceSummaryEngine.coaching(SelfCompassionEngine.message(for: .workout), context: context))
        XCTAssertNil(OnDeviceSummaryEngine.coaching(SelfCompassionEngine.shortSleepMessage(isRestDay: false), context: context))
    }
}
