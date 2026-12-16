import XCTest
@testable import Peptide

final class InjuryEngineTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
        return calendar
    }

    private func day(_ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func pause(_ reason: RoutinePause.Reason = .injured, area: RoutinePause.InjuryArea? = .hipKnee) -> RoutinePause {
        PauseEngine.start(reason, area: area, days: 3, now: day(10), previous: nil, calendar: calendar)
    }

    func test_start_keepsAreaOnlyForInjury() {
        XCTAssertEqual(pause().area, .hipKnee)
        XCTAssertNil(pause(.sick, area: .hipKnee).area)
    }

    func test_restingTargets_duringInjury_restsTheLegs() {
        let resting = InjuryEngine.restingTargets(pause(), now: day(11), calendar: calendar)
        XCTAssertEqual(resting, [.quads, .hamstrings, .glutes, .adductors])
    }

    func test_restingTargets_weekAfterReturn_stillRests() {
        // Back on the 13th; the area rests through the 19th.
        XCTAssertFalse(InjuryEngine.restingTargets(pause(), now: day(19, hour: 23), calendar: calendar).isEmpty)
    }

    func test_restingTargets_pastCarryOver_isEmpty() {
        XCTAssertTrue(InjuryEngine.restingTargets(pause(), now: day(20, hour: 0), calendar: calendar).isEmpty)
    }

    func test_restingTargets_sickPause_isEmpty() {
        XCTAssertTrue(InjuryEngine.restingTargets(pause(.sick), now: day(11), calendar: calendar).isEmpty)
    }

    func test_trainsAround_onlyWithAnArea() {
        XCTAssertTrue(InjuryEngine.trainsAround(pause()))
        XCTAssertFalse(InjuryEngine.trainsAround(pause(area: nil)))
        XCTAssertFalse(InjuryEngine.trainsAround(pause(.sick)))
    }

    func test_applying_zeroesEveryHeadOfTheArea() {
        let recovered = InjuryEngine.applying([.calves], to: [:])
        let calfHeads = AnatomicalMuscle.allCases.filter { SessionBuilderEngine.Target($0) == .calves }
        XCTAssertFalse(calfHeads.isEmpty)
        XCTAssertTrue(calfHeads.allSatisfy { recovered[$0]?.fraction == 0 })
        XCTAssertNil(recovered[.biceps])
    }

    func test_applying_restingAreaIsNeverPickedAsFocus() {
        let recovery = InjuryEngine.applying(InjuryEngine.targets(of: .hipKnee), to: [:])
        let states = SessionBuilderEngine.states(recovery: recovery, weekly: [:])
        let focus = SessionBuilderEngine.smartFocus(states: states, experience: .intermediate, among: [.quads, .chest])
        XCTAssertEqual(focus, .chest)
    }

    func test_routineHitsInjury_overlapOnly() {
        XCTAssertTrue(InjuryEngine.routineHitsInjury(trains: [.quads, .chest], resting: [.quads]))
        XCTAssertFalse(InjuryEngine.routineHitsInjury(trains: [.chest], resting: [.quads]))
    }

    func test_returnRamp_afterInjuryWithoutArea_easesBack() {
        let ramp = ReturnRampEngine.afterIllness(pause: pause(area: nil), workoutDays: [], now: day(14), calendar: calendar)
        XCTAssertNotNil(ramp)
    }

    func test_returnRamp_afterInjuryTrainedAround_doesNotEaseEverything() {
        let ramp = ReturnRampEngine.afterIllness(pause: pause(), workoutDays: [], now: day(14), calendar: calendar)
        XCTAssertNil(ramp)
    }

    func test_decode_oldPauseWithoutArea_stillDecodes() throws {
        let old = #"{"reason":"sick","start":0,"resumeAt":86400,"dayKeys":["20261210"],"updatedAt":0}"#
        let decoded = try JSONDecoder().decode(RoutinePause.self, from: Data(old.utf8))
        XCTAssertNil(decoded.area)
    }
}
