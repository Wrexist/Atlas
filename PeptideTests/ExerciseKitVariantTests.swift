import XCTest
@testable import Peptide

/// The bar ↔ dumbbell twins behind the workout's kit toggle.
@MainActor
final class ExerciseKitVariantTests: XCTestCase {

    private typealias Engine = ExerciseKitVariantEngine
    private var byID: [String: Exercise] = [:]

    override func setUp() async throws {
        try await super.setUp()
        await ExerciseLibrary.shared.load()
        byID = Dictionary(ExerciseLibrary.shared.bundled.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func test_everyPair_isABarLiftAndADumbbellLiftInTheCatalog() throws {
        for pair in Engine.pairs {
            let bar = try XCTUnwrap(byID[pair.bar], "\(pair.bar) is not in the catalog")
            let dumbbell = try XCTUnwrap(byID[pair.dumbbell], "\(pair.dumbbell) is not in the catalog")
            XCTAssertNotNil(bar.equipmentKind.bar, "\(pair.bar) is not a bar lift")
            XCTAssertEqual(dumbbell.equipmentKind, .dumbbell, pair.dumbbell)
        }
    }

    func test_everyPair_worksTheSameMuscles() throws {
        for pair in Engine.pairs {
            let bar = try XCTUnwrap(byID[pair.bar])
            let dumbbell = try XCTUnwrap(byID[pair.dumbbell])
            let shared = Set(bar.primaryMuscles + bar.secondaryMuscles)
                .intersection(dumbbell.primaryMuscles + dumbbell.secondaryMuscles)
            XCTAssertFalse(shared.isEmpty, "\(pair.bar) and \(pair.dumbbell) share no muscle")
        }
    }

    func test_benchPress_switchesToDumbbellsAndBack() {
        let bench = "Barbell_Bench_Press_-_Medium_Grip"
        XCTAssertEqual(Engine.counterpart(of: bench), "Dumbbell_Bench_Press")
        XCTAssertEqual(Engine.counterpart(of: "Dumbbell_Bench_Press"), bench)
        XCTAssertTrue(Engine.isDumbbellSide("Dumbbell_Bench_Press"))
        XCTAssertFalse(Engine.isDumbbellSide(bench))
    }

    func test_gripVariant_goesBackToThePlainBarLift() {
        XCTAssertEqual(Engine.counterpart(of: "Wide-Grip_Barbell_Bench_Press"), "Dumbbell_Bench_Press")
        XCTAssertEqual(Engine.counterpart(of: "EZ-Bar_Curl"), "Dumbbell_Bicep_Curl")
        XCTAssertEqual(Engine.counterpart(of: "Dumbbell_Bicep_Curl"), "Barbell_Curl")
    }

    func test_liftWithoutATwin_hasNoCounterpart() {
        XCTAssertNil(Engine.counterpart(of: "Barbell_Deadlift"))
        XCTAssertNil(Engine.counterpart(of: "Hammer_Curls"))
        XCTAssertNil(Engine.counterpart(of: "not-an-exercise"))
    }

    func test_noLiftIsBothABarSideAndADumbbellSide() {
        let bars = Set(Engine.pairs.map(\.bar))
        let dumbbells = Set(Engine.pairs.map(\.dumbbell))
        XCTAssertTrue(bars.isDisjoint(with: dumbbells))
    }

    func test_kitSwitch_onABarLift_offersItsDumbbellTwin() throws {
        let kit = try XCTUnwrap(Engine.kitSwitch(for: "Standing_Military_Press", taken: [], lookup: { self.byID[$0] }))
        XCTAssertEqual(kit.target.id, "Standing_Dumbbell_Press")
        XCTAssertEqual(kit.bar, .barbell)
        XCTAssertFalse(kit.isOnDumbbells)
    }

    func test_kitSwitch_onADumbbellLift_offersTheBarAndLightsDumbbells() throws {
        let kit = try XCTUnwrap(Engine.kitSwitch(for: "Dumbbell_Bicep_Curl", taken: [], lookup: { self.byID[$0] }))
        XCTAssertEqual(kit.target.id, "Barbell_Curl")
        XCTAssertTrue(kit.isOnDumbbells)
    }

    func test_kitSwitch_whenTheTwinIsAlreadyPlanned_isNil() {
        XCTAssertNil(Engine.kitSwitch(for: "Standing_Military_Press", taken: ["Standing_Dumbbell_Press"], lookup: { self.byID[$0] }))
    }

    func test_kitSwitch_whenTheKitRulesOutTheTwin_isNil() {
        let dumbbellsOnly = EquipmentProfile(access: [.dumbbell])
        XCTAssertNil(Engine.kitSwitch(for: "Dumbbell_Bicep_Curl", taken: [], lookup: { self.byID[$0] },
                                      allows: dumbbellsOnly.allows))
    }

    func test_kitSwitch_forALiftWithoutATwin_isNil() {
        XCTAssertNil(Engine.kitSwitch(for: "Barbell_Deadlift", taken: [], lookup: { self.byID[$0] }))
    }
}
