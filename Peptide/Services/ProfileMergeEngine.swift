import Foundation

/// Merges divergent copies of the profile so multi-device sync never
/// drops a fact the user logged. Pure; `SwiftDataRepository` applies it.
enum ProfileMergeEngine {

    // MARK: - Duplicate rows

    /// Collapses two profile rows into one. `primary` is the newest row:
    /// its settings and its copy of any record both rows hold win, and it
    /// takes the other row's value only where it has none or still holds
    /// a fresh install's default. Every logged record (meals, weigh-ins,
    /// labs, check-ins, habits) is unioned by id, so a fresh row created
    /// by onboarding on a new device before CloudKit's first import can't
    /// erase the account's history or settings.
    static func reconcile(_ primary: UserProfile, with other: UserProfile) -> UserProfile {
        var merged = primary
        adoptSettings(from: other, into: &merged)
        merged.memberSince = min(primary.memberSince, other.memberSince)
        if merged.name.isEmpty { merged.name = other.name }
        if merged.goals.isEmpty { merged.goals = other.goals }
        if merged.bio.isEmpty { merged.bio = other.bio }
        merged.primaryGoal = merged.primaryGoal ?? other.primaryGoal
        merged.avatarImageData = merged.avatarImageData ?? other.avatarImageData
        merged.nutritionTargets = merged.nutritionTargets ?? other.nutritionTargets
        merged.checklistGoals = merged.checklistGoals ?? other.checklistGoals
        merged.adaptiveTargets = merged.adaptiveTargets ?? other.adaptiveTargets
        merged.minimumDay = mergeMinimumDay(primary.minimumDay, other.minimumDay)
        merged.trainingPreferences = merged.trainingPreferences ?? other.trainingPreferences
        mergeGoalDate(from: other, into: &merged)
        merged.program = mergeProgram(primary.program, other.program)
        merged.dietPhase = newerDietPhase(primary.dietPhase, other.dietPhase)
        merged.workSchedule = newerWorkSchedule(primary.workSchedule, other.workSchedule)
        merged.healthFacts = newerHealthFacts(primary.healthFacts, other.healthFacts)
        merged.routinePause = newerRoutinePause(primary.routinePause, other.routinePause)

        merged.weightHistory = union(primary.weightHistory, other.weightHistory).sorted { $0.date < $1.date }
        merged.labHistory = union(primary.labHistory, other.labHistory)
        merged.outcomeHistory = mergeOutcomes(primary.outcomeHistory, other.outcomeHistory)
        merged.habits = union(primary.habits, other.habits)
        merged.habitEntries = mergeHabitEntries(primary.habitEntries, other.habitEntries)
        merged.lifeReminders = mergeLifeReminders(primary.lifeReminders, other.lifeReminders)
        merged.personalGoals = mergePersonalGoals(primary.personalGoals, other.personalGoals)
        merged.personalGoalLogs = union(primary.personalGoalLogs, other.personalGoalLogs)
        merged.workoutHistory = union(primary.workoutHistory, other.workoutHistory)
        merged.customFoods = union(primary.customFoods, other.customFoods)
        merged.recipes = union(primary.recipes, other.recipes)
        merged.protocolNotes = union(primary.protocolNotes, other.protocolNotes)
        merged.supplements = mergeSupplements(primary.supplements, other.supplements)
        merged.customPeptides = union(primary.customPeptides, other.customPeptides)
        merged.favoriteFoodIDs.formUnion(other.favoriteFoodIDs)
        merged.favoriteRecipeIDs.formUnion(other.favoriteRecipeIDs)
        merged.workoutTypeOverrides.merge(other.workoutTypeOverrides) { mine, _ in mine }
        merged.streakFreezeDays = StreakFreezeService.migratingLegacyKeys(
            primary.streakFreezeDays.union(other.streakFreezeDays)
        )
        merged.incompleteDays = primary.incompleteDays.union(other.incompleteDays)
        merged.progressPhotoFilenames += other.progressPhotoFilenames.filter {
            !primary.progressPhotoFilenames.contains($0)
        }

        if other.atlasScore > primary.atlasScore {
            merged.atlasScore = other.atlasScore
            merged.atlasLevel = other.atlasLevel
            merged.momentumAwardedToday = other.momentumAwardedToday
            merged.lastMomentumAwardDay = other.lastMomentumAwardDay
        }
        merged.momentumHistory = union(primary.momentumHistory, other.momentumHistory).sorted { $0.date < $1.date }

        mergeMeals(from: other, into: &merged, primary: primary)
        return merged
    }

    /// The newer row's chosen parts, with the met days of both: a day
    /// met on either copy stays in the total.
    private static func mergeMinimumDay(_ primary: MinimumDay?, _ other: MinimumDay?) -> MinimumDay? {
        guard var merged = primary ?? other else { return nil }
        merged.metDayKeys = (primary?.metDayKeys ?? []).union(other?.metDayKeys ?? [])
        return merged
    }

    /// The toggles are adopted together, and only while every one of them
    /// is still a fresh install's: "off" alone can't tell a default from
    /// a choice.
    private static func adoptSettings(from other: UserProfile, into merged: inout UserProfile) {
        let fresh = UserProfile.fresh
        if merged.bodyMetrics == fresh.bodyMetrics { merged.bodyMetrics = other.bodyMetrics }
        if merged.biologyConfig == fresh.biologyConfig { merged.biologyConfig = other.biologyConfig }
        if merged.todayLayout == fresh.todayLayout { merged.todayLayout = other.todayLayout }
        if merged.hapticFeedbackEnabled == fresh.hapticFeedbackEnabled,
           merged.doseRemindersEnabled == fresh.doseRemindersEnabled,
           merged.biometricLockEnabled == fresh.biometricLockEnabled,
           merged.weeklySummaryEnabled == fresh.weeklySummaryEnabled {
            merged.hapticFeedbackEnabled = other.hapticFeedbackEnabled
            merged.doseRemindersEnabled = other.doseRemindersEnabled
            merged.biometricLockEnabled = other.biometricLockEnabled
            merged.weeklySummaryEnabled = other.weeklySummaryEnabled
        }
        merged.emailSubscription = merged.emailSubscription ?? other.emailSubscription
        merged.lastKnownTimezoneIdentifier = merged.lastKnownTimezoneIdentifier ?? other.lastKnownTimezoneIdentifier
    }

    /// Meals the other row alone holds join the diary. A day only the
    /// other row has keeps its whole bucket; a day both rows have gains
    /// just those meals' macros, so nothing is counted twice, plus the
    /// other row's water, which has no per-glass record to match on
    /// (an identical bucket is the same day twice and adds nothing).
    private static func mergeMeals(from other: UserProfile, into merged: inout UserProfile, primary: UserProfile) {
        let known = Set(primary.mealHistory.map(\.id))
        let otherOnly = other.mealHistory.filter { !known.contains($0.id) }
        merged.mealHistory = (primary.mealHistory + otherOnly).sorted { $0.date < $1.date }
        // Rows sharing a meal are copies of one history (a backup restored
        // on two devices), so their water is the same water: the larger
        // total stays rather than the sum.
        let copies = otherOnly.count < other.mealHistory.count
        for (key, bucket) in other.dailyConsumption {
            guard let own = primary.dailyConsumption[key] else {
                merged.dailyConsumption[key] = bucket
                continue
            }
            guard own != bucket else { continue }
            let water = copies ? max(0, bucket.waterFluidOunces - own.waterFluidOunces) : bucket.waterFluidOunces
            merged.dailyConsumption[key]?.addWater(fluidOunces: water)
        }
        for entry in otherOnly
        where primary.dailyConsumption[LifestyleDataLogic.consumptionKey(for: entry.date)] != nil {
            LifestyleDataLogic.logMeal(
                into: &merged,
                calories: entry.calories,
                proteinG: entry.proteinG,
                carbsG: entry.carbsG,
                fatG: entry.fatG,
                date: entry.date
            )
        }
    }

    // MARK: - Concurrent edits to one row

    /// True when this device changed, since `baseline`, anything a save
    /// writes as a whole column holding more than one fact: the meal
    /// diary, a record list, or a field in the shared residual blob.
    static func needsRebase(from baseline: UserProfile, to local: UserProfile) -> Bool {
        mealsChanged(from: baseline, to: local)
            || recordLists.contains { $0.changed(baseline, local) }
            || blobFields.contains { $0.changed(baseline, local) }
    }

    /// Replays this device's edits since `baseline` onto `remote`, the
    /// row as the store holds it now: meals as `rebasingMeals` does,
    /// record lists by id (adds, edits and deletes), and each residual
    /// blob field this device left alone taken from `remote`. Otherwise
    /// a column written here would replace whatever another device
    /// changed in it since this device last read the row.
    static func rebasing(local: UserProfile, baseline: UserProfile, remote: UserProfile) -> UserProfile {
        var merged = rebasingMeals(local: local, baseline: baseline, remote: remote)
        for list in recordLists { list.rebase(&merged, baseline, remote) }
        for field in blobFields { field.rebase(&merged, baseline, remote) }
        merged.weightHistory.sort { $0.date < $1.date }
        merged.outcomeHistory.sort { $0.date < $1.date }
        return merged
    }

    private struct RecordList {
        let changed: (UserProfile, UserProfile) -> Bool
        let rebase: (inout UserProfile, UserProfile, UserProfile) -> Void

        static func of<Record: Identifiable & Equatable>(_ keyPath: WritableKeyPath<UserProfile, [Record]>) -> RecordList {
            RecordList(
                changed: { $0[keyPath: keyPath] != $1[keyPath: keyPath] },
                rebase: { merged, baseline, remote in
                    merged[keyPath: keyPath] = ProfileMergeEngine.rebasingRecords(
                        local: merged[keyPath: keyPath],
                        baseline: baseline[keyPath: keyPath],
                        remote: remote[keyPath: keyPath]
                    )
                }
            )
        }

        /// Like `.of(\.supplements)`, but a supplement both devices
        /// touched keeps the days the other device checked or unchecked:
        /// this device's day changes are replayed onto `remote`'s days.
        static var supplements: RecordList {
            RecordList(
                changed: { $0.supplements != $1.supplements },
                rebase: { merged, baseline, remote in
                    let local = merged.supplements
                    let baseByID = Dictionary(baseline.supplements.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    let remoteByID = Dictionary(remote.supplements.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    let rebased = ProfileMergeEngine.rebasingRecords(local: local, baseline: baseline.supplements, remote: remote.supplements)
                    merged.supplements = rebased.map { (supplement: Supplement) -> Supplement in
                        guard let theirs = remoteByID[supplement.id], let base = baseByID[supplement.id],
                              let mine = local.first(where: { $0.id == supplement.id }) else { return supplement }
                        let added = Set(mine.takenDays).subtracting(base.takenDays)
                        let removed = Set(base.takenDays).subtracting(mine.takenDays)
                        var copy = supplement
                        copy.takenDays = Set(theirs.takenDays).union(added).subtracting(removed).sorted()
                        return copy
                    }
                }
            )
        }
    }

    private struct BlobField {
        let changed: (UserProfile, UserProfile) -> Bool
        /// (merged, baseline, remote): `merged` still holds this device's value.
        let rebase: (inout UserProfile, UserProfile, UserProfile) -> Void

        /// Taken from `remote` unless this device changed it.
        static func of<Value: Equatable>(_ keyPath: WritableKeyPath<UserProfile, Value>) -> BlobField {
            BlobField(
                changed: { $0[keyPath: keyPath] != $1[keyPath: keyPath] },
                rebase: { merged, baseline, remote in
                    guard merged[keyPath: keyPath] == baseline[keyPath: keyPath] else { return }
                    merged[keyPath: keyPath] = remote[keyPath: keyPath]
                }
            )
        }

        /// The minimum day: met days from both copies (a met day is never
        /// lost), the chosen parts and own part taken from `remote` unless
        /// this device changed them. Recording a day alone doesn't count as choosing
        /// parts, so it can't overwrite a choice made elsewhere.
        static var minimumDay: BlobField {
            BlobField(
                changed: { $0.minimumDay != $1.minimumDay },
                rebase: { merged, baseline, remote in
                    let local = merged.minimumDay
                    guard local != nil || remote.minimumDay != nil else { return }
                    let localChoice = local ?? .default
                    let base = baseline.minimumDay ?? .default
                    let choseHere = localChoice.parts != base.parts || localChoice.ownPart != base.ownPart
                    let chosen = choseHere ? localChoice : (remote.minimumDay ?? .default)
                    merged.minimumDay = MinimumDay(
                        parts: chosen.parts,
                        metDayKeys: (local?.metDayKeys ?? []).union(remote.minimumDay?.metDayKeys ?? []),
                        ownPart: chosen.ownPart
                    )
                }
            )
        }

        /// The training period: taken from `remote` unless this device
        /// changed it, else the newer plan wins and keeps the other's waist
        /// tick for the same start day (`mergeProgram`).
        static var program: BlobField {
            BlobField(
                changed: { $0.program != $1.program },
                rebase: { merged, baseline, remote in
                    merged.program = merged.program == baseline.program
                        ? remote.program
                        : ProfileMergeEngine.mergeProgram(merged.program, remote.program)
                }
            )
        }

        /// The diet phase carries its own timestamp, so the newer one wins
        /// whichever device changed it. When both devices picked a pace and
        /// the remote one wins, its targets come along, so the saved
        /// calories match the saved pace.
        static var dietPhase: BlobField {
            BlobField(
                changed: { $0.dietPhase != $1.dietPhase },
                rebase: { merged, baseline, remote in
                    let winner = ProfileMergeEngine.newerDietPhase(merged.dietPhase, remote.dietPhase)
                    let bothChanged = merged.dietPhase != baseline.dietPhase && remote.dietPhase != baseline.dietPhase
                    if bothChanged, winner == remote.dietPhase, winner != merged.dietPhase {
                        merged.nutritionTargets = remote.nutritionTargets
                        merged.adaptiveTargets = remote.adaptiveTargets
                    }
                    merged.dietPhase = winner
                }
            )
        }

        /// The work hours carry their own timestamp: the newer one wins
        /// whichever device changed them.
        static var workSchedule: BlobField {
            BlobField(
                changed: { $0.workSchedule != $1.workSchedule },
                rebase: { merged, _, remote in
                    merged.workSchedule = ProfileMergeEngine.newerWorkSchedule(merged.workSchedule, remote.workSchedule)
                }
            )
        }

        /// The health facts carry their own timestamp: the newer set wins.
        static var healthFacts: BlobField {
            BlobField(
                changed: { $0.healthFacts != $1.healthFacts },
                rebase: { merged, _, remote in
                    merged.healthFacts = ProfileMergeEngine.newerHealthFacts(merged.healthFacts, remote.healthFacts)
                }
            )
        }

        /// The pause carries its own timestamp: the newer one wins, so an
        /// early end on one phone isn't undone by the other's copy.
        static var routinePause: BlobField {
            BlobField(
                changed: { $0.routinePause != $1.routinePause },
                rebase: { merged, _, remote in
                    merged.routinePause = ProfileMergeEngine.newerRoutinePause(merged.routinePause, remote.routinePause)
                }
            )
        }

        /// A set of ids (favourites): this device's adds and removals since
        /// `baseline` replayed onto `remote`, so two devices hearting
        /// different things both keep theirs.
        static func idSet(_ keyPath: WritableKeyPath<UserProfile, Set<String>>) -> BlobField {
            BlobField(
                changed: { $0[keyPath: keyPath] != $1[keyPath: keyPath] },
                rebase: { merged, baseline, remote in
                    let local = merged[keyPath: keyPath]
                    let base = baseline[keyPath: keyPath]
                    merged[keyPath: keyPath] = remote[keyPath: keyPath]
                        .union(local.subtracting(base))
                        .subtracting(base.subtracting(local))
                }
            )
        }

        /// A dictionary (workout type picks): this device's added, changed
        /// and removed keys since `baseline` replayed onto `remote`, so two
        /// devices picking types for different workouts both keep theirs.
        static func keyed(_ keyPath: WritableKeyPath<UserProfile, [String: String]>) -> BlobField {
            BlobField(
                changed: { $0[keyPath: keyPath] != $1[keyPath: keyPath] },
                rebase: { merged, baseline, remote in
                    let local = merged[keyPath: keyPath]
                    let base = baseline[keyPath: keyPath]
                    var rebased = remote[keyPath: keyPath]
                    for key in Set(local.keys).union(base.keys) where local[key] != base[key] {
                        rebased[key] = local[key]
                    }
                    merged[keyPath: keyPath] = rebased
                }
            )
        }

        /// An ordered list of unique ids (progress photos), rebased like
        /// `idSet`: `remote`'s order kept, this device's adds appended.
        static func idList(_ keyPath: WritableKeyPath<UserProfile, [String]>) -> BlobField {
            BlobField(
                changed: { $0[keyPath: keyPath] != $1[keyPath: keyPath] },
                rebase: { merged, baseline, remote in
                    let local = merged[keyPath: keyPath]
                    let base = Set(baseline[keyPath: keyPath])
                    let removed = base.subtracting(local)
                    let kept = remote[keyPath: keyPath].filter { !removed.contains($0) }
                    let keptSet = Set(kept)
                    merged[keyPath: keyPath] = kept + local.filter { !base.contains($0) && !keptSet.contains($0) }
                }
            )
        }
    }

    /// The phase changed last, from whichever device; a tie keeps `mine`.
    static func newerDietPhase(_ mine: DietPhase?, _ theirs: DietPhase?) -> DietPhase? {
        guard let mine, let theirs else { return mine ?? theirs }
        return theirs.updatedAt > mine.updatedAt ? theirs : mine
    }

    /// The facts changed last, from whichever device; a tie keeps `mine`.
    static func newerHealthFacts(_ mine: HealthFacts?, _ theirs: HealthFacts?) -> HealthFacts? {
        guard let mine, let theirs else { return mine ?? theirs }
        return theirs.updatedAt > mine.updatedAt ? theirs : mine
    }

    /// The pause changed last, from whichever device; a tie keeps `mine`.
    static func newerRoutinePause(_ mine: RoutinePause?, _ theirs: RoutinePause?) -> RoutinePause? {
        guard let mine, let theirs else { return mine ?? theirs }
        return theirs.updatedAt > mine.updatedAt ? theirs : mine
    }

    /// The schedule changed last, from whichever device; a tie keeps `mine`.
    static func newerWorkSchedule(_ mine: WorkSchedule?, _ theirs: WorkSchedule?) -> WorkSchedule? {
        guard let mine, let theirs else { return mine ?? theirs }
        return theirs.updatedAt > mine.updatedAt ? theirs : mine
    }

    /// The newer goal-date choice wins, a cleared date included. Rows
    /// that predate the timestamp keep the old first-non-nil rule.
    static func mergeGoalDate(from other: UserProfile, into merged: inout UserProfile) {
        guard let theirs = other.goalDateUpdatedAt else {
            if merged.goalDateUpdatedAt == nil { merged.goalDate = merged.goalDate ?? other.goalDate }
            return
        }
        if let mine = merged.goalDateUpdatedAt, mine >= theirs { return }
        merged.goalDate = other.goalDate
        merged.goalDateUpdatedAt = theirs
    }

    /// The newer plan wins, keeping a waist tick the other device saved
    /// for the same day 1.
    static func mergeProgram(_ mine: ProgramPlan?, _ theirs: ProgramPlan?) -> ProgramPlan? {
        guard let mine, let theirs else { return mine ?? theirs }
        var (newer, older) = mine.updatedAt >= theirs.updatedAt ? (mine, theirs) : (theirs, mine)
        if !newer.waistLogged, older.waistLogged, older.startDay == newer.startDay {
            newer.waistLoggedDay = older.waistLoggedDay
        }
        return newer
    }

    private static var recordLists: [RecordList] {
        [
            .of(\.habits), .of(\.habitEntries), .of(\.lifeReminders), .of(\.personalGoals), .of(\.personalGoalLogs),
            .of(\.weightHistory), .of(\.labHistory),
            .of(\.outcomeHistory), .of(\.customFoods), .of(\.recipes), .of(\.protocolNotes),
            .of(\.workoutHistory), .of(\.customPeptides), .supplements,
        ]
    }

    /// Fields written as part of a column shared with other facts: the
    /// food library's favourites and what `ProfileExtension.residual`
    /// packs into one blob.
    private static var blobFields: [BlobField] {
        [
            .idSet(\.favoriteFoodIDs), .idSet(\.favoriteRecipeIDs),
            .of(\.nutritionTargets), .of(\.checklistGoals), .of(\.adaptiveTargets),
            .of(\.emailSubscription), .idList(\.progressPhotoFilenames),
            .of(\.healthKitNutritionEnabled), .of(\.workoutLegacyMigrationCompleted),
            .of(\.lastKnownTimezoneIdentifier), .idSet(\.streakFreezeDays), .idSet(\.incompleteDays), .of(\.biologyConfig),
            .of(\.todayLayout), .of(\.trainingPreferences), .of(\.weeklySummaryEnabled),
            .of(\.weeklySummaryOptInConfirmed), .of(\.goalDate), .of(\.goalDateUpdatedAt),
            .keyed(\.workoutTypeOverrides),
            .minimumDay, .program, .dietPhase, .workSchedule, .healthFacts, .routinePause,
        ]
    }

    /// `remote`'s records with this device's adds, edits and deletes
    /// since `baseline` applied, in `remote`'s order with new ones last.
    private static func rebasingRecords<Record: Identifiable & Equatable>(
        local: [Record], baseline: [Record], remote: [Record]
    ) -> [Record] {
        let baseByID = Dictionary(baseline.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let localIDs = Set(local.map(\.id))
        var records = remote.filter { baseByID[$0.id] == nil || localIDs.contains($0.id) }
        var indexByID = Dictionary(records.indices.map { (records[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        for record in local where baseByID[record.id] != record {
            if let index = indexByID[record.id] {
                records[index] = record
            } else {
                indexByID[record.id] = records.count
                records.append(record)
            }
        }
        return records
    }

    /// True when this device changed the meal diary since `baseline`.
    static func mealsChanged(from baseline: UserProfile, to local: UserProfile) -> Bool {
        local.mealHistory != baseline.mealHistory || local.dailyConsumption != baseline.dailyConsumption
    }

    /// Replays this device's meal edits since `baseline` on top of the
    /// diary another device synced into the store meanwhile, instead of
    /// letting the whole meals column overwrite it. Meals added, edited
    /// or deleted here are applied to `remote`'s list; each day's totals
    /// move by exactly what changed here.
    static func rebasingMeals(local: UserProfile, baseline: UserProfile, remote: UserProfile) -> UserProfile {
        guard mealsChanged(from: baseline, to: remote) else { return local }
        let baseByID = Dictionary(baseline.mealHistory.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let localIDs = Set(local.mealHistory.map(\.id))
        var meals = remote.mealHistory.filter { baseByID[$0.id] == nil || localIDs.contains($0.id) }
        for entry in local.mealHistory where baseByID[entry.id] != entry {
            if let index = meals.firstIndex(where: { $0.id == entry.id }) {
                meals[index] = entry
            } else {
                meals.append(entry)
            }
        }

        var merged = local
        merged.mealHistory = meals.sorted { $0.date < $1.date }
        merged.dailyConsumption = remote.dailyConsumption
        let days = Set(local.dailyConsumption.keys).union(baseline.dailyConsumption.keys)
        for key in days {
            let mine = local.dailyConsumption[key]
            let base = baseline.dailyConsumption[key]
            guard mine != base, let day = (mine ?? base)?.date else { continue }
            let zero = DailyConsumption.empty(on: day)
            let change = (mine: mine ?? zero, base: base ?? zero)
            var bucket = remote.dailyConsumption[key] ?? zero
            bucket.caloriesKcal = max(0, bucket.caloriesKcal + change.mine.caloriesKcal - change.base.caloriesKcal)
            bucket.proteinG = max(0, bucket.proteinG + change.mine.proteinG - change.base.proteinG)
            bucket.carbsG = max(0, bucket.carbsG + change.mine.carbsG - change.base.carbsG)
            bucket.fatG = max(0, bucket.fatG + change.mine.fatG - change.base.fatG)
            bucket.addWater(fluidOunces: change.mine.waterFluidOunces - change.base.waterFluidOunces)
            merged.dailyConsumption[key] = bucket
        }
        return merged
    }

    // MARK: - Helpers

    /// Check-ins carry random ids, so both rows checking one habit on one
    /// day would otherwise leave two entries; the larger count stays.
    private static func mergeHabitEntries(_ primary: [HabitEntry], _ other: [HabitEntry]) -> [HabitEntry] {
        struct HabitDay: Hashable { let habitId: UUID; let day: Date }
        let calendar = Calendar.current
        func key(_ entry: HabitEntry) -> HabitDay {
            HabitDay(habitId: entry.habitId, day: calendar.startOfDay(for: entry.date))
        }
        var merged = primary
        var indexByKey = Dictionary(primary.indices.map { (key(primary[$0]), $0) }, uniquingKeysWith: { first, _ in first })
        for entry in other {
            if let index = indexByKey[key(entry)] {
                // The larger count stays with the target it was logged against.
                if entry.value > merged[index].value {
                    merged[index].value = entry.value
                    merged[index].target = entry.target
                    merged[index].loggedAt = entry.loggedAt ?? merged[index].loggedAt
                    merged[index].short = entry.short
                    merged[index].skipped = entry.skipped
                } else if merged[index].value <= 0 {
                    // Nothing logged on either side: a "Not today" from
                    // the other device still stands.
                    merged[index].skipped = merged[index].skipped ?? entry.skipped
                }
                merged[index].target = merged[index].target ?? entry.target
                merged[index].loggedAt = merged[index].loggedAt ?? entry.loggedAt
            } else {
                indexByKey[key(entry)] = merged.count
                merged.append(entry)
            }
        }
        return merged
    }

    /// A supplement both rows hold keeps the primary's settings and the
    /// days either row checked it off.
    private static func mergeSupplements(_ primary: [Supplement], _ other: [Supplement]) -> [Supplement] {
        let otherByID = Dictionary(other.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let merged = primary.map { (supplement: Supplement) -> Supplement in
            guard let theirs = otherByID[supplement.id] else { return supplement }
            var copy = supplement
            copy.takenDays = Set(supplement.takenDays).union(theirs.takenDays).sorted()
            return copy
        }
        return union(merged, other)
    }

    /// One outcome check-in per day; the more recently edited one stays.
    private static func mergeOutcomes(_ primary: [OutcomeEntry], _ other: [OutcomeEntry]) -> [OutcomeEntry] {
        let calendar = Calendar.current
        var merged = primary
        var indexByDay = Dictionary(primary.indices.map { (calendar.startOfDay(for: primary[$0].date), $0) },
                                    uniquingKeysWith: { first, _ in first })
        for entry in other {
            let day = calendar.startOfDay(for: entry.date)
            if let index = indexByDay[day] {
                if entry.id != merged[index].id, entry.updatedAt > merged[index].updatedAt { merged[index] = entry }
            } else {
                indexByDay[day] = merged.count
                merged.append(entry)
            }
        }
        return merged.sorted { $0.date < $1.date }
    }

    /// Unioned by id like habits, but a reminder both copies hold keeps
    /// the later edit: ticking it off moves its due date, and the copy
    /// that still rings for the old date must not win.
    static func mergeLifeReminders(_ primary: [LifeReminder], _ other: [LifeReminder]) -> [LifeReminder] {
        let otherByID = Dictionary(other.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = primary.map { mine in
            guard let theirs = otherByID[mine.id], theirs.updatedAt > mine.updatedAt else { return mine }
            return theirs
        }
        return union(kept, other)
    }

    /// Unioned by id, and a goal both copies hold keeps the later edit, so
    /// a pause or a new target made on one device isn't undone by the other.
    static func mergePersonalGoals(_ primary: [PersonalGoal], _ other: [PersonalGoal]) -> [PersonalGoal] {
        let otherByID = Dictionary(other.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = primary.map { mine in
            guard let theirs = otherByID[mine.id], theirs.updatedAt > mine.updatedAt else { return mine }
            return theirs
        }
        return union(kept, other)
    }

    private static func union<T: Identifiable>(_ primary: [T], _ other: [T]) -> [T] {
        let known = Set(primary.map(\.id))
        return primary + other.filter { !known.contains($0.id) }
    }
}
