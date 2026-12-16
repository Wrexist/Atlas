import Foundation
@preconcurrency import HealthKit

extension Notification.Name {
    /// Posted on the main actor when Health gains steps, sleep, HRV or
    /// resting heart rate samples while Atlas runs — the Watch syncing last
    /// night's sleep after Today has opened, say.
    static let healthSamplesDidChange = Notification.Name("atlas.healthKit.samplesDidChange")
}

/// Read/write bridge to Apple Health. Every accessor queries HealthKit
/// on demand — the service holds no cached state, so callers get fresh
/// numbers and nothing observes it.
@MainActor
final class HealthKitService {
    static let shared = HealthKitService()

    private let store = HKHealthStore()
    private let availability: () -> Bool
    /// Live for the rest of the process once started.
    private var observerQueries: [HKObserverQuery] = []
    /// The Activity rings widget's observer, live for the rest of the process.
    private var activityObserver: HKObserverQuery?
    private var pendingChangePost: Task<Void, Never>?
    /// Today, the Watch push, workout readiness and Biology all ask for
    /// last night's vitals at launch; one read of 30 days of samples serves them.
    private var nightlyVitalsCache: (day: Date, loaded: Date, task: Task<NightlyVitalsEngine.Summary?, Never>)?
    /// Effort scores of workouts that ended over a day ago, by workout:
    /// Biology reads two months of workouts on every visit, and their
    /// ratings rarely change once the day is over. A nil value is a
    /// settled workout with no rating.
    private var settledEfforts: [UUID: Double?] = [:]
    /// Each observer query fires once as it starts, with nothing new.
    private var observingSince: Date?
    private static let initialFireSeconds: TimeInterval = 2
    /// A Watch sync lands as a burst of callbacks, one per type and batch;
    /// they become one notification this long after the first.
    private static let changeCoalesceSeconds = 5

    /// `availability` is injectable so tests can exercise the
    /// unavailable path on a simulator, where HealthKit reports
    /// available.
    init(availability: @escaping () -> Bool = HKHealthStore.isHealthDataAvailable) {
        self.availability = availability
    }

    var isAvailable: Bool {
        availability()
    }

    /// Exactly the types the app reads back: HRV and resting heart rate
    /// (Recovery, Biological Age, correlations), VO2 max (Biological Age),
    /// steps (the home health summary and Biological Age), sleep,
    /// sleeping wrist temperature (the Biology sleep card), and breathing
    /// rate, blood oxygen and breathing disturbances (Biology's
    /// last-night vitals), time in daylight (the sleep card's rhythm),
    /// heart rate recovery and walking heart rate (Heart and fitness),
    /// workout effort, rated and estimated (Training load), State of
    /// Mind (moods logged in Health fill the journal's empty days),
    /// caffeine other apps log (the Energy ring), and for stress the
    /// beat-to-beat series behind each HRV reading (RMSSD) and mindful
    /// sessions (their HRV readings are left out).
    /// Asking for a type we never query is an App Review liability and
    /// costs the user a permission row they get nothing for. Computed, not
    /// a `static let`, because `HKObjectType` is non-Sendable.
    private var biologyReadTypes: Set<HKObjectType> {
        [
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.vo2Max),
            HKQuantityType(.stepCount),
            HKCategoryType(.sleepAnalysis),
            HKQuantityType(.appleSleepingWristTemperature),
            HKQuantityType(.respiratoryRate),
            HKQuantityType(.oxygenSaturation),
            HKQuantityType(.appleSleepingBreathingDisturbances),
            HKQuantityType(.timeInDaylight),
            HKQuantityType(.heartRateRecoveryOneMinute),
            HKQuantityType(.walkingHeartRateAverage),
            HKObjectType.activitySummaryType(),
            HKQuantityType(.workoutEffortScore),
            HKQuantityType(.estimatedWorkoutEffortScore),
            HKObjectType.stateOfMindType(),
            HKSeriesType.heartbeat(),
            HKCategoryType(.mindfulSession),
            HKQuantityType(.dietaryCaffeine),
            HKQuantityType(.numberOfAlcoholicBeverages),
            // Read-only here so a smart scale's readings feed the body
            // curves before the user logs one by hand; writing still asks
            // separately, the first time they save a measurement.
            HKQuantityType(.bodyFatPercentage),
            HKQuantityType(.waistCircumference),
        ]
    }

    /// Workouts other apps record (Apple Watch, Strava, Garmin) for the
    /// training history, plus the quantities their statistics carry —
    /// HealthKit only fills a workout's statistics for types the app may
    /// read.
    private var workoutReadTypes: Set<HKObjectType> {
        var types: Set<HKObjectType> = [
            HKWorkoutType.workoutType(),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.heartRate),
            HKQuantityType(.underwaterDepth),
            HKQuantityType(.waterTemperature),
        ]
        for identifier in Self.workoutDistanceTypes {
            types.insert(HKQuantityType(identifier))
        }
        return types
    }

    /// Distance types a workout's distance is read from, in order.
    private static let workoutDistanceTypes: [HKQuantityTypeIdentifier] = [
        .distanceWalkingRunning,
        .distanceCycling,
        .distanceSwimming,
    ]

    private var readTypes: Set<HKObjectType> {
        biologyReadTypes.union(workoutReadTypes)
    }

    /// The types Today, Biology and the Watch glance re-read on change,
    /// plus the once-a-night vitals that can sync after the sleep itself.
    /// Not breathing rate or blood oxygen: Apple Watch also measures them
    /// through the day and would refresh everything for a daytime reading.
    /// Not steps: Today already ticks those, and a walk would refresh
    /// everything every few minutes. Workouts: rare, and a Watch-only
    /// gym workout quiets today's workout reminder. State of Mind: rare,
    /// and a mood logged on the Watch should reach the open journal.
    private var observedSampleTypes: [HKSampleType] {
        [
            HKWorkoutType.workoutType(),
            HKCategoryType(.sleepAnalysis),
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.appleSleepingWristTemperature),
            HKQuantityType(.appleSleepingBreathingDisturbances),
            HKObjectType.stateOfMindType(),
        ]
    }

    /// Posts `.healthSamplesDidChange` whenever those types change.
    /// Idempotent. Foreground-scoped: these observers don't enable
    /// background delivery, since activation re-reads everything anyway.
    /// Background wakes are `observeActivityInBackground`'s job.
    func startObservingSampleChanges() {
        guard isAvailable, observerQueries.isEmpty else { return }
        observingSince = Date()
        observerQueries = observedSampleTypes.map(Self.makeObserverQuery(for:))
        for query in observerQueries {
            store.execute(query)
        }
    }

    /// Built outside the main actor: HealthKit calls the handler on its
    /// own queue.
    nonisolated private static func makeObserverQuery(for type: HKSampleType) -> HKObserverQuery {
        HKObserverQuery(sampleType: type, predicate: nil) { _, completionHandler, error in
            completionHandler()
            guard error == nil else { return }
            Task { @MainActor in
                HealthKitService.shared.coalesceSampleChange()
            }
        }
    }

    private func coalesceSampleChange() {
        if let observingSince, Date().timeIntervalSince(observingSince) < Self.initialFireSeconds { return }
        guard pendingChangePost == nil else { return }
        pendingChangePost = Task {
            try? await Task.sleep(for: .seconds(Self.changeCoalesceSeconds))
            self.pendingChangePost = nil
            self.nightlyVitalsCache = nil
            NotificationCenter.default.post(name: .healthSamplesDidChange, object: nil)
        }
    }

    func requestAuthorization() async -> Bool {
        guard isAvailable else { return false }

        do {
            try await store.requestAuthorization(toShare: [], read: readTypes)
            return true
        } catch {
            AppLog.healthKit.error("Authorization request failed: \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    /// True when at least one Biology read type has never been put to the
    /// user — the case for someone who connected Health before VO2 max
    /// joined. HealthKit only shows its sheet for undetermined types, so
    /// this is the honest test for whether asking again does anything.
    func hasUnrequestedReadTypes() async -> Bool {
        guard isAvailable else { return false }
        return await requestStatus(read: biologyReadTypes) == .shouldRequest
    }

    /// The same test for workout reads, which joined after Health could
    /// already be connected. `requestAuthorization()` then asks only for
    /// them.
    func hasUnrequestedWorkoutReadTypes() async -> Bool {
        guard isAvailable else { return false }
        return await requestStatus(read: workoutReadTypes) == .shouldRequest
    }

    /// True when this device has already put Health's read sheet to the
    /// user for at least one read type — the sign that Health was
    /// connected here rather than on another device of the account.
    func hasRequestedReadAuthorization() async -> Bool {
        guard isAvailable else { return false }
        for type in readTypes {
            if await requestStatus(read: Self.readGroup(type)) == .unnecessary { return true }
        }
        return false
    }

    /// A type plus the type HealthKit requires beside it. Asking about a
    /// heartbeat series without HRV raises an Objective-C exception, which
    /// Swift can't catch, so the series always travels with HRV.
    static func readGroup(_ type: HKObjectType) -> Set<HKObjectType> {
        type == HKSeriesType.heartbeat() ? [type, HKQuantityType(.heartRateVariabilitySDNN)] : [type]
    }

    private func requestStatus(read types: Set<HKObjectType>) async -> HKAuthorizationRequestStatus {
        await withCheckedContinuation { continuation in
            // `@Sendable` keeps the closure nonisolated: HealthKit calls it
            // on its own queue, and an inferred main-actor closure would
            // trap there under Swift 6.
            store.getRequestStatusForAuthorization(toShare: [], read: types) { @Sendable status, error in
                continuation.resume(returning: error == nil ? status : .unknown)
            }
        }
    }

    /// Whether any read type has a sample in the last `days` days. A
    /// denied read looks exactly like no data, so this is the only way
    /// to tell a connection that can see nothing. A failed query counts
    /// as visible rather than raising a false alarm.
    func hasReadableData(days: Int) async -> Bool {
        guard isAvailable else { return false }
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -days, to: end) ?? end
        let window = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(
            predicates: readTypes.compactMap { $0 as? HKSampleType }.map {
                HKSamplePredicate<HKSample>.sample(type: $0, predicate: window)
            },
            sortDescriptors: [],
            limit: 1
        )
        do {
            return try await !descriptor.result(for: store).isEmpty
        } catch {
            AppLog.healthKit.error("Readable-data probe failed: \(error.localizedDescription, privacy: .private)")
            return true
        }
    }

    // MARK: - Nutrition write authorization

    /// HK quantity types we write when the user opts in. Kept as a
    /// computed property (not a static let) because `HKQuantityType`
    /// is non-Sendable and a `static let` of a non-Sendable type on a
    /// MainActor-isolated class produces Swift 6 warnings.
    ///
    /// Fiber is left out: `writeMealEntry` doesn't write a fiber sample
    /// (though `MealEntry.fiberG` now exists), and asking for a write
    /// permission the app never uses would be an empty prompt.
    private var nutritionWriteTypes: Set<HKSampleType> {
        [
            HKQuantityType(.dietaryEnergyConsumed),
            HKQuantityType(.dietaryProtein),
            HKQuantityType(.dietaryCarbohydrates),
            HKQuantityType(.dietaryFatTotal),
        ]
    }

    /// Asks Apple Health for write permission on the nutrition types.
    /// Separate from `requestAuthorization()` so the user only gets
    /// the meal-write prompt when they explicitly opt in, not on
    /// every fresh install — matches the Lifesum/MFP pattern where
    /// nutrition sync is a deliberate setting toggle.
    ///
    /// Unlike read access, write access is reported, so this is true
    /// only when the user allowed at least one of the types.
    func requestNutritionWriteAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(
                toShare: nutritionWriteTypes,
                read: []
            )
            return canWriteAny(of: nutritionWriteTypes)
        } catch {
            AppLog.healthKit.error(
                "Nutrition write authorization failed: \(error.localizedDescription, privacy: .private)"
            )
            return false
        }
    }

    /// True once the user has denied every type a write toggle needs,
    /// at its prompt or later in Settings. Undetermined types don't
    /// count: the toggle's own request asks for them.
    var isNutritionWriteDenied: Bool { isWriteDenied(for: nutritionWriteTypes) }
    var isActivityWriteDenied: Bool { isWriteDenied(for: activityWriteTypes) }

    private func isWriteDenied(for types: Set<HKSampleType>) -> Bool {
        isAvailable && types.allSatisfy { store.authorizationStatus(for: $0) == .sharingDenied }
    }

    private func canWriteAny(of types: Set<HKSampleType>) -> Bool {
        types.contains { store.authorizationStatus(for: $0) == .sharingAuthorized }
    }

    // MARK: - Nutrition write

    /// Writes a `MealEntry`'s macros to Apple Health as four quantity
    /// samples (energy, protein, carbs, fat). Each sample's
    /// `HKMetadataKeyExternalUUID` is set to the entry's UUID so the
    /// matching `deleteSamples(forEntryID:)` call can find them again
    /// on undo — without that anchor we'd have to delete by date
    /// range, which would clobber concurrent writes from other apps.
    ///
    /// Silent no-op when HealthKit isn't available, the user denied
    /// write permission, or the entry has zero of every macro. Errors
    /// are logged and swallowed — failing to write to HK shouldn't
    /// block the user's in-app log.
    func writeMealEntry(_ entry: MealEntry) async {
        guard isAvailable else { return }

        // `HKMetadataKeyExternalUUID` anchors the samples back to our
        // `MealEntry.id` so delete-on-undo can target exactly what we
        // wrote. `HKMetadataKeyFoodType` carries the food name into
        // Apple Health's nutrition timeline. `HKMetadataKeyMealType`
        // is intentionally omitted — its public values are documented
        // for workouts (pre/intra/post), not generic nutrition logs.
        // The Health app uses sample time-of-day to bucket meals on
        // its own, so the category is implicitly preserved.
        let baseMetadata: [String: Any] = [
            HKMetadataKeyExternalUUID: entry.id.uuidString,
            HKMetadataKeyFoodType: entry.name,
        ]

        // Write every macro as a sample even when the value is zero —
        // a 0g-protein entry IS information ("this meal had no
        // protein"). Skipping zero samples left Apple Health's daily
        // totals incomplete: a day of three meals all with 0g protein
        // would have no protein sample at all, so the day showed
        // blank instead of "0g" (audit Meals L13). Calories still
        // gate on > 0 because writing a 0-kcal sample would be noise
        // in the Health app's calorie chart.
        var samples: [HKQuantitySample] = []
        if entry.calories > 0 {
            samples.append(makeSample(
                type: .dietaryEnergyConsumed,
                unit: .kilocalorie(),
                value: Double(entry.calories),
                date: entry.date,
                metadata: baseMetadata
            ))
        }
        samples.append(makeSample(
            type: .dietaryProtein,
            unit: .gram(),
            value: Double(entry.proteinG),
            date: entry.date,
            metadata: baseMetadata
        ))
        samples.append(makeSample(
            type: .dietaryCarbohydrates,
            unit: .gram(),
            value: Double(entry.carbsG),
            date: entry.date,
            metadata: baseMetadata
        ))
        samples.append(makeSample(
            type: .dietaryFatTotal,
            unit: .gram(),
            value: Double(entry.fatG),
            date: entry.date,
            metadata: baseMetadata
        ))
        // Fiber not written — see `nutritionWriteTypes`. HealthKit
        // rejects a whole batch holding one type the user didn't allow,
        // so only allowed types are sent.
        samples.removeAll { store.authorizationStatus(for: $0.sampleType) != .sharingAuthorized }
        guard !samples.isEmpty else { return }

        do {
            try await store.save(samples)
        } catch {
            AppLog.healthKit.error(
                "writeMealEntry failed: \(error.localizedDescription, privacy: .private)"
            )
        }
    }

    /// Removes every nutrition sample previously written for the given
    /// `MealEntry.id`. Used by the Undo affordance on the review-
    /// success screen and (eventually) by an explicit meal-history
    /// delete UI.
    ///
    /// Uses the documented `HKMetadataKeyExternalUUID` predicate so we
    /// only touch samples we wrote, never other apps' data. Routine
    /// for the user to deny delete permission (Apple Health asks
    /// separately) — when that happens we log and drop the request.
    /// Returns how many samples were deleted, so a caller can tell whether
    /// Atlas had written any for the entry.
    @discardableResult
    func deleteSamples(forEntryID id: UUID) async -> Int {
        guard isAvailable else { return 0 }

        let predicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeyExternalUUID,
            operatorType: .equalTo,
            value: id.uuidString
        )
        var deleted = 0
        for type in nutritionWriteTypes {
            do {
                deleted += try await store.deleteObjects(of: type, predicate: predicate)
            } catch let hkError as HKError where hkError.code == .errorAuthorizationDenied
                                              || hkError.code == .errorAuthorizationNotDetermined {
                // Permission is per type, so the other types' samples
                // are still deleted.
                AppLog.healthKit.debug(
                    "deleteSamples denied for \(type.identifier, privacy: .public)"
                )
                continue
            } catch {
                AppLog.healthKit.error(
                    "deleteSamples \(type.identifier, privacy: .public) failed: \(error.localizedDescription, privacy: .private)"
                )
            }
        }
        return deleted
    }

    private func makeSample(
        type: HKQuantityTypeIdentifier,
        unit: HKUnit,
        value: Double,
        date: Date,
        metadata: [String: Any]
    ) -> HKQuantitySample {
        HKQuantitySample(
            type: HKQuantityType(type),
            quantity: HKQuantity(unit: unit, doubleValue: value),
            start: date,
            end: date,
            metadata: metadata
        )
    }

    // MARK: - Training & body sync

    /// What the "Sync workouts, weight and water" setting writes. Asked
    /// for on its own, like nutrition, so the prompt only appears when
    /// the user turns that setting on.
    private var activityWriteTypes: Set<HKSampleType> {
        [
            HKWorkoutType.workoutType(),
            HKQuantityType(.bodyMass),
            HKQuantityType(.dietaryWater),
        ]
    }

    /// Write access for workouts, weight and water, plus read access to
    /// weight so weigh-ins from a smart scale reach Atlas.
    func requestActivitySyncAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(
                toShare: activityWriteTypes,
                read: [HKQuantityType(.bodyMass)]
            )
            return canWriteAny(of: activityWriteTypes)
        } catch {
            AppLog.healthKit.error(
                "Activity sync authorization failed: \(error.localizedDescription, privacy: .private)"
            )
            return false
        }
    }

    /// Saves a finished Atlas workout as strength training, tagged with
    /// the session id so deleting it in Atlas removes it from Health.
    func writeWorkout(_ session: WorkoutSession) async {
        guard isAvailable, let end = session.finishedAt else { return }
        do {
            try await Self.saveStrengthWorkout(
                store: store, id: session.id, start: session.startedAt, end: end,
                pauses: session.healthPauseIntervals(end: end)
            )
        } catch {
            AppLog.healthKit.error("writeWorkout failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    func deleteWorkout(id: UUID) async {
        let predicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeyExternalUUID,
            operatorType: .equalTo,
            value: id.uuidString
        )
        await deleteOwnObjects(of: HKWorkoutType.workoutType(), predicate: predicate)
    }

    /// `HKWorkoutBuilder` isn't Sendable, so it is created, driven and
    /// dropped inside one nonisolated call.
    nonisolated private static func saveStrengthWorkout(
        store: HKHealthStore,
        id: UUID,
        start: Date,
        end: Date,
        pauses: [DateInterval]
    ) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        try await builder.beginCollection(at: start)
        try await builder.addMetadata([HKMetadataKeyExternalUUID: id.uuidString])
        // Health subtracts paused stretches from the workout's duration.
        // Best effort: a rejected event still files the workout, as before.
        let events = pauseEvents(pauses, end: end)
        if !events.isEmpty {
            do { try await builder.addWorkoutEvents(events) } catch {
                AppLog.healthKit.error("Workout pause events failed: \(error.localizedDescription, privacy: .private)")
            }
        }
        try await builder.endCollection(at: end)
        _ = try await builder.finishWorkout()
    }

    /// A pause/resume pair per stretch. A stretch running to `end` gets no
    /// resume: the workout ends paused rather than resuming at its end.
    nonisolated private static func pauseEvents(_ pauses: [DateInterval], end: Date) -> [HKWorkoutEvent] {
        pauses.filter { $0.start < end }.flatMap { pause -> [HKWorkoutEvent] in
            let paused = HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: pause.start, duration: 0), metadata: nil)
            guard pause.end < end else { return [paused] }
            let resumed = HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: pause.end, duration: 0), metadata: nil)
            return [paused, resumed]
        }
    }

    /// Mirrors the day's Atlas weigh-in. Atlas keeps one weight per day,
    /// so its earlier sample for that day is replaced, not stacked.
    func writeBodyMass(kg: Double, date: Date) async {
        guard isAvailable else { return }
        await deleteBodyMass(onDayOf: date)
        let sample = makeSample(type: .bodyMass, unit: .gramUnit(with: .kilo), value: kg, date: date, metadata: [:])
        do {
            try await store.save(sample)
        } catch {
            AppLog.healthKit.error("writeBodyMass failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    func deleteBodyMass(onDayOf date: Date) async {
        await deleteOwnObjects(of: HKQuantityType(.bodyMass), predicate: ownSamples(onDayOf: date))
    }

    func writeWater(fluidOunces: Double, date: Date) async {
        guard isAvailable, fluidOunces > 0 else { return }
        let sample = makeSample(type: .dietaryWater, unit: .fluidOunceUS(), value: fluidOunces, date: date, metadata: [:])
        do {
            try await store.save(sample)
        } catch {
            AppLog.healthKit.error("writeWater failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// The Undo of a water quick-add: removes Atlas's newest water sample
    /// of that amount on that day.
    func deleteLatestWater(fluidOunces: Double, onDayOf date: Date) async {
        guard isAvailable else { return }
        let unit = HKUnit.fluidOunceUS()
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.dietaryWater), predicate: ownSamples(onDayOf: date))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]
        )
        do {
            let samples = try await descriptor.result(for: store)
            guard let match = samples.first(where: {
                abs($0.quantity.doubleValue(for: unit) - fluidOunces) < 0.01
            }) else { return }
            try await store.delete(match)
        } catch {
            AppLog.healthKit.error("deleteLatestWater failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// Weigh-ins other apps and scales saved in the last `days` days.
    /// Atlas's own samples are skipped so a sync never reads back what
    /// it wrote.
    func externalWeights(days: Int) async -> [WeightEntry] {
        guard isAvailable else { return [] }
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -days, to: end) ?? end
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(
                type: HKQuantityType(.bodyMass),
                predicate: HKQuery.predicateForSamples(withStart: start, end: end)
            )],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        do {
            let ownBundleID = Bundle.main.bundleIdentifier
            return try await descriptor.result(for: store)
                .filter { $0.sourceRevision.source.bundleIdentifier != ownBundleID }
                .map {
                    // The sample's own id, so a deleted import stays dismissed.
                    WeightEntry(id: $0.uuid, date: $0.startDate, kg: $0.quantity.doubleValue(for: .gramUnit(with: .kilo)))
                }
        } catch {
            AppLog.healthKit.error("externalWeights failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
    }

    /// Workouts other apps and devices saved in the last `days` days,
    /// newest first. Atlas's own strength sessions are skipped so history
    /// doesn't list them twice.
    func externalWorkouts(days: Int) async -> [ImportedCardioWorkout] {
        await externalWorkoutsIfRead(days: days) ?? []
    }

    /// `externalWorkouts`, but nil when Health couldn't be read, so a
    /// caller can tell "no workouts" from "don't know".
    func externalWorkoutsIfRead(days: Int) async -> [ImportedCardioWorkout]? {
        guard isAvailable, days > 0 else { return nil }
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -days, to: end) ?? end
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]
        )
        do {
            let ownBundleID = Bundle.main.bundleIdentifier
            return try await descriptor.result(for: store)
                .filter { $0.sourceRevision.source.bundleIdentifier != ownBundleID }
                .map(Self.importedWorkout)
        } catch {
            AppLog.healthKit.error("externalWorkouts failed: \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }

    private static func importedWorkout(_ workout: HKWorkout) -> ImportedCardioWorkout {
        let distance = workoutDistanceTypes.lazy
            .compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meter()) }
            .first
        let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
            .sumQuantity()?.doubleValue(for: .kilocalorie())
        let heartRate = workout.statistics(for: HKQuantityType(.heartRate))?
            .averageQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        return ImportedCardioWorkout(
            id: workout.uuid,
            activity: CardioActivity(workout.workoutActivityType),
            start: workout.startDate,
            end: workout.endDate,
            duration: workout.duration,
            distanceMeters: distance,
            activeKilocalories: energy,
            averageHeartRate: heartRate,
            sourceName: workout.sourceRevision.source.name
        )
    }

    private func ownSamples(onDayOf date: Date) -> NSPredicate {
        let start = Calendar.current.startOfDay(for: date)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? date
        return NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
            HKQuery.predicateForObjects(from: HKSource.default()),
        ])
    }

    private func deleteOwnObjects(of type: HKObjectType, predicate: NSPredicate) async {
        guard isAvailable else { return }
        do {
            _ = try await store.deleteObjects(of: type, predicate: predicate)
        } catch {
            AppLog.healthKit.debug(
                "deleteObjects \(type.identifier, privacy: .public) failed: \(error.localizedDescription, privacy: .private)"
            )
        }
    }

    // MARK: - Body measurements

    /// The manual Biology rows: body fat, waist, blood pressure and body
    /// temperature. They live in Apple Health rather than in Atlas, so a
    /// smart scale's body fat or a cuff's blood pressure shows up next to
    /// what the user types, and there is no second copy to keep in sync.
    /// Asked for the first time the user logs one, not at connect.
    private var bodyMeasurementTypes: Set<HKSampleType> {
        [
            HKQuantityType(.bodyFatPercentage),
            HKQuantityType(.waistCircumference),
            HKQuantityType(.bloodPressureSystolic),
            HKQuantityType(.bloodPressureDiastolic),
            HKQuantityType(.bodyTemperature),
        ]
    }

    func requestBodyMeasurementAuthorization() async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: bodyMeasurementTypes, read: bodyMeasurementTypes)
            return canWriteAny(of: bodyMeasurementTypes)
        } catch {
            AppLog.healthKit.error(
                "Body measurement authorization failed: \(error.localizedDescription, privacy: .private)"
            )
            return false
        }
    }

    /// True when Health lets Atlas save this biomarker's reading — both
    /// halves, for blood pressure.
    func canWriteBodyMeasurement(_ biomarker: Biomarker) -> Bool {
        let types = bodyMeasurementQuantityTypes(for: biomarker)
        return isAvailable && !types.isEmpty
            && types.allSatisfy { store.authorizationStatus(for: $0) == .sharingAuthorized }
    }

    private func bodyMeasurementQuantityTypes(for biomarker: Biomarker) -> [HKQuantityType] {
        switch biomarker {
        case .bodyFat:          [HKQuantityType(.bodyFatPercentage)]
        case .waist:            [HKQuantityType(.waistCircumference)]
        case .bloodPressure:    [HKQuantityType(.bloodPressureSystolic), HKQuantityType(.bloodPressureDiastolic)]
        case .bodyTemperature:  [HKQuantityType(.bodyTemperature)]
        default:                []
        }
    }

    /// Saves one manual reading in canonical metric (% / cm / mmHg / °C).
    /// `diastolic` is required for blood pressure, which Health stores as
    /// one correlation of two samples. False when the save failed.
    func writeBodyMeasurement(_ biomarker: Biomarker, value: Double, diastolic: Double? = nil, date: Date) async -> Bool {
        guard isAvailable,
              let sample = bodyMeasurementSample(biomarker, value: value, diastolic: diastolic, date: date)
        else { return false }
        do {
            try await store.save(sample)
            return true
        } catch {
            AppLog.healthKit.error("writeBodyMeasurement failed: \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    private func bodyMeasurementSample(_ biomarker: Biomarker, value: Double, diastolic: Double?, date: Date) -> HKSample? {
        switch biomarker {
        case .bodyFat:
            // Health stores body fat as a fraction; Atlas shows percent.
            return makeSample(type: .bodyFatPercentage, unit: .percent(), value: value / 100, date: date, metadata: [:])
        case .waist:
            return makeSample(type: .waistCircumference, unit: .meterUnit(with: .centi), value: value, date: date, metadata: [:])
        case .bodyTemperature:
            return makeSample(type: .bodyTemperature, unit: .degreeCelsius(), value: value, date: date, metadata: [:])
        case .bloodPressure:
            guard let diastolic else { return nil }
            let unit = HKUnit.millimeterOfMercury()
            let readings: Set<HKSample> = [
                makeSample(type: .bloodPressureSystolic, unit: unit, value: value, date: date, metadata: [:]),
                makeSample(type: .bloodPressureDiastolic, unit: unit, value: diastolic, date: date, metadata: [:]),
            ]
            return HKCorrelation(type: HKCorrelationType(.bloodPressure), start: date, end: date, objects: readings)
        default:
            return nil
        }
    }

    /// Body fat per day, in percent (Health's fraction × 100). The day's
    /// last reading, as weight and the body curve take it, so the tile
    /// and the curve agree on a day with two smart-scale readings.
    func dailyBodyFatPercent(days: Int) async -> [(date: Date, value: Double)] {
        await dailyLatest(type: .bodyFatPercentage, unit: .percent(), days: days).map { (date: $0.date, value: $0.value * 100) }
    }

    func dailyWaistCentimeters(days: Int) async -> [(date: Date, value: Double)] {
        await dailyLatest(type: .waistCircumference, unit: .meterUnit(with: .centi), days: days)
    }

    /// Waist or body-fat readings since `start`, in cm / %, for the
    /// Biology curve. Other biomarkers read as empty.
    func bodyCurveReadings(_ biomarker: Biomarker, since start: Date) async -> [BodyCurveEngine.Reading] {
        let end = Date()
        switch biomarker {
        case .waist:
            return await readings(type: .waistCircumference, unit: .meterUnit(with: .centi), from: start, to: end)
                .map { BodyCurveEngine.Reading(date: $0.date, value: $0.value) }
        case .bodyFat:
            return await readings(type: .bodyFatPercentage, unit: .percent(), from: start, to: end)
                .map { BodyCurveEngine.Reading(date: $0.date, value: $0.value * 100) }
        default:
            return []
        }
    }

    func dailyBodyTemperature(days: Int) async -> [(date: Date, value: Double)] {
        await dailyAverage(type: .bodyTemperature, unit: .degreeCelsius(), days: days)
    }

    func dailyBloodPressureSystolic(days: Int) async -> [(date: Date, value: Double)] {
        await dailyAverage(type: .bloodPressureSystolic, unit: .millimeterOfMercury(), days: days)
    }

    func dailyBloodPressureDiastolic(days: Int) async -> [(date: Date, value: Double)] {
        await dailyAverage(type: .bloodPressureDiastolic, unit: .millimeterOfMercury(), days: days)
    }

    private func dailyAverage(type: HKQuantityTypeIdentifier, unit: HKUnit, days: Int) async -> [(date: Date, value: Double)] {
        await dailyQuantity(type: type, unit: unit, days: days, options: .discreteAverage, extract: { $0.averageQuantity() })
    }

    private func dailyLatest(type: HKQuantityTypeIdentifier, unit: HKUnit, days: Int) async -> [(date: Date, value: Double)] {
        await dailyQuantity(type: type, unit: unit, days: days, options: .mostRecent, extract: { $0.mostRecentQuantity() })
    }

    // MARK: - Nightly vitals summary

    /// How long one read of last night's vitals is reused. New samples
    /// clear it sooner (see the change observer).
    private static let nightlyVitalsReuse: TimeInterval = 10 * 60

    /// The newest night from Apple Health, or nil when no vital has a
    /// reading from last night or the one before. Callers at the same
    /// moment share one read.
    func nightlyVitals(now: Date = .now) async -> NightlyVitalsEngine.Summary? {
        let day = Calendar.current.startOfDay(for: now)
        if let cache = nightlyVitalsCache, cache.day == day, now.timeIntervalSince(cache.loaded) < Self.nightlyVitalsReuse {
            return await cache.task.value
        }
        let task = Task { await self.loadNightlyVitals(now: now) }
        nightlyVitalsCache = (day, now, task)
        return await task.value
    }

    private func loadNightlyVitals(now: Date) async -> NightlyVitalsEngine.Summary? {
        let days = NightlyVitalsEngine.readDays
        let calendar = Calendar.current
        async let segments = sleepSegments(nights: days)
        async let hrv = hrvReadings(days: days)
        async let breathing = respiratoryRateReadings(days: days)
        async let oxygen = oxygenSaturationReadings(days: days)
        async let temperature = sleepingWristTemperatures(days: days)
        async let disturbances = breathingDisturbanceReadings(days: days)
        async let restingHeartRate = dailyRestingHeartRate(days: days)

        let nights = SleepScoreEngine.nights(from: await segments, calendar: calendar)
        let restingByDay = await restingHeartRate.map { NightlyVitalsEngine.Reading(date: $0.date, value: $0.value) }
        let nightly: [NightlyVitalsEngine.Metric: [Date: Double]] = [
            .restingHeartRate: NightlyVitalsEngine.perWakeDay(restingByDay, calendar: calendar),
            .hrv: NightlyVitalsEngine.duringSleep(await hrv, nights: nights, calendar: calendar),
            .respiratoryRate: NightlyVitalsEngine.duringSleep(await breathing, nights: nights, calendar: calendar, minimumSamples: NightlyVitalsEngine.minSamplesPerNight),
            .oxygenSaturation: NightlyVitalsEngine.duringSleep(await oxygen, nights: nights, calendar: calendar, minimumSamples: NightlyVitalsEngine.minSamplesPerNight),
            .wristTemperature: NightlyVitalsEngine.perWakeDay(await temperature, calendar: calendar),
            .breathingDisturbances: NightlyVitalsEngine.perWakeDay(await disturbances, calendar: calendar),
        ]
        return NightlyVitalsEngine.summary(nightly: nightly, now: now, calendar: calendar)
    }

    // MARK: - Wrist temperature

    /// Apple Watch's nightly wrist temperature readings over the last
    /// `days` days, dated by when each night's sample ended.
    func sleepingWristTemperatures(days: Int) async -> [NightlyVitalsEngine.Reading] {
        guard isAvailable, days > 0 else { return [] }
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -days, to: end) ?? end
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(
                type: HKQuantityType(.appleSleepingWristTemperature),
                predicate: HKQuery.predicateForSamples(withStart: start, end: end)
            )],
            sortDescriptors: [SortDescriptor(\.endDate)]
        )
        do {
            return try await descriptor.result(for: store).map {
                NightlyVitalsEngine.Reading(date: $0.endDate, value: $0.quantity.doubleValue(for: .degreeCelsius()))
            }
        } catch {
            AppLog.healthKit.error("sleepingWristTemperatures failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
    }

    // MARK: - Nightly vitals

    /// Every breathing-rate reading (breaths/min) from the last `days` days.
    func respiratoryRateReadings(days: Int) async -> [NightlyVitalsEngine.Reading] {
        await readings(type: .respiratoryRate, unit: .count().unitDivided(by: .minute()), days: days)
    }

    /// Every blood-oxygen reading from the last `days` days, in percent
    /// (Health's fraction × 100).
    func oxygenSaturationReadings(days: Int) async -> [NightlyVitalsEngine.Reading] {
        await readings(type: .oxygenSaturation, unit: .percent(), days: days)
            .map { NightlyVitalsEngine.Reading(date: $0.date, value: $0.value * 100) }
    }

    /// Every HRV reading (ms) from the last `days` days, so the nightly
    /// vitals can keep only the ones taken asleep.
    func hrvReadings(days: Int) async -> [NightlyVitalsEngine.Reading] {
        await readings(type: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), days: days)
    }

    /// Apple Watch's breathing disturbances per hour, one sample per night.
    /// Apple doesn't document this type's unit; the generated schema
    /// says plain count, so count per hour is only the fallback.
    func breathingDisturbanceReadings(days: Int) async -> [NightlyVitalsEngine.Reading] {
        let type = HKQuantityTypeIdentifier.appleSleepingBreathingDisturbances
        guard let unit = Self.firstReadableUnit(of: type, among: [.count(), .count().unitDivided(by: .hour())]) else { return [] }
        return await readings(type: type, unit: unit, days: days)
    }

    /// Raw samples of one quantity type, dated by when each ended, oldest first.
    private func readings(type: HKQuantityTypeIdentifier, unit: HKUnit, days: Int) async -> [NightlyVitalsEngine.Reading] {
        guard days > 0 else { return [] }
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -days, to: end) ?? end
        return await readings(type: type, unit: unit, from: start, to: end)
    }

    private func readings(type: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date, to end: Date) async -> [NightlyVitalsEngine.Reading] {
        guard isAvailable, Self.canRead(type, in: unit) else { return [] }
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(
                type: HKQuantityType(type),
                predicate: HKQuery.predicateForSamples(withStart: start, end: end)
            )],
            sortDescriptors: [SortDescriptor(\.endDate)]
        )
        do {
            return try await descriptor.result(for: store).map {
                NightlyVitalsEngine.Reading(date: $0.endDate, value: $0.quantity.doubleValue(for: unit))
            }
        } catch {
            AppLog.healthKit.error("readings \(type.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
    }

    /// Caffeine logged in Health by any app, in milligrams, oldest first.
    func caffeineReadings(from start: Date, to end: Date) async -> [NightlyVitalsEngine.Reading] {
        await readings(type: .dietaryCaffeine, unit: .gramUnit(with: .milli), from: start, to: end)
    }

    /// Drinks logged in Health by any app, as a count of standard drinks
    /// each, oldest first.
    func alcoholReadings(from start: Date, to end: Date) async -> [NightlyVitalsEngine.Reading] {
        await readings(type: .numberOfAlcoholicBeverages, unit: .count(), from: start, to: end)
    }

    /// Apple Watch's daylight samples, minutes each, dated by when each
    /// ended, oldest first.
    func daylightReadings(from start: Date, to end: Date) async -> [NightlyVitalsEngine.Reading] {
        await readings(type: .timeInDaylight, unit: .minute(), from: start, to: end)
    }

    // MARK: - Movement

    /// Apple Watch's Activity summaries for the last `days` days, today
    /// included: exercise minutes and stand hours with their goals.
    func movementDays(days: Int) async -> [MovementEngine.Day] {
        guard isAvailable, days > 0 else { return [] }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let first = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return [] }
        let components: Set<Calendar.Component> = [.era, .year, .month, .day]
        var start = calendar.dateComponents(components, from: first)
        var end = calendar.dateComponents(components, from: today)
        start.calendar = calendar
        end.calendar = calendar
        let descriptor = HKActivitySummaryQueryDescriptor(
            predicate: HKQuery.predicate(forActivitySummariesBetweenStart: start, end: end)
        )
        do {
            return try await descriptor.result(for: store).compactMap { summary in
                guard let date = calendar.date(from: summary.dateComponents(for: calendar)) else { return nil }
                return MovementEngine.Day(
                    date: date,
                    exerciseMinutes: summary.appleExerciseTime.doubleValue(for: .minute()),
                    exerciseGoal: summary.exerciseTimeGoal?.doubleValue(for: .minute()) ?? MovementEngine.defaultExerciseGoal,
                    standHours: summary.appleStandHours.doubleValue(for: .count()),
                    standGoal: summary.standHoursGoal?.doubleValue(for: .count()) ?? MovementEngine.defaultStandGoal
                )
            }
        } catch {
            AppLog.healthKit.error("activity summaries failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
    }

    // MARK: - Activity rings widget

    /// Today's Activity summary as the rings widget shows it, or nil when
    /// Health has none for today (no Apple Watch, or it hasn't synced
    /// since midnight) or can't be read, as while the phone is locked.
    /// Nil leaves the widget on what it last had rather than wiping it.
    func activityToday(now: Date = Date()) async -> ActivityRingsSnapshot? {
        guard isAvailable else { return nil }
        let calendar = Calendar.current
        var components = calendar.dateComponents([.era, .year, .month, .day], from: now)
        components.calendar = calendar
        let descriptor = HKActivitySummaryQueryDescriptor(
            predicate: HKQuery.predicateForActivitySummary(with: components)
        )
        do {
            guard let summary = try await descriptor.result(for: store).last else { return nil }
            return Self.activityRings(from: summary, day: calendar.startOfDay(for: now))
        } catch {
            AppLog.healthKit.error("today's activity summary failed: \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }

    /// Whole calories, minutes and hours, as the Watch shows them, so a
    /// fraction of a calorie doesn't rewrite the widget's file.
    nonisolated static func activityRings(from summary: HKActivitySummary, day: Date) -> ActivityRingsSnapshot {
        let movesInMinutes = summary.activityMoveMode == .appleMoveTime
        let move = movesInMinutes
            ? ring(summary.appleMoveTime, goal: summary.appleMoveTimeGoal, unit: .minute(), fallback: 0)
            : ring(summary.activeEnergyBurned, goal: summary.activeEnergyBurnedGoal, unit: .kilocalorie(), fallback: 0)
        return ActivityRingsSnapshot(
            day: day,
            move: move,
            moveUnit: movesInMinutes ? .minutes : .kilocalories,
            exercise: ring(
                summary.appleExerciseTime,
                goal: summary.exerciseTimeGoal,
                unit: .minute(),
                fallback: MovementEngine.defaultExerciseGoal
            ),
            stand: ring(
                summary.appleStandHours,
                goal: summary.standHoursGoal,
                unit: .count(),
                fallback: MovementEngine.defaultStandGoal
            )
        )
    }

    nonisolated private static func ring(
        _ value: HKQuantity?,
        goal: HKQuantity?,
        unit: HKUnit,
        fallback: Double
    ) -> ActivityRingsSnapshot.Ring {
        ActivityRingsSnapshot.Ring(
            value: (value?.doubleValue(for: unit) ?? 0).rounded(),
            goal: (goal?.doubleValue(for: unit) ?? fallback).rounded()
        )
    }

    /// Calls `onChange` whenever active energy reaches Health, at most
    /// hourly, relaunching Atlas in the background when it isn't running:
    /// active energy moves whenever any ring does, so it stands in for
    /// all three, and Activity summaries themselves can't be observed.
    /// Must run during launch for a background relaunch to deliver.
    /// Idempotent.
    func observeActivityInBackground(_ onChange: @escaping @Sendable @MainActor () async -> Void) {
        guard isAvailable, activityObserver == nil else { return }
        let type = HKQuantityType(.activeEnergyBurned)
        let query = Self.makeActivityObserver(for: type, onChange: onChange)
        activityObserver = query
        store.execute(query)
        store.enableBackgroundDelivery(for: type, frequency: .hourly) { _, error in
            if let error {
                AppLog.healthKit.error("activity background delivery failed: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    /// Undoes `observeActivityInBackground`: Health disconnected or the
    /// data erased, so nothing should wake Atlas for the rings any more.
    func stopObservingActivity() {
        // Disabled even with no observer in this process: delivery
        // enabled by an earlier launch outlives it.
        if let activityObserver {
            store.stop(activityObserver)
            self.activityObserver = nil
        }
        store.disableBackgroundDelivery(for: HKQuantityType(.activeEnergyBurned)) { _, error in
            if let error {
                AppLog.healthKit.error("activity background delivery not disabled: \(error.localizedDescription, privacy: .private)")
            }
        }
    }

    /// Built outside the main actor: HealthKit calls the handler on its
    /// own queue. The completion handler runs only after `onChange`, so
    /// iOS keeps the app awake until the widget has its new rings.
    nonisolated private static func makeActivityObserver(
        for type: HKSampleType,
        onChange: @escaping @Sendable @MainActor () async -> Void
    ) -> HKObserverQuery {
        HKObserverQuery(sampleType: type, predicate: nil) { _, completionHandler, error in
            guard error == nil else { return completionHandler() }
            let completion = ObserverCompletion(call: completionHandler)
            Task { @MainActor in
                await onChange()
                completion.call()
            }
        }
    }

    // MARK: - State of Mind

    /// Moods and feelings logged in Apple Health over the last `days`
    /// days, today included, oldest first. Read only: Atlas never writes
    /// State of Mind.
    func statesOfMind(days: Int) async -> [HealthMood] {
        guard isAvailable, days > 0 else { return [] }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return [] }
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.stateOfMind(HKQuery.predicateForSamples(withStart: start, end: Date()))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        do {
            return try await descriptor.result(for: store).map { sample in
                HealthMood(
                    date: sample.startDate,
                    kind: sample.kind == .dailyMood ? .daily : .momentary,
                    valence: sample.valence,
                    labels: sample.labels.compactMap(Self.labelName),
                    feelsStressed: sample.labels.contains { Self.stressLabels.contains($0) }
                )
            }
        } catch {
            AppLog.healthKit.error("state of mind failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
    }

    /// Mindful sessions (Breathe, Mindfulness and other apps) in the window.
    /// Workouts with what can mark them as heat: the logging app's name,
    /// a brand, and the weather temperature Apple Watch stores on
    /// outdoor sessions.
    func heatCandidates(from start: Date, to end: Date) async -> [StressEngine.HeatCandidate] {
        guard isAvailable, start < end else { return [] }
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        do {
            return try await descriptor.result(for: store).map { workout in
                let brand = workout.metadata?[HKMetadataKeyWorkoutBrandName] as? String
                let weather = workout.metadata?[HKMetadataKeyWeatherTemperature] as? HKQuantity
                return StressEngine.HeatCandidate(
                    interval: DateInterval(start: workout.startDate, end: max(workout.endDate, workout.startDate)),
                    names: [workout.sourceRevision.source.name, brand].compactMap { $0 },
                    celsius: weather.flatMap { $0.is(compatibleWith: .degreeCelsius()) ? $0.doubleValue(for: .degreeCelsius()) : nil }
                )
            }
        } catch {
            AppLog.healthKit.error("heat workouts failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
    }

    func mindfulSessions(from start: Date, to end: Date) async -> [DateInterval] {
        guard isAvailable, start < end else { return [] }
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.mindfulSession), predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        do {
            return try await descriptor.result(for: store)
                .filter { $0.endDate > $0.startDate }
                .map { DateInterval(start: $0.startDate, end: $0.endDate) }
        } catch {
            AppLog.healthKit.error("mindful sessions failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
    }

    /// Heart rate samples as the watch took them, oldest first. Used
    /// around a breathing session, where 5-minute averages would blur
    /// before and after together.
    func heartRateReadings(from start: Date, to end: Date) async -> [NightlyVitalsEngine.Reading] {
        guard start < end else { return [] }
        return await readings(type: .heartRate, unit: .count().unitDivided(by: .minute()), from: start, to: end)
    }

    /// RMSSD in ms from each beat-to-beat series Apple Watch records with
    /// its HRV readings, dated by the series' end. RMSSD tracks the calming
    /// (vagal) side better than the SDNN Health reports over a minute.
    func rmssdReadings(from start: Date, to end: Date) async -> [NightlyVitalsEngine.Reading] {
        guard isAvailable, start < end else { return [] }
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.sample(type: HKSeriesType.heartbeat(), predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.endDate)]
        )
        let series: [HKHeartbeatSeriesSample]
        do {
            series = try await descriptor.result(for: store).compactMap { $0 as? HKHeartbeatSeriesSample }
        } catch {
            AppLog.healthKit.error("heartbeat series failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
        var result: [NightlyVitalsEngine.Reading] = []
        for sample in series {
            let beats = await Self.beats(in: sample, store: store)
            if let rmssd = StressEngine.rmssd(beats: beats) {
                result.append(NightlyVitalsEngine.Reading(date: sample.endDate, value: rmssd))
            }
        }
        return result
    }

    /// Runs off the main actor: HealthKit calls the handler on its own
    /// queue, once per beat.
    nonisolated private static func beats(in sample: HKHeartbeatSeriesSample, store: HKHealthStore) async -> [StressEngine.Beat] {
        final class Collector: @unchecked Sendable {
            var beats: [StressEngine.Beat] = []
        }
        let collector = Collector()
        return await withCheckedContinuation { continuation in
            let query = HKHeartbeatSeriesQuery(heartbeatSeries: sample) { _, time, gap, done, error in
                if error == nil {
                    collector.beats.append(StressEngine.Beat(time: time, afterGap: gap))
                }
                if done || error != nil {
                    continuation.resume(returning: collector.beats)
                }
            }
            store.execute(query)
        }
    }

    nonisolated private static let stressLabels: Set<HKStateOfMind.Label> = [.stressed, .anxious, .worried, .overwhelmed]

    /// The feelings people pick most often. Any other label is left out
    /// rather than shown under Apple's raw name. The check-in's own
    /// feeling words come from `Feeling`, so both read the same.
    nonisolated private static func labelName(_ label: HKStateOfMind.Label) -> String? {
        switch label {
        case .angry: String(localized: "Angry")
        case .annoyed: String(localized: "Annoyed")
        case .anxious: String(localized: "Anxious")
        case .calm: Feeling.calm.title
        case .confident: String(localized: "Confident")
        case .content: Feeling.content.title
        case .disappointed: String(localized: "Disappointed")
        case .drained: Feeling.drained.title
        case .excited: Feeling.excited.title
        case .frustrated: String(localized: "Frustrated")
        case .grateful: Feeling.grateful.title
        case .happy: String(localized: "Happy")
        case .hopeful: String(localized: "Hopeful")
        case .irritated: Feeling.irritated.title
        case .joyful: String(localized: "Joyful")
        case .lonely: String(localized: "Lonely")
        case .overwhelmed: String(localized: "Overwhelmed")
        case .peaceful: String(localized: "Peaceful")
        case .proud: String(localized: "Proud")
        case .relieved: String(localized: "Relieved")
        case .sad: Feeling.sad.title
        case .satisfied: String(localized: "Satisfied")
        case .stressed: Feeling.stressed.title
        case .worried: String(localized: "Worried")
        default: nil
        }
    }

    // MARK: - Training load

    /// Every workout in Apple Health since `start`, Atlas's own included,
    /// with its duration and effort: the user's rating, else the watch's
    /// estimate.
    func trainingLoadWorkouts(since start: Date) async -> [TrainingLoadEngine.Workout] {
        guard isAvailable else { return [] }
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: Date()))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let workouts: [HKWorkout]
        do {
            workouts = try await descriptor.result(for: store)
        } catch {
            AppLog.healthKit.error("training load workouts failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
        let settledBefore = Date().addingTimeInterval(-86_400)
        var loads: [TrainingLoadEngine.Workout] = []
        for workout in workouts {
            let effort = await effort(for: workout)
            // A settled workout without a rating is cached too, or every
            // refresh re-ran both effort queries for it. `.some` keeps a
            // nil effort from removing the key instead.
            if workout.endDate < settledBefore { settledEfforts[workout.uuid] = .some(effort) }
            loads.append(TrainingLoadEngine.Workout(start: workout.startDate, minutes: workout.duration / 60, effort: effort))
        }
        return loads
    }

    /// The user's own rating, else the watch's estimate.
    private func effort(for workout: HKWorkout) async -> Double? {
        if let settled = settledEfforts[workout.uuid] { return settled }
        if let rated = await effortScore(.workoutEffortScore, for: workout) { return rated }
        return await effortScore(.estimatedWorkoutEffortScore, for: workout)
    }

    /// The newest effort sample of `type` related to `workout`, on Apple's
    /// 1–10 scale.
    private func effortScore(_ type: HKQuantityTypeIdentifier, for workout: HKWorkout) async -> Double? {
        let unit = HKUnit.appleEffortScore()
        guard Self.canRead(type, in: unit) else { return nil }
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(
                type: HKQuantityType(type),
                predicate: HKQuery.predicateForWorkoutEffortSamplesRelated(workout: workout, activity: nil)
            )],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )
        do {
            return try await descriptor.result(for: store).first?.quantity.doubleValue(for: unit)
        } catch {
            AppLog.healthKit.error("effort \(type.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }

    // MARK: - Dives

    /// Depth and water temperature recorded between a dive workout's
    /// start and end, or nil when the watch wrote no depth below the surface.
    func dive(from start: Date, to end: Date) async -> DiveEngine.Profile? {
        async let depths = depthPoints(from: start, to: end)
        async let temperatures = readings(type: .waterTemperature, unit: .degreeCelsius(), from: start, to: end)
        return DiveEngine.profile(depths: await depths, waterTemperatures: await temperatures.map(\.value))
    }

    /// Depth arrives as series samples (about one reading a second), so
    /// each entry is read rather than one value per sample.
    private func depthPoints(from start: Date, to end: Date) async -> [DiveEngine.Point] {
        guard isAvailable else { return [] }
        let descriptor = HKQuantitySeriesSampleQueryDescriptor(
            predicate: .quantitySample(
                type: HKQuantityType(.underwaterDepth),
                predicate: HKQuery.predicateForSamples(withStart: start, end: end)
            ),
            options: .orderByQuantitySampleStartDate
        )
        var points: [DiveEngine.Point] = []
        do {
            // A sample can begin before the workout and end after it; only
            // entries inside the dive belong on its chart.
            for try await entry in descriptor.results(for: store) where (start...end).contains(entry.dateInterval.start) {
                points.append(DiveEngine.Point(date: entry.dateInterval.start, meters: entry.quantity.doubleValue(for: .meter())))
            }
        } catch {
            AppLog.healthKit.error("underwater depth failed: \(error.localizedDescription, privacy: .private)")
        }
        return points
    }

    // MARK: - Workout heart rate

    /// Heart-rate readings between a workout's start and end, oldest first.
    /// The Watch writes workout heart rate as series samples (a reading
    /// every few seconds), so each entry is read rather than one value per
    /// sample.
    func workoutHeartRate(from start: Date, to end: Date) async -> [HeartRateZoneEngine.Sample] {
        let unit = HKUnit.count().unitDivided(by: .minute())
        guard isAvailable, start <= end, Self.canRead(.heartRate, in: unit) else { return [] }
        let descriptor = HKQuantitySeriesSampleQueryDescriptor(
            predicate: .quantitySample(
                type: HKQuantityType(.heartRate),
                predicate: HKQuery.predicateForSamples(withStart: start, end: end)
            ),
            options: .orderByQuantitySampleStartDate
        )
        var samples: [HeartRateZoneEngine.Sample] = []
        do {
            for try await entry in descriptor.results(for: store) where (start...end).contains(entry.dateInterval.start) {
                samples.append(HeartRateZoneEngine.Sample(date: entry.dateInterval.start, bpm: entry.quantity.doubleValue(for: unit)))
            }
        } catch {
            AppLog.healthKit.error("workout heart rate failed: \(error.localizedDescription, privacy: .private)")
        }
        samples += await singleHeartRateReadings(from: start, to: end, unit: unit, skipping: Set(samples.map(\.date)))
        return samples.sorted { $0.date < $1.date }
    }

    /// Plain one-reading heart-rate samples in the window. A workout the
    /// Watch hasn't condensed into series yet, or one another app wrote,
    /// stores its readings this way, and the series query is not
    /// documented to return them. Readings the series query already gave
    /// (same start) are skipped so nothing counts twice.
    private func singleHeartRateReadings(from start: Date, to end: Date, unit: HKUnit, skipping seen: Set<Date>) async -> [HeartRateZoneEngine.Sample] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(
                type: HKQuantityType(.heartRate),
                predicate: HKQuery.predicateForSamples(withStart: start, end: end)
            )],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        do {
            return try await descriptor.result(for: store)
                .filter { ($0 as? HKDiscreteQuantitySample)?.count ?? 1 <= 1 && !seen.contains($0.startDate) }
                .filter { (start...end).contains($0.startDate) }
                .map { HeartRateZoneEngine.Sample(date: $0.startDate, bpm: $0.quantity.doubleValue(for: unit)) }
        } catch {
            AppLog.healthKit.error("workout heart rate samples failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
    }

    // MARK: - Heart Rate

    func averageRestingHeartRate(days: Int) async -> Double? {
        await averageQuantity(type: .restingHeartRate, unit: .count().unitDivided(by: .minute()), days: days)
    }

    // MARK: - HRV

    func averageHRV(days: Int) async -> Double? {
        await averageQuantity(type: .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), days: days)
    }

    /// Returns one HRV value per day (in ms) over the past `days`. Empty
    /// days are dropped — the chart layer interpolates visually. Used by
    /// the Analytics → HealthKit correlation overlay (slot 3 in
    /// `docs/APP_STORE_SCREENSHOTS_GUIDE_1.md`).
    func dailyHRV(days: Int) async -> [(date: Date, value: Double)] {
        await dailyQuantity(
            type: .heartRateVariabilitySDNN,
            unit: .secondUnit(with: .milli),
            days: days,
            options: .discreteAverage,
            extract: { $0.averageQuantity() }
        )
    }

    /// One resting-heart-rate value per day (bpm). Powers the
    /// biometric correlation engine's "dose days vs off days"
    /// comparison alongside HRV and sleep.
    func dailyRestingHeartRate(days: Int) async -> [(date: Date, value: Double)] {
        await dailyQuantity(
            type: .restingHeartRate,
            unit: .count().unitDivided(by: .minute()),
            days: days,
            options: .discreteAverage,
            extract: { $0.averageQuantity() }
        )
    }

    /// Newest daily resting heart rate (bpm) from the last week: the
    /// value every "Resting HR" label shows, from the same daily buckets
    /// the Today grid and Biology tile read. Recovery keeps its 3-day mean.
    func latestRestingHeartRate() async -> Double? {
        await dailyRestingHeartRate(days: 7).max { $0.date < $1.date }?.value
    }

    /// Newest daily HRV (ms) from the last week; see `latestRestingHeartRate`.
    func latestHRV() async -> Double? {
        await dailyHRV(days: 7).max { $0.date < $1.date }?.value
    }

    /// Hours asleep per wake-up day over the last `days` days: one night
    /// per day as `SleepScoreEngine.nights` picks it (a single source's
    /// longest session, naps left out). The single definition behind the
    /// Today sleep ring, the Health monitor grid, Biology and Performance
    /// Age, so no two surfaces show a different night.
    func dailySleepHours(days: Int) async -> [(date: Date, value: Double)] {
        guard days > 0 else { return [] }
        let calendar = Calendar.current
        let segments = await sleepSegments(nights: days)
        let nights = SleepScoreEngine.nights(from: segments, calendar: calendar)
        return BiomarkerSeriesService.sleepSeries(from: nights, days: days, calendar: calendar)
    }

    // MARK: - Cardio fitness

    /// One VO2 max value per day that has one (ml/kg/min). Apple Watch
    /// writes these only after outdoor walks, runs and hikes, so expect
    /// gaps of days or weeks.
    func dailyVO2Max(days: Int) async -> [(date: Date, value: Double)] {
        await dailyQuantity(
            type: .vo2Max,
            unit: HKUnit.literUnit(with: .milli)
                .unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute())),
            days: days,
            options: .discreteAverage,
            extract: { $0.averageQuantity() }
        )
    }

    /// Every one-minute heart rate drop after a workout (beats), oldest
    /// first: one sample per workout, so two workouts on a day stay two.
    /// Apple documents count units; count per minute is only the fallback.
    func heartRateRecoveryDrops(days: Int) async -> [(date: Date, value: Double)] {
        let type = HKQuantityTypeIdentifier.heartRateRecoveryOneMinute
        guard let unit = Self.firstReadableUnit(of: type, among: [.count(), .count().unitDivided(by: .minute())]) else { return [] }
        return await readings(type: type, unit: unit, days: days)
            .map { (date: $0.date, value: $0.value) }
    }

    /// Average heart rate while walking (bpm), per day that has one.
    func dailyWalkingHeartRate(days: Int) async -> [(date: Date, value: Double)] {
        await dailyQuantity(
            type: .walkingHeartRateAverage,
            unit: .count().unitDivided(by: .minute()),
            days: days,
            options: .discreteAverage,
            extract: { $0.averageQuantity() }
        )
    }

    // MARK: - Activity

    /// Minutes in daylight per day that has any, as Apple Watch measures
    /// it from its ambient light sensor.
    func dailyDaylightMinutes(days: Int) async -> [(date: Date, value: Double)] {
        await dailyQuantity(
            type: .timeInDaylight,
            unit: .minute(),
            days: days,
            options: .cumulativeSum,
            extract: { $0.sumQuantity() }
        )
    }

    /// Total steps per day that has any, over the past `days`.
    func dailySteps(days: Int) async -> [(date: Date, value: Double)] {
        await dailyQuantity(
            type: .stepCount,
            unit: .count(),
            days: days,
            options: .cumulativeSum,
            extract: { $0.sumQuantity() }
        )
    }

    /// Mean of the last `days` completed days. One extra day is fetched
    /// so the window still spans `days` once today is left out.
    func averageSteps(days: Int) async -> Double? {
        guard isAvailable, days > 0 else { return nil }
        let daily = await dailySteps(days: days + 1)
        return Self.averageOfCompletedDays(daily, startOfToday: Calendar.current.startOfDay(for: Date()))
    }

    /// Averages over days that actually have data, not the full window —
    /// a user who synced steps on 3 of 7 days shouldn't see their average
    /// divided by 7 — and leaves out today's bucket, which is still
    /// filling and would pull the average down every morning.
    static func averageOfCompletedDays(_ daily: [(date: Date, value: Double)], startOfToday: Date) -> Double? {
        let completed = daily.filter { $0.date < startOfToday }
        guard !completed.isEmpty else { return nil }
        return completed.reduce(0.0) { $0 + $1.value } / Double(completed.count)
    }

    // MARK: - Sleep

    /// Mean of `dailySleepHours`, so every surface shares one
    /// definition of a night. Averages only the nights that have data,
    /// not the window.
    func averageSleepHours(days: Int) async -> Double? {
        let nights = await dailySleepHours(days: days)
        guard !nights.isEmpty else { return nil }
        return nights.reduce(0.0) { $0 + $1.value } / Double(nights.count)
    }

    /// Hours asleep in last night's main sleep. A nap after waking is not
    /// added to it, and a missing night (the watch was charging) gives nil
    /// instead of the night before. See `SleepScoreEngine.lastNight`.
    func lastNightSleepHours(now: Date = Date()) async -> Double? {
        let segments = await recentSleepSegments()
        return SleepScoreEngine.lastNight(from: segments, now: now).map { $0.asleep / 3600 }
    }

    /// Every staged sleep segment from the last 30 hours, for
    /// `SleepScoreEngine.night(from:)` to pick last night out of. The
    /// window is wide on purpose: at 1 a.m. last night's sleep ended
    /// about 18 hours ago. `.inBed` is dropped because it overlaps the
    /// asleep stages and would double the night.
    func recentSleepSegments() async -> [SleepScoreEngine.Segment] {
        await sleepSegments(hours: 30)
    }

    /// Staged sleep segments for the last `nights` nights, for the
    /// Biology tab's sleep deep-dive. The extra 12 hours reach back to
    /// the bedtime of the oldest night.
    func sleepSegments(nights: Int) async -> [SleepScoreEngine.Segment] {
        await sleepSegments(hours: Double(nights * 24 + 12))
    }

    private func sleepSegments(hours: Double) async -> [SleepScoreEngine.Segment] {
        guard isAvailable else { return [] }
        let endDate = Date()
        let startDate = endDate.addingTimeInterval(-hours * 3600)
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )

        do {
            let samples = try await descriptor.result(for: store)
            return samples.compactMap { sample in
                guard let stage = Self.sleepStage(sample) else { return nil }
                return SleepScoreEngine.Segment(
                    stage: stage,
                    start: sample.startDate,
                    end: sample.endDate,
                    source: sample.sourceRevision.source.bundleIdentifier
                )
            }
        } catch {
            AppLog.healthKit.error("sleepSegments query failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
    }

    private static func sleepStage(_ sample: HKCategorySample) -> SleepScoreEngine.Stage? {
        switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
        case .asleepDeep: return .deep
        case .asleepCore: return .core
        case .asleepREM: return .rem
        case .asleepUnspecified: return .unspecified
        case .awake: return .awake
        default: return nil
        }
    }

    // MARK: - Private Helpers

    /// The first unit Health can convert this type to, for types whose
    /// unit Apple documents loosely.
    private static func firstReadableUnit(of type: HKQuantityTypeIdentifier, among units: [HKUnit]) -> HKUnit? {
        units.first { HKQuantityType(type).is(compatibleWith: $0) }
    }

    /// `HKQuantity.doubleValue(for:)` raises an Objective-C exception for
    /// a unit the type can't convert to, which Swift can't catch: the app
    /// dies on launch as soon as Health holds one sample. Checking the
    /// type first turns a wrong unit into a logged empty read instead.
    private static func canRead(_ type: HKQuantityTypeIdentifier, in unit: HKUnit) -> Bool {
        guard HKQuantityType(type).is(compatibleWith: unit) else {
            AppLog.healthKit.fault("\(type.rawValue, privacy: .public) can't be read in \(unit.unitString, privacy: .public)")
            return false
        }
        return true
    }

    private func averageQuantity(type: HKQuantityTypeIdentifier, unit: HKUnit, days: Int) async -> Double? {
        guard isAvailable, Self.canRead(type, in: unit) else { return nil }

        let calendar = Calendar.current
        let endDate = Date()
        guard let startDate = calendar.date(byAdding: .day, value: -days, to: endDate) else { return nil }

        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate)
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(type), predicate: predicate),
            options: .discreteAverage
        )

        do {
            let result = try await descriptor.result(for: store)
            return result?.averageQuantity()?.doubleValue(for: unit)
        } catch {
            AppLog.healthKit.error("averageQuantity \(type.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
            return nil
        }
    }

    /// One value per 5-minute slot from `start` to `end`, on the same grid
    /// as `StressEngine` (whole multiples of five minutes since 1970).
    /// A statistics query, so a step taken with both iPhone and Watch is
    /// counted once. Empty slots are left out, never zero-filled.
    func stressBuckets(
        _ type: HKQuantityTypeIdentifier,
        unit: HKUnit,
        options: HKStatisticsOptions,
        from start: Date,
        to end: Date
    ) async -> [StressEngine.Bucket] {
        guard isAvailable, start < end, Self.canRead(type, in: unit) else { return [] }
        let slot = StressEngine.slotSeconds
        let anchor = Date(timeIntervalSince1970: (start.timeIntervalSince1970 / slot).rounded(.down) * slot)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(type), predicate: HKQuery.predicateForSamples(withStart: anchor, end: end)),
            options: options,
            anchorDate: anchor,
            intervalComponents: DateComponents(minute: Int(slot / 60))
        )
        do {
            let collection = try await descriptor.result(for: store)
            var buckets: [StressEngine.Bucket] = []
            collection.enumerateStatistics(from: anchor, to: end) { stats, _ in
                let quantity = options.contains(.cumulativeSum) ? stats.sumQuantity() : stats.averageQuantity()
                if let quantity {
                    buckets.append(StressEngine.Bucket(start: stats.startDate, value: quantity.doubleValue(for: unit)))
                }
            }
            return buckets
        } catch {
            AppLog.healthKit.error("stressBuckets \(type.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
    }

    /// Bucketed daily values for a quantity type. `extract` chooses which
    /// statistic to read out of each daily bucket (e.g. `averageQuantity`
    /// for HRV, `sumQuantity` for steps). Days with no samples are
    /// skipped — never zero-filled, since zero is meaningfully different
    /// from "no data" for biometrics.
    private func dailyQuantity(
        type: HKQuantityTypeIdentifier,
        unit: HKUnit,
        days: Int,
        options: HKStatisticsOptions,
        extract: @escaping (HKStatistics) -> HKQuantity?
    ) async -> [(date: Date, value: Double)] {
        guard isAvailable, days > 0, Self.canRead(type, in: unit) else { return [] }

        let calendar = Calendar.current
        // Use calendar day arithmetic, not a hardcoded 86_400s: on a DST
        // transition day (23h or 25h) startOfToday + 86_400 lands an hour
        // off the next midnight and skews the window.
        let startOfToday = calendar.startOfDay(for: Date())
        guard let endDate = calendar.date(byAdding: .day, value: 1, to: startOfToday),
              let startDate = calendar.date(byAdding: .day, value: -days, to: endDate) else { return [] }

        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(type), predicate: predicate),
            options: options,
            anchorDate: startDate,
            intervalComponents: DateComponents(day: 1)
        )

        do {
            let collection = try await descriptor.result(for: store)
            var buckets: [(date: Date, value: Double)] = []
            collection.enumerateStatistics(from: startDate, to: endDate) { stats, _ in
                if let quantity = extract(stats) {
                    buckets.append((stats.startDate, quantity.doubleValue(for: unit)))
                }
            }
            return buckets
        } catch {
            AppLog.healthKit.error("dailyQuantity \(type.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .private)")
            return []
        }
    }
}

/// HealthKit's observer completion handler, carried to the main actor.
/// HealthKit allows calling it from any thread.
private struct ObserverCompletion: @unchecked Sendable {
    let call: () -> Void
}
