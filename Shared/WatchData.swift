import Foundation

struct WatchEntry: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let protocolId: UUID
    let peptideName: String
    let abbreviation: String
    let dose: String
    /// Wall-clock time the dose is scheduled for. Stored as a Date and
    /// transported over the WatchConnectivity JSON pipeline using the
    /// `.iso8601` encoding strategy on both ends, so display formatting
    /// stays a UI concern instead of leaking locale assumptions into the
    /// payload (which previously made `scheduledTime` unparseable for any
    /// non-en_US user).
    let scheduledTime: Date
    var completed: Bool

    /// The order the Watch lists doses in: open ones first, then by time.
    /// Shared by the phone's push and the Watch's optimistic tap, so a
    /// ticked dose moves at once instead of jumping when the push lands.
    static func displayOrder(_ lhs: WatchEntry, _ rhs: WatchEntry) -> Bool {
        lhs.completed == rhs.completed
            ? lhs.scheduledTime < rhs.scheduledTime
            : !lhs.completed
    }
}

/// Compact nutrition snapshot for the Watch app. Mirrors the
/// macro-ring data shown on the iOS Meals tab so the Watch
/// surface can render a coherent "where am I against my target
/// today" glance without depending on shared types from the
/// iOS-only target. Optional throughout so the Watch app can
/// hide nutrition gracefully on installs where the user hasn't
/// logged anything yet.
struct WatchNutritionSnapshot: Codable, Hashable, Sendable {
    let caloriesToday: Int
    let calorieTarget: Int
    let proteinToday: Int
    let proteinTarget: Int
    let mealLoggingStreak: Int
    /// Number of meal entries logged today. No watch surface shows it,
    /// but it stays on the wire: older watch builds require the key and
    /// would fail to decode the whole payload without it.
    let mealEntriesToday: Int

    var calorieProgress: Double {
        guard calorieTarget > 0 else { return 0 }
        return min(1.0, Double(caloriesToday) / Double(calorieTarget))
    }

    var proteinProgress: Double {
        guard proteinTarget > 0 else { return 0 }
        return min(1.0, Double(proteinToday) / Double(proteinTarget))
    }

    /// Same targets and streak, nothing eaten yet: how a snapshot from an
    /// earlier day reads once that day is over.
    var emptied: WatchNutritionSnapshot {
        WatchNutritionSnapshot(
            caloriesToday: 0, calorieTarget: calorieTarget,
            proteinToday: 0, proteinTarget: proteinTarget,
            mealLoggingStreak: mealLoggingStreak, mealEntriesToday: 0
        )
    }
}

/// Recovery and sleep glance for the Watch. Computed on the phone — the
/// Watch app holds no HealthKit entitlement, and computing here keeps the
/// wrist reading the same Recovery number the iPhone Today screen shows.
/// Every metric is optional: a user with HRV but no resting heart rate
/// still gets the fields they have.
struct WatchVitalsSnapshot: Codable, Hashable, Sendable {
    /// 0…100, from `RecoveryScoreEngine`.
    let recoveryScore: Int?
    /// 3-day average resting heart rate, bpm.
    let restingHeartRate: Int?
    /// 30-day average resting heart rate, bpm.
    let restingHeartRateBaseline: Int?
    /// 3-day average HRV (SDNN), ms.
    let hrv: Int?
    /// 30-day average HRV (SDNN), ms.
    let hrvBaseline: Int?
    let sleep: WatchSleepSnapshot?
    /// When the phone ran the HealthKit queries this snapshot came from.
    let measuredAt: Date
    /// The latest stress level the phone scored, if it had one.
    var stress: WatchStressSnapshot? = nil
    /// What the phone's day plan asks of training when it isn't the usual
    /// day: `lighterPlan` or `restPlan`. Nil on a usual day, and on
    /// payloads older than the field. A string, like the stress zone, so a
    /// value a newer phone adds can't fail an older Watch's decode.
    var trainingPlan: String? = nil

    static let lighterPlan = "lighter"
    static let restPlan = "rest"

    /// Recovery, resting heart rate and HRV measured on an earlier day, or
    /// over a day ago, are no longer today's: the phone only re-reads them
    /// when its app is opened, so the morning after they are yesterday's.
    func isStale(at now: Date, calendar: Calendar = .current) -> Bool {
        !calendar.isDate(measuredAt, inSameDayAs: now)
            || now.timeIntervalSince(measuredAt) > WatchData.vitalsStaleAfter
    }

    /// The same snapshot without its night, for one too old to pass as
    /// last night's.
    var withoutSleep: WatchVitalsSnapshot {
        WatchVitalsSnapshot(recoveryScore: recoveryScore, restingHeartRate: restingHeartRate,
                            restingHeartRateBaseline: restingHeartRateBaseline, hrv: hrv,
                            hrvBaseline: hrvBaseline, sleep: nil, measuredAt: measuredAt, stress: stress,
                            trainingPlan: trainingPlan)
    }
}

/// The phone's latest stress level, from `StressEngine`. The phone scores
/// it only while its app runs, so the Watch shows it only while fresh.
struct WatchStressSnapshot: Codable, Hashable, Sendable {
    /// 0…100.
    let level: Int
    /// `StressEngine.Zone` raw value: rest, calm, raised or high.
    let zone: String
    /// Start of the 5-minute slot it was scored for.
    let at: Date

    /// An hour on, it says nothing about now.
    static let freshFor: TimeInterval = 60 * 60

    func isFresh(at now: Date) -> Bool {
        now.timeIntervalSince(at) <= Self.freshFor
    }
}

/// Last night, split by stage. Sources that only record "asleep" (most
/// third-party trackers, iPhone-only sleep) land in `unspecifiedMinutes`
/// and `hasStages` is false.
struct WatchSleepSnapshot: Codable, Hashable, Sendable {
    /// 0…100, from `SleepScoreEngine`.
    let score: Int
    let start: Date
    let end: Date
    let deepMinutes: Int
    let coreMinutes: Int
    let remMinutes: Int
    let unspecifiedMinutes: Int
    let awakeMinutes: Int

    var asleepMinutes: Int { deepMinutes + coreMinutes + remMinutes + unspecifiedMinutes }
    /// Staged only when most of the night carries stages. A mostly
    /// unspecified night with a few staged minutes is shown and scored as
    /// one "Asleep" block, matching `SleepScoreEngine.Night.hasStages`.
    var hasStages: Bool {
        asleepMinutes > 0 && Double(deepMinutes + coreMinutes + remMinutes) / Double(asleepMinutes) >= 0.5
    }
    var band: SleepBand { SleepBand(score: score) }
}

/// Score bands for the sleep glance, on the cut-points and names Apple's
/// own Sleep Score uses since watchOS 26.2, so the two never disagree
/// about what "High" means.
enum SleepBand: Sendable {
    case veryLow, low, ok, high, veryHigh

    init(score: Int) {
        switch score {
        case ..<41: self = .veryLow
        case 41..<61: self = .low
        case 61..<81: self = .ok
        case 81..<96: self = .high
        default: self = .veryHigh
        }
    }

    var label: String {
        switch self {
        case .veryLow: return String(localized: "Very Low")
        case .low: return String(localized: "Low")
        case .ok: return String(localized: "OK")
        case .high: return String(localized: "High")
        case .veryHigh: return String(localized: "Very High")
        }
    }
}

struct WatchData: Codable, Equatable, Sendable {
    private(set) var todayEntries: [WatchEntry]
    private(set) var completedToday: Int
    private(set) var totalToday: Int
    private(set) var lastUpdated: Date
    /// Current dose-logging streak. Decode-if-present so a phone running an
    /// older build that doesn't write this field still decodes cleanly on
    /// the watch — the watch app should render "—" rather than fail.
    let currentStreak: Int?
    /// 7-day compliance as a 0…1 fraction. Same back-compat policy.
    let weeklyCompliance: Double?
    /// Total completed doses ever. Surfaced on the Watch Stats view.
    let totalDosesLogged: Int?
    /// Today's nutrition snapshot. Optional so an older build that
    /// doesn't write this field still decodes on the watch — the
    /// nutrition surface hides itself gracefully when absent.
    private(set) var nutrition: WatchNutritionSnapshot?
    /// Atlas Score (cumulative momentum) + level/tier/progress for the
    /// Watch complications. Decode-if-present like the fields above so an
    /// older phone build that doesn't write them still decodes on the watch.
    let atlasScore: Int?
    let atlasLevel: Int?
    /// Tier rawValue — bronze/silver/gold/platinum/diamond — mapped to a
    /// tint widget-side (which can't see the app's MomentumEngine).
    let atlasTier: String?
    /// 0…1 progress toward the next level.
    let atlasProgress: Double?
    /// Points banked today (drives the "+N today" affordance).
    private(set) var atlasTodayEarned: Int?
    /// Today's habit completion split by domain — health (green) and
    /// training/fitness (blue) — powering the color-coded complications.
    private(set) var healthHabitsDone: Int?
    private(set) var healthHabitsTotal: Int?
    private(set) var trainingHabitsDone: Int?
    private(set) var trainingHabitsTotal: Int?
    /// `MeasurementUnit` rawValue — "metric" or "imperial". A String for
    /// the same reason `atlasTier` is: this file is shared with the watch
    /// and widget targets, which cannot see the app target's model types.
    /// Water is stored in fluid ounces, so without this the watch showed
    /// ounces to a user whose phone was set to millilitres.
    let measurementUnit: String?
    /// Whether Apple Health is connected on the phone, so a nil `vitals`
    /// can say "no data yet" rather than "connect Health". Nil from an
    /// older phone build.
    let healthConnected: Bool?
    /// Recovery + sleep. Nil when Apple Health isn't connected on the
    /// phone or has no readings yet; the Watch hides the Recovery and
    /// Sleep pages in that case.
    private(set) var vitals: WatchVitalsSnapshot?
    /// The workout in progress on the phone, or nil. Drives the Watch's
    /// Workout page and the live state of the Training complication.
    private(set) var workout: WatchWorkoutSnapshot?
    /// This week's training, for the Training complication between workouts.
    private(set) var training: WatchTrainingSnapshot?
    /// The phone's Haptic Feedback setting, so the wrist honours it too.
    /// Nil from an older phone build, which reads as on.
    let hapticsEnabled: Bool?
    /// Routines and recent lifts the Watch can start while the phone is
    /// out of reach. Nil from an older phone build.
    private(set) var trainingCatalog: WatchTrainingCatalog?
    /// Workouts the Watch ran on its own that the phone has filed, most
    /// recent last, so the Watch can stop holding them for delivery.
    private(set) var syncedWorkoutIDs: [UUID]?
    /// The theme accent picked on the phone, for the Watch's emphasis
    /// colour. Nil from an older phone build, which reads as emerald.
    let accent: ThemeAccent?
    /// Biological Age, once the phone has an estimate. Nil while it is
    /// locked or still building, and from an older phone build; the Watch
    /// hides the row and the complication reads empty.
    let biologicalAge: WatchBiologicalAgeSnapshot?
    /// Today's meal and workout times, for the complications' Smart
    /// Stack relevance. Nil from an older phone build.
    let dayPlan: WidgetDayPlan?
    /// Today's energy and its expected curve to bedtime, so the Energy
    /// complication steps along it between pushes. Nil from an older phone
    /// build and before the phone has worked energy out today.
    let energy: EnergyWidgetSnapshot?

    var compliance: Double {
        totalToday > 0 ? Double(completedToday) / Double(totalToday) : 0
    }

    init(
        todayEntries: [WatchEntry],
        completedToday: Int,
        totalToday: Int,
        lastUpdated: Date,
        currentStreak: Int? = nil,
        weeklyCompliance: Double? = nil,
        totalDosesLogged: Int? = nil,
        nutrition: WatchNutritionSnapshot? = nil,
        atlasScore: Int? = nil,
        atlasLevel: Int? = nil,
        atlasTier: String? = nil,
        atlasProgress: Double? = nil,
        atlasTodayEarned: Int? = nil,
        healthHabitsDone: Int? = nil,
        healthHabitsTotal: Int? = nil,
        trainingHabitsDone: Int? = nil,
        trainingHabitsTotal: Int? = nil,
        measurementUnit: String? = nil,
        healthConnected: Bool? = nil,
        vitals: WatchVitalsSnapshot? = nil,
        workout: WatchWorkoutSnapshot? = nil,
        training: WatchTrainingSnapshot? = nil,
        hapticsEnabled: Bool? = nil,
        trainingCatalog: WatchTrainingCatalog? = nil,
        syncedWorkoutIDs: [UUID]? = nil,
        accent: ThemeAccent? = nil,
        biologicalAge: WatchBiologicalAgeSnapshot? = nil,
        dayPlan: WidgetDayPlan? = nil,
        energy: EnergyWidgetSnapshot? = nil
    ) {
        self.todayEntries = todayEntries
        self.completedToday = completedToday
        self.totalToday = totalToday
        self.lastUpdated = lastUpdated
        self.currentStreak = currentStreak
        self.weeklyCompliance = weeklyCompliance
        self.totalDosesLogged = totalDosesLogged
        self.nutrition = nutrition
        self.atlasScore = atlasScore
        self.atlasLevel = atlasLevel
        self.atlasTier = atlasTier
        self.atlasProgress = atlasProgress
        self.atlasTodayEarned = atlasTodayEarned
        self.healthHabitsDone = healthHabitsDone
        self.healthHabitsTotal = healthHabitsTotal
        self.trainingHabitsDone = trainingHabitsDone
        self.trainingHabitsTotal = trainingHabitsTotal
        self.measurementUnit = measurementUnit
        self.healthConnected = healthConnected
        self.vitals = vitals
        self.workout = workout
        self.training = training
        self.hapticsEnabled = hapticsEnabled
        self.trainingCatalog = trainingCatalog
        self.syncedWorkoutIDs = syncedWorkoutIDs
        self.accent = accent
        self.biologicalAge = biologicalAge
        self.dayPlan = dayPlan
        self.energy = energy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        todayEntries = try c.decode([WatchEntry].self, forKey: .todayEntries)
        completedToday = try c.decode(Int.self, forKey: .completedToday)
        totalToday = try c.decode(Int.self, forKey: .totalToday)
        lastUpdated = try c.decode(Date.self, forKey: .lastUpdated)
        currentStreak = try c.decodeIfPresent(Int.self, forKey: .currentStreak)
        weeklyCompliance = try c.decodeIfPresent(Double.self, forKey: .weeklyCompliance)
        totalDosesLogged = try c.decodeIfPresent(Int.self, forKey: .totalDosesLogged)
        nutrition = try c.decodeIfPresent(WatchNutritionSnapshot.self, forKey: .nutrition)
        atlasScore = try c.decodeIfPresent(Int.self, forKey: .atlasScore)
        atlasLevel = try c.decodeIfPresent(Int.self, forKey: .atlasLevel)
        atlasTier = try c.decodeIfPresent(String.self, forKey: .atlasTier)
        atlasProgress = try c.decodeIfPresent(Double.self, forKey: .atlasProgress)
        atlasTodayEarned = try c.decodeIfPresent(Int.self, forKey: .atlasTodayEarned)
        healthHabitsDone = try c.decodeIfPresent(Int.self, forKey: .healthHabitsDone)
        healthHabitsTotal = try c.decodeIfPresent(Int.self, forKey: .healthHabitsTotal)
        trainingHabitsDone = try c.decodeIfPresent(Int.self, forKey: .trainingHabitsDone)
        trainingHabitsTotal = try c.decodeIfPresent(Int.self, forKey: .trainingHabitsTotal)
        measurementUnit = try c.decodeIfPresent(String.self, forKey: .measurementUnit)
        healthConnected = try c.decodeIfPresent(Bool.self, forKey: .healthConnected)
        vitals = try c.decodeIfPresent(WatchVitalsSnapshot.self, forKey: .vitals)
        workout = try c.decodeIfPresent(WatchWorkoutSnapshot.self, forKey: .workout)
        training = try c.decodeIfPresent(WatchTrainingSnapshot.self, forKey: .training)
        hapticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled)
        trainingCatalog = try c.decodeIfPresent(WatchTrainingCatalog.self, forKey: .trainingCatalog)
        syncedWorkoutIDs = try c.decodeIfPresent([UUID].self, forKey: .syncedWorkoutIDs)
        accent = try c.decodeIfPresent(ThemeAccent.self, forKey: .accent)
        biologicalAge = try c.decodeIfPresent(WatchBiologicalAgeSnapshot.self, forKey: .biologicalAge)
        dayPlan = try c.decodeIfPresent(WidgetDayPlan.self, forKey: .dayPlan)
        // An unreadable curve shouldn't cost the rest of the snapshot.
        energy = try? c.decodeIfPresent(EnergyWidgetSnapshot.self, forKey: .energy)
    }

    /// The same snapshot with a new dose list — what an optimistic Watch
    /// tap needs. Copying and mutating carries every other field forward;
    /// rebuilding through the memberwise init silently dropped whichever
    /// ones the caller forgot to re-pass.
    func replacingEntries(_ entries: [WatchEntry]) -> WatchData {
        var copy = self
        copy.todayEntries = entries.sorted(by: WatchEntry.displayOrder)
        copy.completedToday = entries.filter(\.completed).count
        copy.totalToday = entries.count
        return copy
    }

    /// The same snapshot with a new workout state, for an optimistic
    /// Watch tap and for the phone's set-by-set pushes. The phone passes
    /// `updatedAt` so the Watch can tell its push from an older one; an
    /// optimistic tap keeps the date of the push it builds on.
    func replacingWorkout(_ workout: WatchWorkoutSnapshot?, updatedAt: Date? = nil) -> WatchData {
        var copy = self
        copy.workout = workout
        if let updatedAt { copy.lastUpdated = updatedAt }
        return copy
    }

    /// The same snapshot carrying the phone's current catalog and receipts
    /// for Watch-run workouts. Every push takes them from one place on the
    /// phone, so no push path can drop them.
    func replacingOfflineSync(catalog: WatchTrainingCatalog?, syncedWorkoutIDs: [UUID]) -> WatchData {
        var copy = self
        copy.trainingCatalog = catalog
        copy.syncedWorkoutIDs = syncedWorkoutIDs.isEmpty ? nil : syncedWorkoutIDs
        return copy
    }

    /// The same snapshot pushed again at `date`, so the Watch adopts it
    /// over an optimistic tap it built on the previous push.
    func stamped(_ date: Date) -> WatchData {
        var copy = self
        copy.lastUpdated = date
        return copy
    }

    /// Equal apart from when it was pushed: a new push of this snapshot
    /// would change nothing on the wrist.
    func hasSameContent(as other: WatchData) -> Bool {
        stamped(other.lastUpdated) == other
    }

    /// Whether moving from `previous` to this snapshot changes what the
    /// complications are mostly glanced at for: the dose count, a workout
    /// starting or ending, a new Biological Age, or a new energy curve
    /// (the phone only sends one when it moved; see
    /// `DataStore.updateWatchEnergy`). Set edits mid-workout don't count.
    func changesComplications(from previous: WatchData) -> Bool {
        completedToday != previous.completedToday
            || totalToday != previous.totalToday
            || workout?.sessionId != previous.workout?.sessionId
            || biologicalAge != previous.biologicalAge
            || energy != previous.energy
    }

    /// A workout whose last push is this old ended without its final
    /// push reaching the Watch, so it no longer counts as running.
    static let workoutStaleAfter: TimeInterval = 6 * 3600

    /// A dose this long past its time is overdue, the grace the iPhone
    /// Protocol widgets give (`WidgetData.overdueGrace`, not in the Watch
    /// targets).
    static let doseOverdueGrace: TimeInterval = 5 * 60

    /// When a dose due at `due` turns overdue.
    static func doseOverdueAt(_ due: Date) -> Date { due.addingTimeInterval(doseOverdueGrace) }

    /// Vitals measured this long ago are shown as out of date.
    static let vitalsStaleAfter: TimeInterval = 24 * 3600

    /// Whether this snapshot was sent on an earlier day than `now`, so
    /// today's doses and habits are unknown until the phone pushes again.
    /// A Watch that has never synced has its own empty state.
    func awaitsToday(at now: Date) -> Bool {
        lastUpdated != .distantPast && !Calendar.current.isDate(lastUpdated, inSameDayAs: now)
    }

    /// The snapshot as it reads at `now`. One sent on an earlier day keeps
    /// its targets but none of that day's progress or due counts, so the
    /// Watch never shows yesterday's doses (or lets them be tapped) after
    /// midnight, nor yesterday's habit totals as today's: habits due on
    /// set weekdays change from day to day. A workout the phone stopped
    /// pushing hours ago is dropped, and so is a night too old to show as
    /// last night. One sent in an earlier week counts no workouts this
    /// week, the rule `WidgetSnapshotBuilder` uses on the phone.
    func forDisplay(at now: Date, calendar: Calendar = .current) -> WatchData {
        var copy = self
        if now.timeIntervalSince(lastUpdated) > Self.workoutStaleAfter {
            copy.workout = nil
        }
        // A night that ended before today began is no longer last night:
        // the phone only refreshes vitals when its app is opened.
        if let sleep = vitals?.sleep, sleep.end < calendar.startOfDay(for: now) {
            copy.vitals = vitals?.withoutSleep
        }
        if !calendar.isDate(lastUpdated, equalTo: now, toGranularity: .weekOfYear) {
            copy.training = training.map { WatchTrainingSnapshot(workoutsThisWeek: 0, lastWorkout: $0.lastWorkout) }
        }
        guard !calendar.isDate(lastUpdated, inSameDayAs: now) else { return copy }
        copy.todayEntries = []
        copy.completedToday = 0
        copy.totalToday = 0
        copy.atlasTodayEarned = atlasTodayEarned.map { _ in 0 }
        copy.healthHabitsDone = nil
        copy.healthHabitsTotal = nil
        copy.trainingHabitsDone = nil
        copy.trainingHabitsTotal = nil
        copy.nutrition = nutrition?.emptied
        return copy
    }

    private enum CodingKeys: String, CodingKey {
        case todayEntries, completedToday, totalToday, lastUpdated
        case currentStreak, weeklyCompliance, totalDosesLogged
        case nutrition
        case atlasScore, atlasLevel, atlasTier, atlasProgress, atlasTodayEarned
        case healthHabitsDone, healthHabitsTotal
        case trainingHabitsDone, trainingHabitsTotal
        case measurementUnit
        case healthConnected
        case vitals
        case workout, training
        case hapticsEnabled
        case trainingCatalog, syncedWorkoutIDs
        case accent
        case biologicalAge
        case dayPlan
        case energy
    }

    static let empty = WatchData(
        todayEntries: [],
        completedToday: 0,
        totalToday: 0,
        lastUpdated: .distantPast
    )
}

enum WatchMessage {
    static let markComplete = "markComplete"
    static let markIncomplete = "markIncomplete"
    static let entryIdKey = "entryId"
    static let protocolIdKey = "protocolId"
    /// Watch → phone "log water" command. Carries `fluidOuncesKey` with
    /// the exact amount, so +250 mL logs 250 mL rather than a rounded
    /// 8 oz, and `ozKey` with whole ounces for older phone builds. The
    /// phone applies the log through the same `dataStore.logWater` path
    /// used by the in-app quick-add chips, so widget reload + Watch
    /// sync + HK write all fire for free.
    static let logWater = "logWater"
    static let ozKey = "oz"
    static let fluidOuncesKey = "fluidOunces"
    /// Watch → phone workout command. Carries `workoutRequestKey` with a
    /// JSON-encoded `WatchWorkoutRequest`.
    static let workout = "workout"
    static let workoutRequestKey = "request"
    /// Every Watch → phone command carries a unique id, so a command
    /// delivered twice (live send, then the `transferUserInfo` fallback)
    /// is applied once.
    static let messageIdKey = "messageId"
    /// Watch → phone: a workout the Watch ran on its own while the phone
    /// was out of reach, finished and ready to file. Carries
    /// `offlineWorkoutKey` with a JSON-encoded `WatchOfflineWorkout` and
    /// `offlineWorkoutIdKey` with its id, so the Watch can tell which are
    /// still in flight without decoding them. Always sent with
    /// `transferUserInfo`, which survives either app being closed.
    static let offlineWorkout = "offlineWorkout"
    static let offlineWorkoutKey = "offlineWorkoutData"
    static let offlineWorkoutIdKey = "offlineWorkoutId"
    /// When the user tapped, as seconds since 1970. A queued command can
    /// arrive hours later; the phone logs it at the tap, not at delivery.
    static let issuedAtKey = "issuedAt"
    /// Watch → phone: a finished breathing session, so the phone can
    /// show heart rate before and after it on the Stress sheet. Carries
    /// `breathingStartKey` and `breathingEndKey` as seconds since 1970.
    static let breathing = "breathing"
    static let breathingStartKey = "breathingStart"
    static let breathingEndKey = "breathingEnd"
}
