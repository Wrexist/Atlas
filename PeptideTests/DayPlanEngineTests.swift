import XCTest
@testable import Peptide

/// Today's plan: the big muscle the session builder would pick, or easy
/// cardio once every big muscle should rest.
final class DayPlanEngineTests: XCTestCase {
    private typealias Target = SessionBuilderEngine.Target

    private func state(fraction: Double, weeklySets: Double = 0) -> SessionBuilderEngine.State {
        SessionBuilderEngine.State(recovery: .init(fraction: fraction, lastTrained: nil), weeklySets: weeklySets)
    }

    /// Every muscle fully recovered and with this week's target met, so
    /// only the overrides decide.
    private func states(_ overrides: [Target: SessionBuilderEngine.State]) -> [Target: SessionBuilderEngine.State] {
        var all = Dictionary(uniqueKeysWithValues: Target.allCases.map { ($0, state(fraction: 1, weeklySets: 12)) })
        all.merge(overrides) { _, new in new }
        return all
    }

    func test_plan_noHistory_leavesThePlanToTheUser() {
        XCTAssertNil(DayPlanEngine.plan(states: states([:]), experience: .beginner, hasHistory: false))
    }

    func test_plan_picksTheRecoveredMuscleFurthestFromItsTarget() {
        let plan = DayPlanEngine.plan(
            states: states([.quads: state(fraction: 1, weeklySets: 4)]),
            experience: .beginner,
            hasHistory: true
        )
        // Beginner target starts at 10 sets: 6 left.
        XCTAssertEqual(plan, .lift(.quads, setsLeft: 6))
    }

    func test_plan_smallMuscleNeverLeadsTheDay() {
        let plan = DayPlanEngine.plan(
            states: states([.calves: state(fraction: 1, weeklySets: 0), .chest: state(fraction: 1, weeklySets: 8)]),
            experience: .beginner,
            hasHistory: true
        )
        XCTAssertEqual(plan, .lift(.chest, setsLeft: 2))
    }

    func test_plan_restingMuscleIsSkippedEvenWhenFurthestBehind() {
        let plan = DayPlanEngine.plan(
            states: states([
                .back: state(fraction: 0.4, weeklySets: 0),
                .shoulders: state(fraction: 1, weeklySets: 9),
            ]),
            experience: .beginner,
            hasHistory: true
        )
        XCTAssertEqual(plan, .lift(.shoulders, setsLeft: 1))
    }

    func test_plan_everyBigMuscleResting_suggestsEasyCardio() {
        let resting = Dictionary(uniqueKeysWithValues: DayPlanEngine.leadTargets.map { ($0, state(fraction: 0.3)) })
        let plan = DayPlanEngine.plan(states: states(resting), experience: .intermediate, hasHistory: true)
        XCTAssertEqual(plan, .easyCardio(minutes: DayPlanEngine.easyCardioMinutes))
    }

    func test_plan_everyBigMuscleResting_withRunsToRead_suggestsTheEasyRun() {
        let resting = Dictionary(uniqueKeysWithValues: DayPlanEngine.leadTargets.map { ($0, state(fraction: 0.3)) })
        let run = RunPlanEngine.Suggestion(km: 7, paceSecondsPerKm: 360, recent: [])
        let plan = DayPlanEngine.plan(states: states(resting), experience: .intermediate, hasHistory: true, easyRun: run, unit: .imperial)
        XCTAssertEqual(plan, .easyRun(km: 7, paceSecondsPerKm: 360, unit: .imperial))
    }

    func test_plan_recoveredMuscle_beatsTheEasyRun() {
        let run = RunPlanEngine.Suggestion(km: 7, paceSecondsPerKm: 360, recent: [])
        let plan = DayPlanEngine.plan(
            states: states([.quads: state(fraction: 1, weeklySets: 4)]),
            experience: .beginner,
            hasHistory: true,
            easyRun: run
        )
        XCTAssertEqual(plan, .lift(.quads, setsLeft: 6))
    }

    func test_sameDay_liftOrderedBeforeRun() {
        let run = RunPlanEngine.Suggestion(km: 7, paceSecondsPerKm: 360, recent: [])
        let plan = DayPlanEngine.plan(
            states: states([.chest: state(fraction: 1, weeklySets: 4)]),
            experience: .beginner,
            hasHistory: true,
            easyRun: run
        )
        XCTAssertEqual(plan, .lift(.chest, setsLeft: 6), "A day with a lift to do never puts the run first")
        XCTAssertEqual(NowInputEngine.plan(plan, cardioToday: true), plan, "A run already done leaves the lift")
    }

    func test_trainsLegs_routineWithLegLifts_isLegDay() {
        XCTAssertTrue(DayPlanEngine.trainsLegs(routineTargets: [.quads, .calves], plan: .lift(.chest, setsLeft: 4)))
        XCTAssertFalse(DayPlanEngine.trainsLegs(routineTargets: [.chest, .triceps], plan: .lift(.quads, setsLeft: 4)),
                       "The routine, when there is one, decides")
    }

    func test_trainsLegs_dayPlanLift_decidesWithoutRoutine() {
        XCTAssertTrue(DayPlanEngine.trainsLegs(routineTargets: nil, plan: .lift(.hamstrings, setsLeft: 4)))
        XCTAssertFalse(DayPlanEngine.trainsLegs(routineTargets: nil, plan: .lift(.back, setsLeft: 4)))
        XCTAssertFalse(DayPlanEngine.trainsLegs(routineTargets: nil, plan: .easyCardio(minutes: 30)))
        XCTAssertFalse(DayPlanEngine.trainsLegs(routineTargets: nil, plan: nil))
    }

    func test_plan_deloadWeek_leavesTheWorkoutToTheBuilder() {
        let plan = DayPlanEngine.plan(
            states: states([.quads: state(fraction: 1, weeklySets: 0)]),
            experience: .beginner,
            hasHistory: true,
            isDeload: true
        )
        XCTAssertNil(plan, "A light week shouldn't chase the weekly sets")
    }

    func test_plan_deloadWeek_offersNoCardioEither() {
        let resting = Dictionary(uniqueKeysWithValues: DayPlanEngine.leadTargets.map { ($0, state(fraction: 0.3)) })
        XCTAssertNil(DayPlanEngine.plan(states: states(resting), experience: .beginner, hasHistory: true, isDeload: true))
    }

    func test_plan_inCut_marksTheLift() {
        let plan = DayPlanEngine.plan(
            states: states([.quads: state(fraction: 1, weeklySets: 4)]),
            experience: .beginner,
            hasHistory: true,
            inCut: true
        )
        XCTAssertEqual(plan, .lift(.quads, setsLeft: 6, inCut: true))
    }

    func test_plan_inCut_stillPicksTheLiftOverTheEasyRun() {
        let recovering = Dictionary(uniqueKeysWithValues: DayPlanEngine.leadTargets.map { ($0, state(fraction: 0.3)) })
            .merging([.back: state(fraction: 0.75, weeklySets: 12)]) { _, new in new }
        let run = RunPlanEngine.Suggestion(km: 7, paceSecondsPerKm: 360, recent: [])
        let plan = DayPlanEngine.plan(
            states: states(recovering),
            experience: .beginner,
            hasHistory: true,
            easyRun: run,
            inCut: true
        )
        XCTAssertEqual(plan, .lift(.back, setsLeft: 0, inCut: true))
    }

    func test_plan_weeklyTargetMet_picksTheMostRestedWithNoSetsLeft() {
        var partlyRecovered = Dictionary(uniqueKeysWithValues: DayPlanEngine.leadTargets.map { ($0, state(fraction: 0.8, weeklySets: 12)) })
        partlyRecovered[.glutes] = state(fraction: 1, weeklySets: 14)
        let plan = DayPlanEngine.plan(states: states(partlyRecovered), experience: .beginner, hasHistory: true)
        XCTAssertEqual(plan, .lift(.glutes, setsLeft: 0))
    }

    func test_plan_fractionalSetsLeft_roundUpLikeTheBuilder() {
        let plan = DayPlanEngine.plan(
            states: states([.back: state(fraction: 1, weeklySets: 4.6)]),
            experience: .beginner,
            hasHistory: true
        )
        XCTAssertEqual(plan, .lift(.back, setsLeft: 6))
    }

    // MARK: - Calisthenics

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private let now = Date(timeIntervalSince1970: 1_765_000_000)

    private func skill(_ preferences: CalisthenicsPreferences?) -> DayPlanEngine.Skill? {
        DayPlanEngine.calisthenics(preferences, history: [], now: now, calendar: utc, name: { $0 })
    }

    private var frontLever: CalisthenicsPreferences {
        CalisthenicsPreferences(goals: [.frontLever])
    }

    func test_calisthenics_only_plansTheHeadlineStep() {
        let plan = DayPlanEngine.plan(
            states: states([.quads: state(fraction: 1, weeklySets: 4)]),
            experience: .beginner,
            hasHistory: true,
            skill: skill(frontLever)
        )
        let expected = DayPlanEngine.Skill(
            ladder: .frontLever,
            stepName: "Tuck_Front_Lever",
            prescription: SkillLadderEngine.Prescription(sets: 3, perSet: 15, metric: .seconds)
        )
        XCTAssertEqual(plan, .calisthenics(expected))
    }

    func test_calisthenics_withGym_keepsTheLift() {
        var withGym = frontLever
        withGym.withGym = true
        XCTAssertNil(skill(withGym))
        let plan = DayPlanEngine.plan(
            states: states([.quads: state(fraction: 1, weeklySets: 4)]),
            experience: .beginner,
            hasHistory: true,
            skill: skill(withGym)
        )
        XCTAssertEqual(plan, .lift(.quads, setsLeft: 6))
    }

    func test_calisthenics_disabled_keepsTheLift() {
        var off = frontLever
        off.enabled = false
        XCTAssertNil(skill(off))
        XCTAssertNil(skill(nil))
    }

    func test_calisthenics_deloadWeek_leavesTheDayUnplanned() {
        let plan = DayPlanEngine.plan(
            states: states([.quads: state(fraction: 1, weeklySets: 0)]),
            experience: .beginner,
            hasHistory: true,
            isDeload: true,
            skill: skill(frontLever)
        )
        XCTAssertNil(plan)
    }

    func test_calisthenics_everyBigMuscleResting_staysTheCardioDay() {
        let resting = Dictionary(uniqueKeysWithValues: DayPlanEngine.leadTargets.map { ($0, state(fraction: 0.3)) })
        let plan = DayPlanEngine.plan(states: states(resting), experience: .intermediate, hasHistory: true, skill: skill(frontLever))
        XCTAssertEqual(plan, .easyCardio(minutes: DayPlanEngine.easyCardioMinutes))
    }

    func test_calisthenics_noHistory_stillPlansTheStartStep() {
        let plan = DayPlanEngine.plan(states: states([:]), experience: .beginner, hasHistory: false, skill: skill(frontLever))
        guard case .calisthenics(let planned)? = plan else { return XCTFail("Expected a calisthenics plan, got \(String(describing: plan))") }
        XCTAssertEqual(planned.ladder, .frontLever)
    }

    func test_storedPlanFromBeforeCalisthenics_stillDecodes() throws {
        let lift = Data(#"{"lift":{"_0":"chest","setsLeft":6,"inCut":false}}"#.utf8)
        let cardio = Data(#"{"easyCardio":{"minutes":30}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(DayPlanEngine.Plan.self, from: lift), .lift(.chest, setsLeft: 6))
        XCTAssertEqual(try JSONDecoder().decode(DayPlanEngine.Plan.self, from: cardio), .easyCardio(minutes: 30))
    }

    func test_calisthenicsPlan_roundTrips() throws {
        let plan = DayPlanEngine.Plan.calisthenics(try XCTUnwrap(skill(frontLever)))
        let decoded = try JSONDecoder().decode(DayPlanEngine.Plan.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(decoded, plan)
    }
}
