import Foundation

/// One calisthenics skill as a ladder of exercises, easiest first. Each
/// step names the bundled exercise and the target that unlocks the next
/// step: every working set at `target` reps or seconds, `sets` sets, in
/// two sessions in a row (`SkillLadderEngine`). Targets follow the
/// r/bodyweightfitness Recommended Routine and Overcoming Gravity: 3×8 for
/// reps, 3×15 s for lever holds, 3×30 s for support and core holds;
/// negatives and one-sided work stop at 5, pike-type work at 10.
struct CalisthenicsLadder: Identifiable, Hashable, Sendable {
    enum ID: String, CaseIterable, Codable, Sendable {
        case pull, row, dip, push, pistol, nordic, hollow, handstand, lSit, frontLever
    }

    enum Metric: String, Codable, Sendable {
        case reps, seconds
    }

    struct Step: Hashable, Sendable {
        let exerciseID: String
        let metric: Metric
        let sets: Int
        let target: Int
        /// The last step of a pull or dip ladder: the same movement with a
        /// belt or vest, progressed by load (`ProgressionEngine`), so it
        /// never unlocks a next step.
        var addsLoad = false

        init(_ exerciseID: String, _ metric: Metric = .reps, sets: Int = 3, target: Int = 8, addsLoad: Bool = false) {
            self.exerciseID = exerciseID
            self.metric = metric
            self.sets = sets
            self.target = target
            self.addsLoad = addsLoad
        }
    }

    let id: ID
    /// Straight-arm work (levers, planche): tendons adapt slower than the
    /// muscles that hold the position, so these climb at most one step
    /// every two weeks and share a weekly hold budget.
    let straightArm: Bool
    let steps: [Step]

    var title: String {
        switch id {
        case .pull: String(localized: "Pull-up")
        case .row: String(localized: "Row")
        case .dip: String(localized: "Dip")
        case .push: String(localized: "Push-up")
        case .pistol: String(localized: "Pistol squat")
        case .nordic: String(localized: "Nordic curl")
        case .hollow: String(localized: "Hollow body")
        case .handstand: String(localized: "Handstand")
        case .lSit: String(localized: "L-sit")
        case .frontLever: String(localized: "Front lever")
        }
    }

    /// The step a logged exercise belongs to. A loaded set of a movement
    /// that also has a bodyweight step is the loaded step.
    func stepIndex(of exerciseID: String, loaded: Bool = false) -> Int? {
        let matches = steps.indices.filter { steps[$0].exerciseID == exerciseID }
        return matches.first { steps[$0].addsLoad == loaded } ?? matches.first
    }
}

extension CalisthenicsLadder {
    static let all: [CalisthenicsLadder] = [
        CalisthenicsLadder(id: .pull, straightArm: false, steps: [
            Step("Negative_Pull-Up", target: 5),
            Step("Pullups"),
            Step("Chest-To-Bar_Pull-Up", target: 5),
            Step("Weighted_Pull_Ups", addsLoad: true),
        ]),
        CalisthenicsLadder(id: .row, straightArm: false, steps: [
            Step("Incline_Inverted_Row", target: 10),
            Step("Inverted_Row", target: 10),
            Step("Feet-Elevated_Inverted_Row", target: 10),
            Step("Archer_Inverted_Row", target: 5),
            Step("Tuck_Front_Lever_Row", target: 5),
        ]),
        CalisthenicsLadder(id: .dip, straightArm: false, steps: [
            Step("Dip_Support_Hold", .seconds, target: 30),
            Step("Negative_Dip", target: 5),
            Step("Parallel_Bar_Dip"),
            Step("Parallel_Bar_Dip", addsLoad: true),
        ]),
        CalisthenicsLadder(id: .push, straightArm: false, steps: [
            Step("Incline_Push-Up", target: 10),
            Step("Pushups"),
            Step("Diamond_Push-Up"),
            Step("Archer_Push-Up", target: 5),
            Step("Pseudo_Planche_Push-Up"),
        ]),
        CalisthenicsLadder(id: .pistol, straightArm: false, steps: [
            Step("Assisted_Pistol_Squat"),
            Step("Partial_Pistol_Squat", target: 5),
            Step("Pistol_Squat", target: 5),
        ]),
        CalisthenicsLadder(id: .nordic, straightArm: false, steps: [
            Step("Nordic_Curl_Negative", target: 5),
            Step("Nordic_Curl", target: 5),
        ]),
        CalisthenicsLadder(id: .hollow, straightArm: false, steps: [
            Step("Tuck_Hollow_Hold", .seconds, target: 30),
            Step("Hollow_Body_Hold", .seconds, target: 30),
        ]),
        CalisthenicsLadder(id: .handstand, straightArm: false, steps: [
            Step("Chest-To-Wall_Handstand", .seconds, target: 30),
            Step("Freestanding_Handstand", .seconds, target: 30),
        ]),
        CalisthenicsLadder(id: .lSit, straightArm: false, steps: [
            Step("Tuck_L-Sit", .seconds, target: 30),
            Step("One-Leg_L-Sit", .seconds, target: 30),
            Step("L-Sit", .seconds, target: 30),
            Step("Straddle_L-Sit", .seconds, target: 30),
        ]),
        CalisthenicsLadder(id: .frontLever, straightArm: true, steps: [
            Step("Tuck_Front_Lever", .seconds, target: 15),
            Step("Advanced_Tuck_Front_Lever", .seconds, target: 15),
            Step("One-Leg_Front_Lever", .seconds, target: 15),
            Step("Straddle_Front_Lever", .seconds, target: 15),
            Step("Front_Lever", .seconds, target: 15),
        ]),
    ]

    /// The skills a user picks as goals. The strength ladders always come.
    static let skillGoals: [ID] = [.handstand, .lSit, .frontLever]

    static func ladder(_ id: ID) -> CalisthenicsLadder {
        all.first { $0.id == id } ?? all[0]
    }
}
