import XCTest
@testable import Peptide

/// Why the next routine fits today: the big muscle it trains that is
/// furthest under this week's target, else the rotation's turn. And the
/// line on tomorrow once today's training is done or on a rest day.
final class TrainingWhyEngineTests: XCTestCase {
    private typealias Target = SessionBuilderEngine.Target

    private func state(fraction: Double, weeklySets: Double = 0) -> SessionBuilderEngine.State {
        SessionBuilderEngine.State(recovery: .init(fraction: fraction, lastTrained: nil), weeklySets: weeklySets)
    }

    /// Every muscle recovered with this week's target met, so only the
    /// overrides decide.
    private func states(_ overrides: [Target: SessionBuilderEngine.State]) -> [Target: SessionBuilderEngine.State] {
        var all = Dictionary(uniqueKeysWithValues: Target.allCases.map { ($0, state(fraction: 1, weeklySets: 12)) })
        all.merge(overrides) { _, new in new }
        return all
    }

    private let push: Set<Target> = [.chest, .shoulders, .triceps]

    func test_routineFit_trainedMuscleBehind_namesTheGap() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: false,
            states: states([.chest: state(fraction: 1, weeklySets: 4)]),
            experience: .beginner,
            hasHistory: true
        )
        // Beginner target starts at 10 sets: 6 left.
        XCTAssertEqual(fit, .behind(.chest, setsLeft: 6))
    }

    func test_routineFit_widestGapAmongTrainedMusclesWins() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: false,
            states: states([
                .chest: state(fraction: 1, weeklySets: 6),
                .shoulders: state(fraction: 1, weeklySets: 2),
                .quads: state(fraction: 1, weeklySets: 0),
            ]),
            experience: .beginner,
            hasHistory: true
        )
        XCTAssertEqual(fit, .behind(.shoulders, setsLeft: 8))
    }

    func test_routineFit_smallGap_fallsBackToTheRotation() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: false,
            states: states([.chest: state(fraction: 1, weeklySets: 8)]),
            experience: .beginner,
            hasHistory: true
        )
        XCTAssertEqual(fit, .rotation)
    }

    func test_routineFit_restingMuscle_isNotNamed() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: true,
            states: states([.chest: state(fraction: 0.4, weeklySets: 0)]),
            experience: .beginner,
            hasHistory: true
        )
        XCTAssertEqual(fit, .planned)
    }

    func test_routineFit_smallMuscleGap_isNotNamed() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: false,
            states: states([.triceps: state(fraction: 1, weeklySets: 0)]),
            experience: .beginner,
            hasHistory: true
        )
        XCTAssertEqual(fit, .rotation)
    }

    func test_routineFit_noHistory_explainsTheRotation() {
        let fit = TrainingWhyEngine.routineFit(
            trains: push,
            isPlanned: false,
            states: states([.chest: state(fraction: 1, weeklySets: 0)]),
            experience: .beginner,
            hasHistory: false
        )
        XCTAssertEqual(fit, .rotation)
    }

    func test_routineFit_deloadOrCut_doesNotChaseSets() {
        let behind = states([.chest: state(fraction: 1, weeklySets: 0)])
        XCTAssertEqual(
            TrainingWhyEngine.routineFit(trains: push, isPlanned: false, states: behind, experience: .beginner, hasHistory: true, isDeload: true),
            .rotation
        )
        XCTAssertEqual(
            TrainingWhyEngine.routineFit(trains: push, isPlanned: true, states: behind, experience: .beginner, hasHistory: true, inCut: true),
            .planned
        )
    }

    // MARK: - Tomorrow

    private func tomorrow(
        todayDone: Bool = true,
        todayIsTrainingDay: Bool = true,
        tomorrowIsTrainingDay: Bool = true,
        routine: String? = nil,
        states overrides: [Target: SessionBuilderEngine.State] = [.quads: SessionBuilderEngine.State(recovery: .init(fraction: 1, lastTrained: nil), weeklySets: 2)],
        hasHistory: Bool = true,
        isDeload: Bool = false,
        plansDay: Bool = true
    ) -> TrainingWhyEngine.Tomorrow? {
        TrainingWhyEngine.tomorrow(
            todayDone: todayDone,
            todayIsTrainingDay: todayIsTrainingDay,
            tomorrowIsTrainingDay: tomorrowIsTrainingDay,
            routine: routine,
            states: states(overrides),
            experience: .beginner,
            hasHistory: hasHistory,
            isDeload: isDeload,
            plansDay: plansDay
        )
    }

    func test_tomorrow_afterTrainingToday_namesTheProjectedPlan() {
        XCTAssertEqual(tomorrow(), .plan(.lift(.quads, setsLeft: 8)))
    }

    func test_tomorrow_onARestDay_namesTheProjectedPlan() {
        XCTAssertEqual(tomorrow(todayDone: false, todayIsTrainingDay: false), .plan(.lift(.quads, setsLeft: 8)))
    }

    func test_tomorrow_beforeTodaysTraining_staysQuiet() {
        XCTAssertNil(tomorrow(todayDone: false))
    }

    func test_tomorrow_plannedRoutine_comesFirst() {
        XCTAssertEqual(tomorrow(routine: "Legs"), .routine("Legs"))
    }

    func test_tomorrow_everyBigMuscleStillResting_isEasyCardio() {
        let resting = Dictionary(uniqueKeysWithValues: DayPlanEngine.leadTargets.map {
            ($0, SessionBuilderEngine.State(recovery: .init(fraction: 0.3, lastTrained: nil), weeklySets: 0))
        })
        XCTAssertEqual(tomorrow(states: resting), .plan(.easyCardio(minutes: DayPlanEngine.easyCardioMinutes)))
    }

    func test_tomorrow_restDayTomorrow_staysQuiet() {
        XCTAssertNil(tomorrow(tomorrowIsTrainingDay: false, routine: "Legs"))
    }

    func test_tomorrow_noHistoryOrDeload_staysQuiet() {
        XCTAssertNil(tomorrow(hasHistory: false))
        XCTAssertNil(tomorrow(routine: "Legs", isDeload: true))
    }

    func test_tomorrow_planningOff_keepsOnlyARoutine() {
        XCTAssertNil(tomorrow(plansDay: false))
        XCTAssertEqual(tomorrow(routine: "Legs", plansDay: false), .routine("Legs"))
    }

    // MARK: - Welcome back

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 2025-10-10 12:00 UTC.
    private let noon = Date(timeIntervalSince1970: 1_760_097_600)

    private func daysAgo(_ days: Int) -> Date {
        noon.addingTimeInterval(Double(-days) * 86_400)
    }

    private func welcome(_ workoutDays: [Date], autoProgression: Bool = true, reason: TrainingWhyEngine.Reason = .lighter(.shortSleep)) -> Int? {
        TrainingWhyEngine.welcomeBack(workoutDays: workoutDays, autoProgression: autoProgression, reason: reason, now: noon, calendar: utc)?.daysOff
    }

    func test_afterSickPause_welcomeLineIsForIllness() {
        let pause = PauseEngine.start(.sick, days: 5, now: daysAgo(6), previous: nil, calendar: utc)
        let ramp = TrainingWhyEngine.welcomeBack(
            workoutDays: [daysAgo(8)], pause: pause, autoProgression: true, reason: .lighter(.shortSleep), now: noon, calendar: utc
        )
        XCTAssertEqual(ramp?.afterIllness, true)
    }

    func test_liftRoutineOrLighterDay_offersShortVersionAndNotToday() {
        for reason: TrainingWhyEngine.Reason in [.plan(.lift(.chest, setsLeft: 4)), .routine(name: "Push A", fit: .planned), .lighter(.shortSleep)] {
            XCTAssertTrue(TrainingWhyEngine.offersShortVersion(reason))
            XCTAssertTrue(TrainingWhyEngine.offersNotToday(reason))
        }
    }

    func test_easyCardio_offersNotTodayButNoShortVersion() {
        XCTAssertFalse(TrainingWhyEngine.offersShortVersion(.plan(.easyCardio(minutes: 30))))
        XCTAssertTrue(TrainingWhyEngine.offersNotToday(.plan(.easyCardio(minutes: 30))))
    }

    func test_restOrWalkDay_offersNeither() {
        for reason: TrainingWhyEngine.Reason in [.plan(.afterDive), .lighter(.illnessRest([.restingHeartRate]))] {
            XCTAssertFalse(TrainingWhyEngine.offersShortVersion(reason))
            XCTAssertFalse(TrainingWhyEngine.offersNotToday(reason))
        }
    }

    func test_rampActive_whyShowsWelcomeBack() {
        XCTAssertEqual(welcome([daysAgo(30), daysAgo(18)]), 18)
    }

    func test_firstWeekBack_keepsTheBreakLength() {
        XCTAssertEqual(welcome([daysAgo(25), daysAgo(3), daysAgo(1)]), 22)
    }

    func test_noGap_noWelcomeLine() {
        XCTAssertNil(welcome([daysAgo(6), daysAgo(3), daysAgo(1)]))
    }

    func test_progressionOff_noWelcomeLine() {
        XCTAssertNil(welcome([daysAgo(18)], autoProgression: false))
    }

    func test_restOrWalkDay_noWelcomeLine() {
        XCTAssertNil(welcome([daysAgo(18)], reason: .lighter(.illnessRest([.restingHeartRate, .wristTemperature]))))
    }

    func test_easyCardio_noWelcomeLine() {
        XCTAssertNil(welcome([daysAgo(18)], reason: .plan(.easyCardio(minutes: 30))))
        XCTAssertNil(welcome([daysAgo(18)], reason: .plan(.easyRun(km: 5, paceSecondsPerKm: 360, unit: .metric))))
    }

    func test_liftOrRoutine_showsWelcomeLine() {
        XCTAssertEqual(welcome([daysAgo(30), daysAgo(18)], reason: .plan(.lift(.chest, setsLeft: 4))), 18)
        XCTAssertEqual(welcome([daysAgo(30), daysAgo(18)], reason: .routine(name: "Push A", fit: .planned)), 18)
    }
}
