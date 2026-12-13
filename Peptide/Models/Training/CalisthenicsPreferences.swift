import Foundation

/// The user's calisthenics setup from the intro. Lives on
/// `TrainingPreferences` as an optional field, so profiles saved before it
/// decode unchanged. The step on each ladder isn't stored here: history
/// decides it (`SkillLadderEngine`); `startSteps` only places a ladder
/// with no history yet.
struct CalisthenicsPreferences: Codable, Hashable, Sendable {
    /// Off keeps the goals and start steps, so turning it back on resumes.
    var enabled: Bool
    /// Skills picked as goals, from `CalisthenicsLadder.skillGoals`.
    var goals: [CalisthenicsLadder.ID]
    /// Self-reported step per ladder, by `CalisthenicsLadder.ID` raw value.
    /// A ladder left out starts at its default.
    var startSteps: [String: Int]
    /// The user keeps lifting legs in the gym: sessions leave out the leg
    /// ladders and train the upper body and skills.
    var withGym: Bool

    init(enabled: Bool = true, goals: [CalisthenicsLadder.ID] = [], startSteps: [String: Int] = [:], withGym: Bool = false) {
        self.enabled = enabled
        self.goals = goals
        self.startSteps = startSteps
        self.withGym = withGym
    }

    /// Where a ladder starts when the user answered "Not sure" and has no
    /// history: the step most trained lifters manage (a strict pull-up,
    /// a bar dip, a push-up); skills from their first step.
    static func defaultStartStep(_ ladder: CalisthenicsLadder.ID) -> Int {
        switch ladder {
        case .pull, .row, .push: 1
        case .dip: 2
        case .pistol, .nordic, .hollow, .handstand, .lSit, .frontLever: 0
        }
    }

    func startStep(_ ladder: CalisthenicsLadder.ID) -> Int {
        startSteps[ladder.rawValue] ?? Self.defaultStartStep(ladder)
    }

    /// The ladders a session trains: the strength ladders, the legs unless
    /// the gym has them, and the chosen skills.
    var ladders: [CalisthenicsLadder.ID] {
        var ids: [CalisthenicsLadder.ID] = [.pull, .dip, .row, .push]
        if !withGym { ids += [.pistol, .nordic] }
        ids.append(.hollow)
        return CalisthenicsLadder.skillGoals.filter { goals.contains($0) } + ids
    }
}
