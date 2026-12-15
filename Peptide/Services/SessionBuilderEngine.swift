import Foundation

/// Builds one hypertrophy session around a muscle the user picked on the
/// body map: suggests companion muscles that are recovered and still short
/// of their weekly volume, picks the best exercises from the generator's
/// curated shortlist, and fits sets, reps, effort and rest to the time
/// the user has.
///
/// Deterministic and offline, like `ProgramGeneratorEngine`, whose
/// shortlist, eligibility rules, supersets and time estimate it reuses.
enum SessionBuilderEngine {

    /// A trainable muscle as the user thinks of it; groups the map's heads.
    enum Target: String, CaseIterable, Codable, Sendable {
        case chest, back, shoulders, rearDelts, biceps, triceps
        case quads, hamstrings, glutes, calves, abs
        case traps, lowerBack, forearms, adductors, obliques

        init(_ muscle: AnatomicalMuscle) {
            switch muscle {
            case .pecSternal, .pecClavicular: self = .chest
            case .lats, .rhomboids: self = .back
            case .trapsUpper, .trapsLower, .neck: self = .traps
            case .deltAnterior, .deltLateralFront, .deltLateralBack: self = .shoulders
            case .deltPosterior: self = .rearDelts
            case .biceps: self = .biceps
            case .forearmFront, .forearmBack: self = .forearms
            case .tricepsLong, .tricepsLateral: self = .triceps
            case .quadRectus, .quadLateralis, .quadMedialis: self = .quads
            case .adductors: self = .adductors
            case .hamstringLateral, .hamstringMedial: self = .hamstrings
            case .lowerBack: self = .lowerBack
            case .glutes, .gluteMedius: self = .glutes
            case .gastrocnemius, .soleus, .tibialis: self = .calves
            case .abdominals: self = .abs
            case .obliques: self = .obliques
            }
        }

        var displayName: String {
            switch self {
            case .chest: String(localized: "Chest")
            case .back: String(localized: "muscle.back", defaultValue: "Back")
            case .shoulders: String(localized: "Shoulders")
            case .rearDelts: String(localized: "Rear delts")
            case .biceps: String(localized: "Biceps")
            case .triceps: String(localized: "Triceps")
            case .quads: String(localized: "Quads")
            case .hamstrings: String(localized: "Hamstrings")
            case .glutes: String(localized: "Glutes")
            case .calves: String(localized: "Calves")
            case .abs: String(localized: "Abs")
            case .traps: String(localized: "Traps")
            case .lowerBack: String(localized: "Lower back")
            case .forearms: String(localized: "Forearms")
            case .adductors: String(localized: "Adductors")
            case .obliques: String(localized: "Obliques")
            }
        }

        /// The heads whose recovery and volume speak for this muscle.
        var heads: [AnatomicalMuscle] {
            AnatomicalMuscle.allCases.filter { Target($0) == self && !$0.isAccessoryHead }
        }

        /// Compound pattern first, then the isolation that finishes it.
        var patterns: [MovementPattern] {
            switch self {
            case .chest: [.horizontalPush, .chestIsolation]
            case .back: [.verticalPull, .horizontalPull]
            case .shoulders: [.verticalPush, .lateralDelt]
            case .rearDelts: [.rearDelt]
            case .biceps: [.biceps]
            case .triceps: [.triceps]
            case .quads: [.squat, .quadIsolation]
            case .hamstrings: [.hinge, .hamstringIsolation]
            case .glutes: [.lunge, .hinge]
            case .calves: [.calves]
            case .abs: [.core]
            case .traps: [.shrug]
            case .lowerBack: [.backExtension]
            case .forearms: [.forearm]
            case .adductors: [.adductor]
            case .obliques: [.oblique]
            }
        }

        /// Muscles that share a session well, best match first.
        var companions: [Target] {
            switch self {
            case .chest: [.shoulders, .triceps, .back]
            case .back: [.biceps, .rearDelts, .chest, .traps]
            case .shoulders: [.triceps, .chest, .rearDelts, .traps]
            case .rearDelts: [.back, .biceps, .shoulders]
            case .biceps: [.triceps, .back, .rearDelts, .forearms]
            case .triceps: [.biceps, .chest, .shoulders]
            case .quads: [.glutes, .hamstrings, .calves, .abs, .adductors]
            case .hamstrings: [.glutes, .quads, .calves, .lowerBack]
            case .glutes: [.hamstrings, .quads, .calves, .adductors]
            case .calves: [.quads, .hamstrings, .abs]
            case .abs: [.obliques, .lowerBack, .glutes]
            case .traps: [.back, .rearDelts, .shoulders]
            case .lowerBack: [.hamstrings, .glutes, .abs]
            case .forearms: [.biceps, .back, .triceps]
            case .adductors: [.quads, .glutes, .hamstrings]
            case .obliques: [.abs, .lowerBack, .glutes]
            }
        }

        /// Small muscles you train on purpose; the builder never brings
        /// them in on its own to fill time.
        var isMinor: Bool {
            switch self {
            case .traps, .lowerBack, .forearms, .adductors, .obliques: true
            default: false
            }
        }

        /// Trunk work closes the session, so it never tires the core
        /// that braces the heavy lifts.
        var closesSession: Bool {
            switch self {
            case .abs, .obliques, .lowerBack: true
            default: false
            }
        }

        /// The body region the picker lists it under.
        var category: Category {
            Category.allCases.first { $0.targets.contains(self) } ?? .core
        }

        /// Exercises that lead this muscle's pattern even over ones the
        /// user has logged: the glutes' hinge slot is a hip thrust or a
        /// bridge, so a glute day next to hamstrings never stacks a second
        /// heavy deadlift on the hamstrings' RDL.
        var preferred: Set<String> {
            switch self {
            case .glutes: ["Barbell_Hip_Thrust", "Single_Leg_Glute_Bridge", "Butt_Lift_Bridge"]
            default: []
            }
        }

        /// How the picker groups the muscles.
        enum Category: CaseIterable, Sendable {
            case chestAndShoulders, back, arms, legs, core

            var displayName: String {
                switch self {
                case .chestAndShoulders:
                    String(localized: "muscle.category.chestShoulders", defaultValue: "Chest & shoulders")
                case .back: String(localized: "muscle.back", defaultValue: "Back")
                case .arms: String(localized: "Arms")
                case .legs: String(localized: "Legs")
                case .core: String(localized: "Core")
                }
            }

            var targets: [Target] {
                switch self {
                case .chestAndShoulders: [.chest, .shoulders, .rearDelts]
                case .back: [.back, .traps, .lowerBack]
                case .arms: [.biceps, .triceps, .forearms]
                case .legs: [.quads, .hamstrings, .glutes, .adductors, .calves]
                case .core: [.abs, .obliques]
                }
            }
        }
    }

    struct State: Equatable, Sendable {
        let recovery: MuscleRecoveryEngine.Recovery
        /// Hard sets in the last 7 days (secondary work counts half).
        let weeklySets: Double
    }

    /// Per-target state: the least recovered head decides, so a fried
    /// lower back keeps hamstrings off the menu.
    static func states(
        recovery: [AnatomicalMuscle: MuscleRecoveryEngine.Recovery],
        weekly: [AnatomicalMuscle: Double]
    ) -> [Target: State] {
        Dictionary(uniqueKeysWithValues: Target.allCases.map { target in
            let heads = target.heads
            let worst = heads.compactMap { recovery[$0] }.min { $0.fraction < $1.fraction }
            let sets = heads.map { weekly[$0] ?? 0 }.reduce(0, +) / Double(max(heads.count, 1))
            return (target, State(recovery: worst ?? MuscleRecoveryEngine.Recovery(fraction: 1, lastTrained: nil),
                                  weeklySets: sets))
        })
    }

    /// The muscles an exercise mainly trains, as the user names them.
    static func targets(of exercise: Exercise) -> Set<Target> {
        Set(WeeklyMuscleHeatmap.stimulusHeads(for: exercise).primary
            .filter { $0.value >= 0.5 && !$0.key.isAccessoryHead }
            .map { Target($0.key) })
    }

    // MARK: - Companion muscles

    struct Companions: Equatable, Sendable {
        /// Best first; up to `maxCompanions`.
        let suggested: [Target]
        /// Good matches that should rest today.
        let resting: [Target]
    }

    static let maxCompanions = 3

    /// Scores each companion on recovery (40 %), how far it is from its
    /// weekly target (35 %) and how well it pairs with the focus (25 %).
    static func companions(
        for focus: Target,
        states: [Target: State],
        experience: Exercise.Level
    ) -> Companions {
        let target = MuscleVolumeTargets.weeklySets(for: experience).lowerBound
        var scored: [(target: Target, score: Double)] = []
        var resting: [Target] = []
        for (rank, candidate) in focus.companions.enumerated() {
            guard let state = states[candidate] else { continue }
            guard state.recovery.status != .rest else {
                resting.append(candidate)
                continue
            }
            let gap = MuscleVolumeTargets.remainingSets(done: state.weeklySets, experience: experience) / target
            let synergy = 1 - Double(rank) * 0.25
            scored.append((candidate, 0.4 * state.recovery.fraction + 0.35 * gap + 0.25 * synergy))
        }
        let suggested = scored.sorted { $0.score > $1.score }.prefix(maxCompanions).map { $0.target }
        return Companions(suggested: suggested, resting: resting)
    }

    /// "Pick for me": the most recovered muscle furthest from its weekly
    /// target, out of `candidates`. Nil only when every one should rest.
    static func smartFocus(
        states: [Target: State],
        experience: Exercise.Level,
        among candidates: [Target] = Target.allCases
    ) -> Target? {
        let target = MuscleVolumeTargets.weeklySets(for: experience).lowerBound
        func score(_ candidate: Target) -> Double {
            guard let state = states[candidate] else { return 1 }
            let gap = MuscleVolumeTargets.remainingSets(done: state.weeklySets, experience: experience) / target
            return 0.5 * state.recovery.fraction + 0.5 * gap
        }
        return candidates
            .filter { states[$0]?.recovery.status != .rest }
            .max { score($0) < score($1) }
    }

    // MARK: - Building the session

    struct Request: Sendable {
        var focus: Target
        var companions: [Target]
        var minutes: Int
        var experience: Exercise.Level
        var equipment: EquipmentProfile
        var states: [Target: State]
        /// Exercises the user has logged before — they have a weight to
        /// progress from, so they win ties.
        var familiarExerciseIDs: Set<String> = []
        var isDeload = false
    }

    /// The built session and the muscles the engine added on its own to
    /// fill the time the picked ones couldn't.
    struct Plan: Sendable {
        var routine: Routine
        /// The muscles besides the focus that made it into the session.
        var others: [Target]
        /// The ones the builder brought in to fill the time.
        var added: [Target]
        /// Each slot's reps before a bodyweight lift raised them, so a swap
        /// back to a loaded lift gets the scheme's reps again.
        var schemeReps: [UUID: Int] = [:]
    }

    /// Fewest sets an exercise gets: fewer isn't worth setting up for.
    static let minSetsPerExercise = 3
    /// Most sets one exercise gets before volume moves to another.
    static let maxSetsPerExercise = 5
    /// Most effective sets one muscle takes in a session, its own sets
    /// counting 1 and supporting sets 0.5. Past about 11 fractional sets per
    /// session more gave no detectable growth (Remmert, Pelland et al. 2025,
    /// Bayesian meta-regression, preprint), so the builder stops at 10 and
    /// spends the time on other muscles. The rest stays in the week's
    /// remaining sets for another day.
    static let maxEffectiveSetsPerSession = 10.0

    /// "Short version" from the plan's Why: a session for a day with
    /// only a few minutes, where some sets beat none.
    static let shortVersionMinutes = 20

    static func build(_ request: Request, catalog: [Exercise]) -> Plan {
        let pool = Pool(profile: request.equipment, experience: request.experience, catalog: catalog)
        // A focus the kit can't train gets no session at all, rather than a
        // full one of companions under its name.
        guard !pool.exercises(for: request.focus, used: [], familiar: []).isEmpty else {
            return Plan(routine: Routine(name: request.focus.displayName, exercises: []), others: [], added: [])
        }
        let budget = request.minutes * 60
        var targets = [request.focus] + request.companions
        var sets = Dictionary(uniqueKeysWithValues: targets.map { ($0, plannedSets(for: $0, in: request)) })
        var extras = fillCandidates(for: request).filter { !targets.contains($0) }
        var assembled = trimmedToCap(targets: targets, sets: &sets, request: request, pool: pool)
        // Muscles a further set would take past `maxEffectiveSetsPerSession`.
        var full: Set<Target> = []

        // Grow the picked muscles to a full session's volume first, then
        // bring in the next-best companion, until nothing more fits.
        while true {
            var grown = sets
            var grownTargets = targets
            let joining: Bool
            let growing = targets.first { !full.contains($0) && (sets[$0] ?? 0) < ceiling(for: $0, in: request, pool: pool) }
            if let target = growing {
                grown[target, default: 0] += 1
                joining = false
            } else if !extras.isEmpty {
                let next = extras.removeFirst()
                guard !pool.exercises(for: next, used: [], familiar: []).isEmpty else { continue }
                // Joins with one exercise's worth and grows a set at a time,
                // so the last minutes fill in steps of one set.
                grownTargets.append(next)
                grown[next] = minSetsPerExercise
                joining = true
            } else {
                break
            }
            let candidate = assemble(targets: grownTargets, sets: grown, request: request, pool: pool)
            guard !overfills(candidate, comparedWith: assembled, pool: pool) else {
                if let growing { full.insert(growing) }
                continue
            }
            guard ProgramGeneratorEngine.plannedSeconds(for: candidate.routine) <= budget else {
                // A muscle too big for what's left may be followed by one
                // that fits; a set too many means the session is full.
                if joining { continue } else { break }
            }
            (sets, targets, assembled) = (grown, grownTargets, candidate)
        }

        var routine = fitted(assembled.routine, minutes: request.minutes, owners: assembled.owners, focus: request.focus)
        // Named after fitting, so a companion trimmed out of a short session
        // isn't promised in the subtitle.
        let kept = Set(routine.exercises.compactMap { assembled.owners[$0.id] })
        let others = targets.dropFirst().filter(kept.contains)
        routine.subtitle = others.map(\.displayName).joined(separator: " · ")
        let added = others.filter { !request.companions.contains($0) }
        return Plan(routine: routine, others: Array(others), added: Array(added), schemeReps: assembled.schemeReps)
    }

    /// Effective sets per muscle in a session: sets of an exercise count 1
    /// for the muscles it mainly trains (and the one it was picked for) and
    /// 0.5 for those it supports, as the week's counts do.
    static func effectiveSets(
        _ routine: Routine, owners: [UUID: Target], exercises byID: [String: Exercise]
    ) -> [Target: Double] {
        var totals: [Target: Double] = [:]
        for slot in routine.exercises {
            guard let exercise = byID[slot.exerciseID] else { continue }
            let primary = targets(of: exercise).union(owners[slot.id].map { [$0] } ?? [])
            let supporting = supportingTargets(of: exercise).subtracting(primary)
            let sets = Double(slot.targetSets)
            for target in primary { totals[target, default: 0] += sets }
            for target in supporting { totals[target, default: 0] += sets / 2 }
        }
        return totals
    }

    /// The muscles an exercise supports, as the user names them.
    static func supportingTargets(of exercise: Exercise) -> Set<Target> {
        Set(WeeklyMuscleHeatmap.stimulusHeads(for: exercise).secondary
            .filter { $0.value >= 0.5 && !$0.key.isAccessoryHead }
            .map { Target($0.key) })
    }

    /// Whether `candidate` takes a muscle past the session cap, or further
    /// past it than `current` already was.
    private static func overfills(_ candidate: Assembled, comparedWith current: Assembled, pool: Pool) -> Bool {
        let before = effectiveSets(current.routine, owners: current.owners, exercises: pool.byID)
        return effectiveSets(candidate.routine, owners: candidate.owners, exercises: pool.byID).contains { target, sets in
            sets > max(maxEffectiveSetsPerSession, before[target] ?? 0)
        }
    }

    /// The picked muscles assembled within `maxEffectiveSetsPerSession`:
    /// while one is past it, a set comes off the picked muscle whose
    /// exercises feed it most, as growing never could take one back. Each
    /// keeps at least a set, so the focus and every pick stay in.
    private static func trimmedToCap(
        targets: [Target], sets: inout [Target: Int], request: Request, pool: Pool
    ) -> Assembled {
        var assembled = assemble(targets: targets, sets: sets, request: request, pool: pool)
        while true {
            let totals = effectiveSets(assembled.routine, owners: assembled.owners, exercises: pool.byID)
            guard let over = Target.allCases.first(where: { (totals[$0] ?? 0) > maxEffectiveSetsPerSession }) else { break }
            let current = assembled
            func share(of owner: Target) -> Double {
                var routine = current.routine
                routine.exercises.removeAll { current.owners[$0.id] != owner }
                return effectiveSets(routine, owners: current.owners, exercises: pool.byID)[over] ?? 0
            }
            guard let owner = targets.filter({ (sets[$0] ?? 0) > 1 && share(of: $0) > 0 })
                .max(by: { share(of: $0) < share(of: $1) })
            else { break }
            sets[owner, default: 0] -= 1
            assembled = assemble(targets: targets, sets: sets, request: request, pool: pool)
        }
        return assembled
    }

    /// Muscles that may join to fill the time: the focus's own companions
    /// first, then the rest of its body region, then everything else, most
    /// recovered and furthest from its weekly target first. Muscles that
    /// should rest never join, and small ones only when picked.
    static func fillCandidates(for request: Request) -> [Target] {
        let target = MuscleVolumeTargets.weeklySets(for: request.experience).lowerBound
        func score(_ candidate: Target) -> Double {
            guard let state = request.states[candidate] else { return 1 }
            let gap = MuscleVolumeTargets.remainingSets(done: state.weeklySets, experience: request.experience) / target
            return 0.5 * state.recovery.fraction + 0.5 * gap
        }
        // Ties keep the declaration order, so the same request always
        // builds the same session.
        let region = request.focus.category
        let others = Target.allCases
            .filter { !request.focus.companions.contains($0) && $0 != request.focus }
            .enumerated()
            .sorted { lhs, rhs in
                let leftNear = lhs.element.category == region, rightNear = rhs.element.category == region
                if leftNear != rightNear { return leftNear }
                let left = score(lhs.element), right = score(rhs.element)
                return left != right ? left > right : lhs.offset < rhs.offset
            }
            .map(\.element)
        return (request.focus.companions + others)
            .filter { !$0.isMinor && request.states[$0]?.recovery.status != .rest }
    }

    /// Most sets a muscle takes in one session: a little past the cap for
    /// the focus, the cap for the rest, and never more than its available
    /// exercises can carry. A muscle that should rest keeps its lighter
    /// planned volume: filling time never grows it back.
    private static func ceiling(for target: Target, in request: Request, pool: Pool) -> Int {
        let cap = MuscleVolumeTargets.sessionCap(for: request.experience)
        let volume = request.states[target]?.recovery.status == .rest
            ? plannedSets(for: target, in: request)
            : target == request.focus ? cap + 2 : cap
        let available = pool.exercises(for: target, used: [], familiar: []).count
        return min(volume, available * maxSetsPerExercise)
    }

    private struct Assembled {
        var routine: Routine
        var owners: [UUID: Target]
        var schemeReps: [UUID: Int]
    }

    private static func assemble(
        targets: [Target],
        sets: [Target: Int],
        request: Request,
        pool: Pool
    ) -> Assembled {
        var picks: [Pick] = []
        var used: Set<String> = []
        for target in targets {
            let total = sets[target] ?? 0
            let wanted = max(1, total / minSetsPerExercise,
                             Int((Double(total) / Double(maxSetsPerExercise)).rounded(.up)))
            let chosen = pool.exercises(for: target, used: used, familiar: request.familiarExerciseIDs).prefix(wanted)
            for (choice, count) in zip(chosen, split(total, over: chosen.count)) {
                picks.append(Pick(target: target, pattern: choice.pattern, exerciseID: choice.id,
                                  sets: min(count, maxSetsPerExercise)))
                used.insert(choice.id)
            }
        }
        // Muscle by muscle in the order they were picked, so the focus
        // gets the fresh start and fill-ins come last; within a muscle,
        // compounds before isolations. Trunk work closes the session, so it
        // never tires the trunk before heavy lifts, unless abs or obliques
        // are the focus: on a core day the core keeps the fresh start.
        let trunkLast = !(request.focus == .abs || request.focus == .obliques)
        let sequence = trunkLast
            ? targets.filter { !$0.closesSession } + targets.filter(\.closesSession)
            : targets
        let ordered = sequence.flatMap { target in
            let own = picks.filter { $0.target == target }
            return own.filter(\.pattern.isCompound) + own.filter { !$0.pattern.isCompound }
        }

        var patterns: [UUID: MovementPattern] = [:]
        var owners: [UUID: Target] = [:]
        var schemeReps: [UUID: Int] = [:]
        var slots: [RoutineExercise] = []
        for (index, pick) in ordered.enumerated() {
            let scheme = scheme(for: pick.pattern, isFirst: index == 0, isDeload: request.isDeload)
            let slot = RoutineExercise(
                exerciseID: pick.exerciseID,
                index: index,
                targetSets: pick.sets,
                targetReps: pool.isBodyweight(pick.exerciseID)
                    ? max(scheme.reps, ProgramGeneratorEngine.bodyweightMinimumReps) : scheme.reps,
                targetRPE: scheme.rpe,
                restSeconds: scheme.rest
            )
            patterns[slot.id] = pick.pattern
            owners[slot.id] = pick.target
            schemeReps[slot.id] = scheme.reps
            slots.append(slot)
        }
        if request.minutes <= 45 {
            slots = ProgramGeneratorEngine.pairingAntagonists(slots, patterns: patterns)
        }
        return Assembled(routine: Routine(name: request.focus.displayName, exercises: slots), owners: owners,
                         schemeReps: schemeReps)
    }

    /// Hypertrophy favourites that load the muscle hardest at long length
    /// (overhead triceps work, incline and preacher curls, seated leg
    /// curls, stiff-legged hinges, standing calf raises) or keep it stable
    /// near failure. Training at long muscle lengths likely grows more
    /// muscle (Maeo 2021, 2023; Pedrosa 2022; Kassiano 2023; Wolf 2025).
    /// A tie-breaker: a lift the user already logs still comes first.
    static let lengthenedFavourites: Set<String> = [
        "Incline_Dumbbell_Press", "Dumbbell_Bench_Press", "Flat_Bench_Cable_Flyes", "Dumbbell_Flyes",
        "Incline_Dumbbell_Flyes", "Incline_Cable_Flye", "Cable_Seated_Lateral_Raise", "Incline_Dumbbell_Curl",
        "Preacher_Curl", "Standing_Dumbbell_Triceps_Extension", "Cable_Rope_Overhead_Triceps_Extension",
        "EZ-Bar_Skullcrusher", "Seated_Leg_Curl", "Romanian_Deadlift", "Stiff-Legged_Dumbbell_Deadlift",
        "Stiff-Legged_Barbell_Deadlift", "Smith_Machine_Stiff-Legged_Deadlift", "Hack_Squat",
        "Split_Squat_with_Dumbbells", "Standing_Calf_Raises", "Standing_Barbell_Calf_Raise",
        "Seated_Cable_Rows", "Cable_Crunch",
    ]

    // MARK: - Pieces

    private struct Pick {
        let target: Target
        let pattern: MovementPattern
        let exerciseID: String
        let sets: Int
    }

    /// Shortlist entries the builder leaves out: holds and drills it would
    /// have to prescribe in reps, a power throw, and a Nordic curl, which
    /// nobody should do for 12 reps near failure.
    static let excluded: Set<String> = [
        "Dead_Bug", "Side_Bridge", "One-Arm_Medicine_Ball_Slam", "Natural_Glute_Ham_Raise",
    ]

    /// The shortlist narrowed to what the user's equipment profile and
    /// experience allow.
    struct Pool {
        let byID: [String: Exercise]
        let profile: EquipmentProfile
        let maxLevel: Int

        init(profile: EquipmentProfile, experience: Exercise.Level, catalog: [Exercise]) {
            byID = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.profile = profile
            maxLevel = ProgramGeneratorEngine.rank(experience)
        }

        func isBodyweight(_ id: String) -> Bool {
            byID[id]?.equipmentKind == .bodyweight
        }

        func eligible(for pattern: MovementPattern) -> [String] {
            ProgramGeneratorEngine.candidates(for: pattern).filter { id in
                guard !SessionBuilderEngine.excluded.contains(id), let exercise = byID[id] else { return false }
                return profile.allows(exercise) && ProgramGeneratorEngine.rank(exercise.level) <= maxLevel
            }
        }

        /// One exercise per pattern; a single-pattern muscle gets a second
        /// variation so its volume spreads over two angles.
        func exercises(
            for target: Target,
            used: Set<String>,
            familiar: Set<String>
        ) -> [(id: String, pattern: MovementPattern)] {
            var chosen: [(id: String, pattern: MovementPattern)] = []
            var taken = used
            for pattern in target.patterns {
                let ranked = SessionBuilderEngine.ranked(eligible(for: pattern).filter { !taken.contains($0) },
                                                         familiar: familiar, preferred: target.preferred)
                let count = target.patterns.count == 1 ? 2 : 1
                for id in ranked.prefix(count) {
                    chosen.append((id, pattern))
                    taken.insert(id)
                }
            }
            return chosen
        }
    }

    /// The muscle's own preferred lifts first, then logged-before, then
    /// lengthened favourites, then shortlist order.
    fileprivate static func ranked(_ ids: [String], familiar: Set<String>, preferred: Set<String> = []) -> [String] {
        func weight(_ id: String) -> Int {
            (preferred.contains(id) ? 4 : 0) + (familiar.contains(id) ? 2 : 0) + (lengthenedFavourites.contains(id) ? 1 : 0)
        }
        return ids.enumerated().sorted { lhs, rhs in
            let left = weight(lhs.element), right = weight(rhs.element)
            return left != right ? left > right : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// The focus gets a full session's volume; companions half. A muscle
    /// still recovering gets three quarters, one that should rest half:
    /// the picker promises it can still be trained, lighter. A deload keeps the sets: the
    /// workout's suggestions lighten the load and reps when it starts, so
    /// cutting sets here too would deload it twice.
    static func plannedSets(for target: Target, in request: Request) -> Int {
        let cap = Double(MuscleVolumeTargets.sessionCap(for: request.experience))
        var sets = target == request.focus ? cap : (cap / 2).rounded(.up)
        switch request.states[target]?.recovery.status {
        case .recovering?: sets *= 0.75
        case .rest?: sets *= 0.5
        default: break
        }
        return max(ProgramGeneratorEngine.minimumSets, Int(sets.rounded()))
    }

    /// Spreads sets evenly, extra sets to the earlier (compound) lift.
    static func split(_ sets: Int, over count: Int) -> [Int] {
        guard count > 0 else { return [] }
        return (0..<count).map { $0 < sets % count ? sets / count + 1 : sets / count }
    }

    struct Scheme: Equatable, Sendable {
        let reps: Int
        /// RPE 7.5 ≈ 2–3 reps in reserve, 9 ≈ 1.
        let rpe: Double
        let rest: Int
    }

    /// Rest under a minute costs a little growth, and past 90 s the extra
    /// gain is unclear (Singer et al. 2024), so isolation work rests 90 s.
    static let minimumRest = 90

    static func scheme(for pattern: MovementPattern, isFirst: Bool, isDeload: Bool) -> Scheme {
        let base: Scheme
        switch pattern {
        case _ where pattern.isCompound && isFirst: base = Scheme(reps: 8, rpe: 7.5, rest: 150)
        case _ where pattern.isCompound: base = Scheme(reps: 10, rpe: 8, rest: 120)
        case .lateralDelt, .rearDelt, .calves, .core, .forearm, .oblique: base = Scheme(reps: 15, rpe: 9, rest: minimumRest)
        default: base = Scheme(reps: 12, rpe: 9, rest: minimumRest)
        }
        return isDeload ? Scheme(reps: base.reps, rpe: 6.5, rest: base.rest) : base
    }

    /// Trims sets from the back, then whole exercises, until the session
    /// fits. Companions give way first at each step, so a focus sequenced
    /// last (trunk work closes the session) keeps its volume. A superset
    /// partner left alone becomes a straight set.
    private static func fitted(_ routine: Routine, minutes: Int, owners: [UUID: Target], focus: Target) -> Routine {
        var routine = routine
        let budget = minutes * 60
        func isCompanion(_ slot: RoutineExercise) -> Bool { owners[slot.id] != focus }
        func trimmable(_ slot: RoutineExercise) -> Bool { slot.targetSets > ProgramGeneratorEngine.minimumSets }
        while ProgramGeneratorEngine.plannedSeconds(for: routine) > budget, routine.exercises.count > 1 {
            if let index = routine.exercises.lastIndex(where: { isCompanion($0) && trimmable($0) })
                ?? routine.exercises.lastIndex(where: trimmable) {
                routine.exercises[index].targetSets -= 1
                continue
            }
            let index = routine.exercises.lastIndex(where: isCompanion) ?? routine.exercises.count - 1
            let dropped = routine.exercises.remove(at: index)
            if let group = dropped.supersetGroup,
               let partner = routine.exercises.firstIndex(where: { $0.supersetGroup == group }) {
                routine.exercises[partner].supersetGroup = nil
            }
            for i in routine.exercises.indices { routine.exercises[i].index = i }
        }
        return routine
    }
}

private extension AnatomicalMuscle {
    /// Heads folded into a bigger muscle on the map but too small to
    /// speak for its recovery (forearms don't stop a biceps day).
    var isAccessoryHead: Bool {
        switch self {
        case .neck, .tibialis: true
        default: false
        }
    }
}
