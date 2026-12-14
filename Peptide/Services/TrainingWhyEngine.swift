import Foundation

/// The reason behind each training row on the Now card, for its "Why?"
/// sheet: the day plan's muscle or cardio, a lighter day's cause, or why
/// the next routine fits today. Once nothing is left today, the Now card
/// says what tomorrow likely holds. Pure, so every reason is pinned by a
/// test.
enum TrainingWhyEngine {
    typealias Target = SessionBuilderEngine.Target

    enum Reason: Equatable, Sendable {
        case plan(DayPlanEngine.Plan)
        case lighter(LighterDayEngine.Reason)
        case routine(name: String, fit: RoutineFit)
    }

    /// Tomorrow's likely training: the routine planned or next in the
    /// rotation, else the day plan.
    enum Tomorrow: Equatable, Sendable {
        case routine(String)
        case plan(DayPlanEngine.Plan)
    }

    enum RoutineFit: Equatable, Sendable {
        /// The routine trains `target`, which has recovered and is
        /// `setsLeft` hard sets under this week's target.
        case behind(Target, setsLeft: Int)
        /// Picked in last night's close.
        case planned
        /// Next in the rotation, with no clear muscle gap behind it.
        case rotation
    }

    /// Fewer sets left than this isn't a gap worth naming: the routine
    /// is then just the rotation's turn.
    static let clearGapSets = 3

    /// The big muscle the routine trains that is furthest under this
    /// week's target, when it has recovered and the gap is clear. Like
    /// the day plan, a deload week or a steep cut doesn't chase sets, and
    /// with no history every muscle would read as behind, so the
    /// rotation explains it instead.
    static func routineFit(
        trains targets: Set<Target>,
        isPlanned: Bool,
        states: [Target: SessionBuilderEngine.State],
        experience: Exercise.Level,
        hasHistory: Bool,
        isDeload: Bool = false,
        inCut: Bool = false
    ) -> RoutineFit {
        let fallback: RoutineFit = isPlanned ? .planned : .rotation
        guard hasHistory, !isDeload, !inCut else { return fallback }
        let gaps = DayPlanEngine.leadTargets
            .filter { targets.contains($0) }
            .compactMap { target -> (target: Target, setsLeft: Int)? in
                guard let state = states[target], state.recovery.status != .rest else { return nil }
                let left = MuscleVolumeTargets.remainingSets(done: state.weeklySets, experience: experience)
                return (target, Int(left.rounded(.up)))
            }
        // First of the largest gaps, in lead order, so a tie is stable.
        guard let widest = gaps.max(by: { $0.setsLeft < $1.setsLeft }),
              let first = gaps.first(where: { $0.setsLeft == widest.setsLeft }),
              first.setsLeft >= clearGapSets
        else { return fallback }
        return .behind(first.target, setsLeft: first.setsLeft)
    }

    /// The return ramp lowering the loads in the first sessions back,
    /// after a break or a sick pause, for a "Welcome back" line under the
    /// reason. Nil without a ramp, with progression off (the loads then
    /// stay as they are), and for easy cardio, calisthenics or a rest or
    /// walk day, which have no loads to ease.
    static func welcomeBack(
        workoutDays: [Date],
        pause: RoutinePause? = nil,
        autoProgression: Bool,
        reason: Reason,
        now: Date,
        calendar: Calendar
    ) -> ReturnRampEngine.Ramp? {
        guard autoProgression, hasLoads(reason) else { return nil }
        return ReturnRampEngine.ramp(workoutDays: workoutDays, pause: pause, now: now, calendar: calendar)
    }

    /// Whether the row's Why offers "Short version": a workout with loads
    /// to build in fewer minutes. Easy cardio and a rest or walk day have
    /// no session to shorten, and calisthenics isn't built by the session
    /// builder.
    static func offersShortVersion(_ reason: Reason) -> Bool {
        hasLoads(reason)
    }

    /// Whether the row's Why offers "Not today": any training the day
    /// still asks for. A rest or walk day already asks for none.
    static func offersNotToday(_ reason: Reason) -> Bool {
        switch reason {
        case .lighter(.illnessRest), .plan(.afterDive): false
        case .lighter, .routine, .plan: true
        }
    }

    private static func hasLoads(_ reason: Reason) -> Bool {
        switch reason {
        case .lighter(.illnessRest), .plan(.easyCardio), .plan(.easyRun), .plan(.afterDive), .plan(.calisthenics): false
        case .lighter, .routine, .plan(.lift): true
        }
    }

    /// Tomorrow's training, worked out as the day plan works out today's
    /// but from `states` projected to tomorrow. Only once today's training
    /// is done or on a rest day, and only for a training day tomorrow. Nil
    /// when unsure: no history, or a deload week, which makes tomorrow's
    /// workout light whatever it is. `plansDay` off leaves only a routine;
    /// `skill` plans a calisthenics-only user's day.
    static func tomorrow(
        todayDone: Bool,
        todayIsTrainingDay: Bool,
        tomorrowIsTrainingDay: Bool,
        routine: String?,
        states: [Target: SessionBuilderEngine.State],
        experience: Exercise.Level,
        hasHistory: Bool,
        isDeload: Bool = false,
        inCut: Bool = false,
        plansDay: Bool = true,
        skill: DayPlanEngine.Skill? = nil
    ) -> Tomorrow? {
        guard todayDone || !todayIsTrainingDay, tomorrowIsTrainingDay, hasHistory, !isDeload else { return nil }
        if let routine { return .routine(routine) }
        guard plansDay else { return nil }
        return DayPlanEngine.plan(states: states, experience: experience, hasHistory: hasHistory, inCut: inCut, skill: skill)
            .map(Tomorrow.plan)
    }
}
