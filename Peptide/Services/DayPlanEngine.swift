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
        /// A dive ended today: rest or an easy walk, no heavy lifting
        /// until tomorrow, and the dive is the day's cardio. Set by
        /// `NowInputEngine.plan`, never by `plan(states:)`.
        case afterDive
        /// A calisthenics-only user's session, named by the Train card's
        /// headline step. Stored plans from before it decode unchanged.
        case calisthenics(Skill)
    }

    /// The headline ladder's step and what today's session asks of it.
    struct Skill: Codable, Equatable, Sendable {
        let ladder: CalisthenicsLadder.ID
        /// The step's exercise name, read when the plan is made: the
        /// plan's titles are also written off the main actor.
        let stepName: String
        let prescription: SkillLadderEngine.Prescription
    }

    typealias Target = SessionBuilderEngine.Target

    /// The muscles a whole session is built around. Small ones (calves,
    /// forearms, abs) ride along as companions instead of leading a day.
    static let leadTargets: [Target] = [.chest, .back, .shoulders, .quads, .hamstrings, .glutes]

    /// Easy, conversational cardio: builds fitness without slowing the
    /// muscles' recovery.
    static let easyCardioMinutes = 30

    /// The muscles that make a leg day.
    static let legTargets: Set<Target> = [.quads, .hamstrings, .glutes]

    /// Whether tomorrow's likely training loads the legs: the routine's
    /// main muscles when there is one, else the day plan's lift. Today's
    /// easy run then stays short (`RunPlanEngine.beforeLegDay`).
    static func trainsLegs(routineTargets: Set<Target>?, plan: Plan?) -> Bool {
        if let routineTargets { return !routineTargets.isDisjoint(with: legTargets) }
        guard case .lift(let target, _, _)? = plan else { return false }
        return legTargets.contains(target)
    }

    /// The step to plan around when the user trains calisthenics only.
    /// Nil with calisthenics off, or alongside the gym, which keeps the
    /// lift plan. `name` reads a step's exercise name.
    static func calisthenics(
        _ preferences: CalisthenicsPreferences?,
        history: [WorkoutSession],
        now: Date,
        calendar: Calendar,
        name: (String) -> String
    ) -> Skill? {
        guard let preferences, preferences.enabled, !preferences.withGym else { return nil }
        let logs = CalisthenicsSessionEngine.logs(from: history)
        let statuses = CalisthenicsSessionEngine.statuses(preferences, logs: logs, now: now, calendar: calendar)
        // The session's opening step, so the row never names a skill the
        // session leaves out today (paused for pain, or a lever trained
        // yesterday). The headline when the session has none of them.
        let session = CalisthenicsSessionEngine.routine(
            statuses: statuses, logs: logs, lighterDay: false, deload: false, now: now, calendar: calendar)
        let opening = session.exercises.sorted { $0.index < $1.index }.first.flatMap { slot in
            statuses.first { $0.step.exerciseID == slot.exerciseID }
        }
        return (opening ?? CalisthenicsSessionEngine.headline(statuses, preferences: preferences)).map { lead in
            Skill(ladder: lead.ladder, stepName: name(lead.step.exerciseID), prescription: lead.prescription)
        }
    }

    /// Nil with no training history: there's nothing to tell recovery
    /// or the weekly gap from yet, and "Plan today's workout" stays,
    /// unless a calisthenics `skill` is given: its ladders already know
    /// where to start. A calisthenics day takes the lift's place; when
    /// every big muscle needs rest it's still the cardio day.
    /// Nil in a deload week too: the session builder already makes that
    /// week's workouts light, and a plan chasing the weekly sets would
    /// pull the other way. With an easy run to suggest, the cardio day is
    /// that run. In a cut the lift is marked, so its Why says strength
    /// work keeps muscle and there's no need to chase extra sets.
    ///
    /// A day with a lift to do is a lift day: no run is planned before it,
    /// as endurance work first blunts the lift (Huiberts et al. 2024,
    /// Sports Med). A run already in Health today leaves the lift in place
    /// (`NowInputEngine.plan`).
    static func plan(
        states: [Target: SessionBuilderEngine.State],
        experience: Exercise.Level,
        hasHistory: Bool,
        easyRun: RunPlanEngine.Suggestion? = nil,
        unit: MeasurementUnit = .metric,
        isDeload: Bool = false,
        inCut: Bool = false,
        skill: Skill? = nil
    ) -> Plan? {
        guard !isDeload else { return nil }
        guard hasHistory else { return skill.map(Plan.calisthenics) }
        guard let focus = SessionBuilderEngine.smartFocus(states: states, experience: experience, among: leadTargets) else {
            guard let run = easyRun else { return .easyCardio(minutes: easyCardioMinutes) }
            return .easyRun(km: run.km, paceSecondsPerKm: run.paceSecondsPerKm, unit: unit)
        }
        if let skill { return .calisthenics(skill) }
        let done = states[focus]?.weeklySets ?? 0
        let left = MuscleVolumeTargets.remainingSets(done: done, experience: experience)
        // Up, as the builder counts done sets down: 5.4 left reads 6.
        return .lift(focus, setsLeft: Int(left.rounded(.up)), inCut: inCut)
    }
}
