import Foundation

/// Today's plan on a training day with no routine to start: the big muscle
/// to build the session around, or easy cardio when every big muscle still
/// needs rest. It scores muscles the way the session builder's "Pick for
/// me" does (recovery and the gap to the weekly set target), so the Now
/// card and the builder agree. A routine the user planned or rotates
/// through always comes first; this only fills the empty day. Pure, so
/// every case is pinned by a test.
enum DayPlanEngine {
    enum Plan: Codable, Equatable, Sendable {
        /// `setsLeft` is the hard sets still under this week's target,
        /// 0 once it's met. `inCut` is a steep deficit: the copy then
        /// talks about keeping muscle, not catching up on sets.
        case lift(SessionBuilderEngine.Target, setsLeft: Int, inCut: Bool = false)
        case easyCardio(minutes: Int)
        /// Easy cardio for a runner: their usual distance at a slower,
        /// conversational pace, from `RunPlanEngine`. `unit` is the
        /// user's distance unit, for the title.
        case easyRun(km: Double, paceSecondsPerKm: Int, unit: MeasurementUnit)
    }

    typealias Target = SessionBuilderEngine.Target

    /// The muscles a whole session is built around. Small ones (calves,
    /// forearms, abs) ride along as companions instead of leading a day.
    static let leadTargets: [Target] = [.chest, .back, .shoulders, .quads, .hamstrings, .glutes]

    /// Easy, conversational cardio: builds fitness without slowing the
    /// muscles' recovery.
    static let easyCardioMinutes = 30

    /// Nil with no training history: there's nothing to tell recovery
    /// or the weekly gap from yet, and "Plan today's workout" stays.
    /// Nil in a deload week too: the session builder already makes that
    /// week's workouts light, and a plan chasing the weekly sets would
    /// pull the other way. With an easy run to suggest, the cardio day is
    /// that run. In a cut the lift is marked, so its Why says strength
    /// work keeps muscle and there's no need to chase extra sets.
    static func plan(
        states: [Target: SessionBuilderEngine.State],
        experience: Exercise.Level,
        hasHistory: Bool,
        easyRun: RunPlanEngine.Suggestion? = nil,
        unit: MeasurementUnit = .metric,
        isDeload: Bool = false,
        inCut: Bool = false
    ) -> Plan? {
        guard hasHistory, !isDeload else { return nil }
        guard let focus = SessionBuilderEngine.smartFocus(states: states, experience: experience, among: leadTargets) else {
            guard let run = easyRun else { return .easyCardio(minutes: easyCardioMinutes) }
            return .easyRun(km: run.km, paceSecondsPerKm: run.paceSecondsPerKm, unit: unit)
        }
        let done = states[focus]?.weeklySets ?? 0
        let left = MuscleVolumeTargets.remainingSets(done: done, experience: experience)
        // Up, as the builder counts done sets down: 5.4 left reads 6.
        return .lift(focus, setsLeft: Int(left.rounded(.up)), inCut: inCut)
    }
}
