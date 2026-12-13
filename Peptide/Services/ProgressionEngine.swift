import Foundation

/// Double progression: hold a weight until every working set reaches the
/// top of its rep range, then add the smallest practical load and drop
/// back to the bottom of the range. Pure, so the rule is testable without
/// a store; `WorkoutSessionService` feeds it the last session's sets.
enum ProgressionEngine {

    struct Suggestion: Equatable, Sendable {
        enum Reason: Equatable, Sendable {
            /// Every top set reached the range's ceiling at a manageable effort.
            case addWeight
            /// Short of the ceiling: same load, one more rep.
            case addRep
            /// Isolation work rated 3+ reps left, short of the ceiling:
            /// same load, two more reps.
            case addTwoReps
            /// Below the range's floor: same load, build up to the floor.
            case reachRange
            /// Short of a fixed target, or the last sets were near failure.
            case repeatLoad
        }

        let weightKg: Double
        let reps: Int
        let reason: Reason
        /// Set when today's readiness, a deload week or the first weeks
        /// back after a break lowered the target.
        var adjustment: Adjustment?
    }

    /// Why today's target sits below the plain progression.
    enum Adjustment: String, Codable, Equatable, Sendable {
        /// Low recovery: about 10% less load, same reps.
        case lowRecovery
        /// Deload week: the same lighter load and a third fewer reps,
        /// about 60% of the usual volume without dropping sets.
        case deload
        /// First week back after 14+ days off: 85% load, two thirds of
        /// the sets (`ReturnRampEngine`).
        case returnFirstWeek
        /// Second week back: 95% load, every set.
        case returnSecondWeek

        /// How far the adjustment lowers a session's volume, so two that
        /// fall on one day never stack: the lighter one applies. The first
        /// week back (85% × 2/3 sets ≈ 57%) sits under a deload (90% × 2/3
        /// reps = 60%), which sits under low recovery (90%), then the
        /// second week back (95%).
        var lightness: Int {
            switch self {
            case .returnSecondWeek: 1
            case .lowRecovery: 2
            case .deload: 3
            case .returnFirstWeek: 4
            }
        }
    }

    /// The lighter of the adjustments that apply today; nil when none does.
    static func lightest(_ adjustments: [Adjustment?]) -> Adjustment? {
        adjustments.compactMap { $0 }.max { $0.lightness < $1.lightness }
    }

    /// At or above this RPE the last session was a grind, so the load holds.
    static let grindRPE = 9.5

    /// Isolation work is meant to end at or near failure (0–2 reps left),
    /// so only a compound taken to failure holds its load.
    static func grindRPE(for mechanic: Exercise.Mechanic?) -> Double {
        mechanic == .isolation ? .infinity : grindRPE
    }

    /// The reps-left answers the workout offers after an exercise's last
    /// set; the last one means "that many or more".
    static let repsInReserveOptions = [0, 1, 2, 3]

    /// Reps left in reserve as RPE (10 − reps left). "3 or more" stores 7,
    /// read as "7 or easier": nothing treats it as exact.
    static func rpe(repsInReserve: Int) -> Double {
        Double(10 - min(max(repsInReserve, 0), repsInReserveOptions.last ?? 3))
    }

    /// A routine's fixed target, otherwise the usual hypertrophy ranges:
    /// compounds progress from fewer reps than isolation work.
    static func repRange(targetReps: Int?, mechanic: Exercise.Mechanic?) -> ClosedRange<Int> {
        if let targetReps, targetReps > 0 { return targetReps...targetReps }
        return mechanic == .compound ? 6...10 : 8...12
    }

    /// The smallest jump the equipment usually allows, in kilograms. For
    /// bodyweight it's the added-load step of a weighted pull-up or dip;
    /// nil where load isn't comparable
    /// session to session (bands, balls, rollers, loose plates, unknown
    /// kit). A plate-loaded bar moves by one of the user's lightest
    /// plates a side when `plates` (in `unit`) is given; dumbbells and
    /// stacks by the user's `loadStep` (in `unit`) for their kind.
    static func incrementKg(
        for equipment: EquipmentKind, unit: MeasurementUnit, plates: [Double]? = nil, loadStep: Double? = nil
    ) -> Double? {
        if equipment.bar != nil, let plates, let jump = PlateCalculatorEngine.smallestJump(plates: plates) {
            return unit.kilograms(fromDisplayed: jump)
        }
        switch equipment {
        case .barbell, .smith, .ezBar, .trapBar:
            return unit == .metric ? 2.5 : unit.kilograms(fromDisplayed: 5)
        case .dumbbell, .kettlebell, .machine, .cable:
            return equipment.loadStepKind.map { unit.kilograms(fromDisplayed: loadStep ?? $0.standardStep(for: unit)) }
        case .bodyweight:
            // A belt or vest loads by the smallest common plate. Unloaded
            // work still progresses by reps (`suggestion`).
            return unit == .metric ? 2.5 : unit.kilograms(fromDisplayed: 5)
        case .band, .plate, .medicineBall, .swissBall, .foamRoller, .other:
            return nil
        }
    }

    /// "3 or more reps left": the answer that lets a lift climb two steps.
    static let easyRPE = rpe(repsInReserve: 3)

    /// Whether an easy session may add two load steps instead of one.
    /// RIR-based autoregulation moves a lift further when sets end with
    /// plenty in reserve (Helms et al. 2016; Graham & Cleather 2021). Only
    /// compounds, whose step is small next to their load, and never on a
    /// day that lowers the target (a deload or a low-recovery day).
    static func allowsDoubleStep(for mechanic: Exercise.Mechanic?, adjustment: Adjustment?) -> Bool {
        mechanic == .compound && adjustment == nil
    }

    /// Whether an easy isolation session may add two reps instead of one.
    /// Sets ending 3+ reps from failure grow muscle less (Robinson et al.
    /// 2024), and lifters tend to underrate how much they had left, so the
    /// lift reaches the 0–2 reps-left zone sooner. Isolation only: its
    /// load step is large next to its load, so reps are its fine control.
    static func allowsRepJump(for mechanic: Exercise.Mechanic?, adjustment: Adjustment?) -> Bool {
        mechanic == .isolation && adjustment == nil
    }

    /// `snapsToStep` is for kit that only comes in multiples of the step
    /// (a dumbbell rack, a pin stack): adding weight lands on the next
    /// multiple, so a load logged off the grid moves to a real one.
    /// `allowsDoubleStep` lets a session whose top sets were rated
    /// `easyRPE` or easier climb two steps; never more. `allowsRepJump`
    /// lets such a session short of the ceiling add two reps.
    static func suggestion(
        previous: [SetEntry],
        repRange: ClosedRange<Int>,
        incrementKg: Double?,
        snapsToStep: Bool = false,
        grindRPE: Double = grindRPE,
        allowsDoubleStep: Bool = false,
        allowsRepJump: Bool = false
    ) -> Suggestion? {
        guard let incrementKg else { return nil }
        let working = workingSets(previous)
        guard let topWeight = working.map(\.weightKg).max() else { return nil }
        let topSets = working.filter { abs($0.weightKg - topWeight) < 0.01 }
        let fewestReps = topSets.map(\.reps).min() ?? 0
        let topRPE = topSets.compactMap(\.rpe).max()
        // The effort answer is stored on the last working set only, which
        // may be a lighter back-off. Unrated top sets take its rating, so a
        // hard back-off still holds the load; an easy one never earns the
        // double step, which needs the top sets themselves rated easy.
        let hardestRPE = topRPE ?? working.last?.rpe ?? 0

        if topWeight <= 0 || incrementKg <= 0 {
            // The load can't move, so reps climb, but a routine's fixed
            // target and a set taken to failure hold them as they do a load.
            if repRange.lowerBound == repRange.upperBound {
                return Suggestion(weightKg: topWeight, reps: repRange.lowerBound, reason: .repeatLoad)
            }
            if hardestRPE >= grindRPE {
                return Suggestion(weightKg: topWeight, reps: fewestReps, reason: .repeatLoad)
            }
            return Suggestion(weightKg: topWeight, reps: SetEntryLimits.clampReps(fewestReps + 1), reason: .addRep)
        }
        if fewestReps >= repRange.upperBound && hardestRPE < grindRPE {
            let steps = allowsDoubleStep && topRPE.map({ $0 <= easyRPE }) == true ? 2.0 : 1.0
            let next = snapsToStep
                ? nextStep(above: topWeight, stepKg: incrementKg) + (steps - 1) * incrementKg
                : topWeight + steps * incrementKg
            return Suggestion(
                weightKg: SetEntryLimits.clampWeightKg(next),
                reps: repRange.lowerBound,
                reason: .addWeight
            )
        }
        if repRange.lowerBound == repRange.upperBound || hardestRPE >= grindRPE {
            let reps = min(max(fewestReps, repRange.lowerBound), repRange.upperBound)
            return Suggestion(weightKg: topWeight, reps: reps, reason: .repeatLoad)
        }
        let ratedEasy = topRPE.map { $0 <= easyRPE } == true
        let jump = allowsRepJump && ratedEasy && fewestReps >= repRange.lowerBound ? 2 : 1
        let reps = min(max(fewestReps + jump, repRange.lowerBound), repRange.upperBound)
        let reason: Suggestion.Reason
        switch reps - fewestReps {
        case 2: reason = .addTwoReps
        case 1: reason = .addRep
        default: reason = .reachRange
        }
        return Suggestion(weightKg: topWeight, reps: reps, reason: reason)
    }

    private static func workingSets(_ sets: [SetEntry]) -> [SetEntry] {
        sets.filter { $0.completed && !$0.isWarmup && $0.reps > 0 && $0.supportsRepLogging }
    }

    /// The heaviest working set logged in `sets`; nil without one.
    static func topWorkingKg(_ sets: [SetEntry]) -> Double? {
        workingSets(sets).map(\.weightKg).max()
    }

    /// The next multiple of `stepKg` above `weightKg`. The tolerance keeps
    /// a load already on the grid, stored as a converted pound value, from
    /// flooring one step short.
    static func nextStep(above weightKg: Double, stepKg: Double) -> Double {
        ((weightKg / stepKg) + 1e-6).rounded(.down) * stepKg + stepKg
    }

    /// The multiple of `stepKg` below `weightKg`, with the same tolerance.
    static func previousStep(below weightKg: Double, stepKg: Double) -> Double {
        ((weightKg / stepKg) - 1e-6).rounded(.up) * stepKg - stepKg
    }

    /// How heavy a kind loads next to a barbell on the same movement: a
    /// dumbbell is one hand's share, a stack reads lighter through its
    /// levers and pulleys. Nil where load doesn't compare.
    private static func barbellShare(_ equipment: EquipmentKind) -> Double? {
        switch equipment {
        case .barbell, .smith, .ezBar, .trapBar: return 1
        case .machine, .cable:                   return 0.8
        case .dumbbell, .kettlebell:             return 0.4
        default:                                 return nil
        }
    }

    /// A start load for a lift swapped in without history of its own: the
    /// old lift's load carried over to the new kit, on the new kit's step.
    /// Nil when there's nothing sensible to carry over.
    static func swappedLoadKg(_ weightKg: Double, from old: EquipmentKind, to new: EquipmentKind, stepKg: Double?) -> Double? {
        guard weightKg > 0 else { return nil }
        if old == new { return weightKg }
        guard let from = barbellShare(old), let to = barbellShare(new), let stepKg, stepKg > 0 else { return nil }
        let steps = (weightKg * to / from / stepKg).rounded()
        return steps > 0 ? SetEntryLimits.clampWeightKg(steps * stepKg) : nil
    }

    static let reducedLoadFactor = 0.9
    static let deloadRepFactor = 2.0 / 3.0

    /// Lowers a suggestion for `adjustment`, landing the load on a step the
    /// equipment can make. Bodyweight work keeps its load. A return ramp
    /// scales `lastKg`, the last session's top working load, because the
    /// break undid the progress the suggestion builds on; the others scale
    /// the suggestion's own load.
    static func adjusted(_ suggestion: Suggestion, for adjustment: Adjustment, incrementKg: Double, lastKg: Double) -> Suggestion {
        let reps = adjustment == .deload
            ? max(1, Int((Double(suggestion.reps) * deloadRepFactor).rounded()))
            : suggestion.reps
        let base: Double
        switch adjustment {
        case .returnFirstWeek, .returnSecondWeek: base = lastKg
        case .lowRecovery, .deload: base = suggestion.weightKg
        }
        return Suggestion(
            weightKg: reducedLoad(base, stepKg: incrementKg, factor: loadFactor(for: adjustment)),
            reps: reps,
            reason: suggestion.reason,
            adjustment: adjustment
        )
    }

    static func loadFactor(for adjustment: Adjustment) -> Double {
        switch adjustment {
        case .lowRecovery, .deload: reducedLoadFactor
        case .returnFirstWeek: ReturnRampEngine.firstWeekLoadFactor
        case .returnSecondWeek: ReturnRampEngine.secondWeekLoadFactor
        }
    }

    /// `factor` of the load (about 10% lighter by default), rounded to the
    /// nearest step; at least one step down so the change is visible, and
    /// never down to nothing.
    static func reducedLoad(_ weightKg: Double, stepKg: Double, factor: Double = reducedLoadFactor) -> Double {
        guard weightKg > 0, stepKg > 0 else { return weightKg }
        let rounded = (weightKg * factor / stepKg).rounded() * stepKg
        if rounded > 0, rounded < weightKg - 0.01 { return rounded }
        let oneStepDown = weightKg - stepKg
        return oneStepDown > 0 ? oneStepDown : weightKg
    }

    /// Writes the suggestion into every working set the user hasn't
    /// checked off yet. Logged sets and warm-ups are never touched.
    static func apply(_ suggestion: Suggestion, to sets: [SetEntry]) -> [SetEntry] {
        sets.map { set in
            guard !set.completed, !set.isWarmup, set.supportsRepLogging else { return set }
            var updated = set
            updated.weightKg = suggestion.weightKg
            updated.reps = suggestion.reps
            return updated
        }
    }

    /// Moves each pending working set that still shows `old` to `new`.
    /// Sets the user edited keep their values, set by set.
    static func reseed(from old: Suggestion, to new: Suggestion, in sets: [SetEntry]) -> [SetEntry] {
        sets.map { set in
            guard !set.completed, !set.isWarmup, set.supportsRepLogging,
                  set.weightKg == old.weightKg, set.reps == old.reps
            else { return set }
            var updated = set
            updated.weightKg = new.weightKg
            updated.reps = new.reps
            return updated
        }
    }

    /// Reps off a planned target that move the load mid-workout.
    static let inSessionRepMargin = 2

    /// Mid-workout tuning from a set just logged: two or more reps short of
    /// the target drops the remaining sets one step, two or more over at a
    /// manageable effort adds one. Nil keeps the load.
    /// `snapsToStep` lands the move on the rack's grid and `grindRPE` is
    /// the mechanic's threshold, as in `suggestion`.
    static func nextSetLoad(
        after set: SetEntry, targetReps: Int, incrementKg: Double, snapsToStep: Bool = false, grindRPE: Double = grindRPE
    ) -> Double? {
        guard incrementKg > 0, set.weightKg > 0, !set.isWarmup, set.supportsRepLogging else { return nil }
        if set.reps <= targetReps - inSessionRepMargin {
            let lighter = snapsToStep ? previousStep(below: set.weightKg, stepKg: incrementKg) : set.weightKg - incrementKg
            return lighter > 0 ? lighter : nil
        }
        if set.reps >= targetReps + inSessionRepMargin, (set.rpe ?? 0) < grindRPE {
            let heavier = snapsToStep ? nextStep(above: set.weightKg, stepKg: incrementKg) : set.weightKg + incrementKg
            return SetEntryLimits.clampWeightKg(heavier)
        }
        return nil
    }

    /// Moves the pending working sets still at `fromKg` to `toKg`; sets the
    /// user already changed keep their load.
    static func retuned(_ sets: [SetEntry], fromKg: Double, toKg: Double) -> [SetEntry] {
        sets.map { set in
            guard !set.completed, !set.isWarmup, set.supportsRepLogging,
                  abs(set.weightKg - fromKg) < 0.01
            else { return set }
            var updated = set
            updated.weightKg = toKg
            return updated
        }
    }

    /// True when some pending working set still differs from the suggestion,
    /// which is when offering "Use" makes sense.
    static func isPending(_ suggestion: Suggestion, in sets: [SetEntry]) -> Bool {
        apply(suggestion, to: sets) != sets
    }
}
