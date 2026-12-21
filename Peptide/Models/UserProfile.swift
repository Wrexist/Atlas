import Foundation

enum BiologicalSex: String, Codable, CaseIterable, Identifiable, Sendable {
    case male, female, other, unspecified
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .male: String(localized: "Male")
        case .female: String(localized: "Female")
        case .other: String(localized: "choice.other", defaultValue: "Other")
        case .unspecified: String(localized: "Prefer not to say")
        }
    }

    /// Compact label used inside narrow chips/segmented controls where the
    /// full "Prefer not to say" wraps awkwardly.
    var shortLabel: String {
        switch self {
        case .male: String(localized: "Male")
        case .female: String(localized: "Female")
        case .other: String(localized: "choice.other", defaultValue: "Other")
        case .unspecified: String(localized: "Skip")
        }
    }

    /// Pills shown on the body-stats step. `.unspecified` is the default
    /// and stays a visible pill, so users can see they haven't chosen and
    /// can go back to not saying after tapping another; `.other` covers
    /// gender-neutral users without forcing them into a binary.
    static let onboardingChoices: [BiologicalSex] = [.male, .female, .other, .unspecified]
}

enum ActivityLevel: String, Codable, CaseIterable, Identifiable, Sendable {
    case sedentary, light, moderate, active, athlete
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sedentary: String(localized: "Sedentary")
        case .light: String(localized: "activity.light", defaultValue: "Light")
        case .moderate: String(localized: "Moderate")
        case .active: String(localized: "Active")
        case .athlete: String(localized: "Athlete")
        }
    }

    var subtitle: String {
        switch self {
        case .sedentary: String(localized: "Desk work, little exercise")
        case .light: String(localized: "1–2 sessions per week")
        case .moderate: String(localized: "3–4 sessions per week")
        case .active: String(localized: "5–6 intense sessions")
        case .athlete: String(localized: "Daily training, competition")
        }
    }

    /// Mifflin-St Jeor TDEE multiplier against BMR. Industry-standard
    /// PAL (physical-activity-level) bands — these are the same
    /// numbers Lifesum / MyFitnessPal / Cronometer apply, so a user
    /// comparing across apps sees consistent calorie targets.
    /// Pulled into the model so `NutritionMath` can read it without
    /// the screen-spec hardcoding a single bucket (audit Meals L12).
    var tdeeMultiplier: Double {
        switch self {
        case .sedentary: return 1.2
        case .light:     return 1.375
        case .moderate:  return 1.55
        case .active:    return 1.725
        case .athlete:   return 1.9
        }
    }
}

enum MeasurementUnit: String, Codable, Sendable {
    case metric    // kg, cm
    case imperial  // lb, in
}

/// Weight is persisted canonically in kilograms everywhere (`BodyMetrics`,
/// `SetEntry`, session volume) so the stored history survives a unit
/// toggle. These are the read/write boundary that contract depends on:
/// convert on the way to the screen, convert back on the way in.
extension MeasurementUnit {
    private static let poundsPerKilogram = 2.20462

    /// Suffix for a numeral the user reads. Deliberately unlocalised —
    /// "kg" and "lb" are the symbols in every locale Atlas ships.
    var weightSuffix: String {
        self == .metric ? "kg" : "lb"
    }

    /// Spelled out for VoiceOver, which reads "kg" as the letters.
    var weightSpokenUnit: String {
        self == .metric
            ? String(localized: "kilograms")
            : String(localized: "pounds")
    }

    /// Canonical kilograms → the number to put on screen.
    func weightForDisplay(_ kilograms: Double) -> Double {
        self == .metric ? kilograms : kilograms * Self.poundsPerKilogram
    }

    /// A number the user typed → canonical kilograms.
    func kilograms(fromDisplayed value: Double) -> Double {
        self == .metric ? value : value / Self.poundsPerKilogram
    }

    /// Display number without its suffix, with the locale's decimal
    /// separator ("72,5" in Sweden) so it matches the editors' FormatStyle.
    func weightValue(_ kilograms: Double, fractionDigits: ClosedRange<Int>) -> String {
        weightForDisplay(kilograms)
            .formatted(.number.precision(.fractionLength(fractionDigits)).grouping(.never))
    }

    /// Rounded display value plus its suffix — the common case.
    func weightLabel(_ kilograms: Double, fractionDigits: Int = 0) -> String {
        "\(weightValue(kilograms, fractionDigits: fractionDigits...fractionDigits)) \(weightSuffix)"
    }

    /// A workout's total volume, rounded and grouped ("12 345 kg") so a
    /// five-digit total reads at a glance. Single loads stay ungrouped.
    func workoutVolumeLabel(_ kilograms: Double) -> String {
        "\(weightForDisplay(kilograms).formatted(.number.precision(.fractionLength(0)))) \(weightSuffix)"
    }

    // MARK: - Volume

    /// Water is persisted in fluid ounces, so these are its read/write
    /// boundary. Without them the nutrition card showed a target in
    /// ounces above quick-add chips labelled in millilitres.
    private static let millilitresPerFluidOunce = 29.5735

    var volumeSuffix: String {
        self == .metric ? String(localized: "mL") : "oz"
    }

    /// Spelled out for VoiceOver, which reads "oz" as two letters.
    var volumeSpokenUnit: String {
        self == .metric
            ? String(localized: "milliliters")
            : String(localized: "ounces")
    }

    /// Fluid ounces → the number to show, in the user's unit. Metric
    /// promotes to litres past 1000 mL so a 3 L target doesn't read as
    /// "2960 mL".
    /// Takes the exact `Double` total so a 250 mL glass reads "250 mL",
    /// not the 237 mL of its rounded 8 oz.
    /// `litreDigits` lets a 250 mL step read "3.25 L" where it matters.
    func volumeLabel(_ fluidOunces: Double, litreDigits: ClosedRange<Int> = 1...1) -> String {
        let value = volumeValue(fluidOunces)
        guard self == .metric else { return "\(value) oz" }
        guard value >= 1_000 else { return "\(value) \(volumeSuffix)" }
        let litres = (Double(value) / 1_000).formatted(.number.precision(.fractionLength(litreDigits)))
        return String(localized: "\(litres) L")
    }

    /// Bare number, for a value shown next to a separate unit suffix.
    func volumeValue(_ fluidOunces: Double) -> Int {
        let converted = self == .metric ? fluidOunces * Self.millilitresPerFluidOunce : fluidOunces
        return Int(converted.rounded())
    }
}

/// Optional body metrics displayed alongside the user's compliance trends
/// on the Profile screen. All fields are optional — users can skip the
/// metrics step. Stored canonically in metric units; the UI converts on
/// read/write. Atlas does NOT use these values to calculate, scale, or
/// recommend any dose.
struct BodyMetrics: Codable, Hashable, Sendable {
    var weightKg: Double?
    var heightCm: Double?
    /// The age as entered, true on `ageRecordedAt`. Read `age` instead.
    private var enteredAge: Int?
    /// When `enteredAge` was entered. Nil on metrics saved before it
    /// existed (or re-saved by such a build) until `UserProfile`
    /// backfills it with the load date.
    private(set) var ageRecordedAt: Date?
    var sex: BiologicalSex
    var activityLevel: ActivityLevel
    var unit: MeasurementUnit

    private enum CodingKeys: String, CodingKey {
        case weightKg, heightCm, enteredAge = "age", ageRecordedAt, sex, activityLevel, unit
    }

    init(
        weightKg: Double?,
        heightCm: Double?,
        age: Int?,
        sex: BiologicalSex,
        activityLevel: ActivityLevel,
        unit: MeasurementUnit,
        ageRecordedAt: Date = Date()
    ) {
        self.weightKg = weightKg
        self.heightCm = heightCm
        self.enteredAge = age
        self.ageRecordedAt = age == nil ? nil : ageRecordedAt
        self.sex = sex
        self.activityLevel = activityLevel
        self.unit = unit
    }

    /// Today's age: the entered age plus the whole years since it was
    /// entered, so Biological Age and calorie targets don't go a year
    /// stale after each birthday.
    var age: Int? {
        get { ageAsOf(Date()) }
        set {
            enteredAge = newValue
            ageRecordedAt = newValue == nil ? nil : Date()
        }
    }

    /// Weight as every screen shows it: at most one decimal, with its unit.
    var weightLabel: String? {
        weightKg.map { "\(unit.weightValue($0, fractionDigits: 0...1)) \(unit.weightSuffix)" }
    }

    /// Height as every screen shows it: centimetres to one decimal, or
    /// feet + inches ("5'11\""), rounding total inches first so it never
    /// reads "5'12\"".
    var heightLabel: String? {
        guard let heightCm else { return nil }
        if unit == .metric {
            return "\(heightCm.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))) cm"
        }
        let totalInches = Int((heightCm / 2.54).rounded())
        return "\(totalInches / 12)'\(totalInches % 12)\""
    }

    func ageAsOf(_ date: Date, calendar: Calendar = .current) -> Int? {
        guard let enteredAge else { return nil }
        guard let ageRecordedAt else { return enteredAge }
        let years = calendar.dateComponents([.year], from: ageRecordedAt, to: date).year ?? 0
        return enteredAge + max(0, years)
    }

    /// An age is stored but the date it was entered is not.
    var lacksAgeRecordedAt: Bool { enteredAge != nil && ageRecordedAt == nil }

    /// Stamps metrics saved without `ageRecordedAt` with `date`. Pass
    /// the load date, never an earlier guess such as `memberSince`: the
    /// age may have been entered or corrected since, and an early stamp
    /// would advance it too far.
    func backfillingAgeRecordedAt(_ date: Date) -> BodyMetrics {
        guard lacksAgeRecordedAt else { return self }
        var copy = self
        copy.ageRecordedAt = date
        return copy
    }

    static var unspecified: BodyMetrics {
        BodyMetrics(
            weightKg: nil,
            heightCm: nil,
            age: nil,
            sex: .unspecified,
            activityLevel: .moderate,
            unit: localeDefaultUnit
        )
    }

    /// Falls back to imperial for the four locales that still use it (US,
    /// Liberia, Myanmar) plus the UK where weight in stones/lb is common.
    /// Everywhere else defaults to metric.
    private static var localeDefaultUnit: MeasurementUnit {
        let region = Locale.current.region?.identifier ?? ""
        switch region {
        case "US", "LR", "MM", "GB":
            return .imperial
        default:
            return .metric
        }
    }

    var hasWeight: Bool { weightKg ?? 0 > 0 }
    var hasHeight: Bool { heightCm ?? 0 > 0 }
    var isComplete: Bool { hasWeight && hasHeight && (age ?? 0) > 0 }
}

/// Daily macro targets derived from the user's body stats during onboarding
/// and surfaced on the Meals tab. Stored as integers because they're
/// reference targets — the user doesn't need 0.1 g of protein resolution.
struct NutritionTargets: Codable, Hashable, Sendable {
    var calories: Int
    var proteinG: Int
    var carbsG: Int
    var fatG: Int
    var fiberG: Int
}

/// What makes Today's checklist "done" for water and meals: the day's
/// water goal and the main meals the user actually eats. A missing value
/// decodes to the default, so a blob from a newer build that adds a field
/// still reads.
struct DailyChecklistGoals: Codable, Hashable, Sendable {
    /// Daily water goal in fluid ounces — the unit water is stored in.
    var waterFluidOunces: Double
    /// The meals the checklist counts, in day order. Never empty.
    var meals: [MealCategory]

    static let `default` = DailyChecklistGoals(waterFluidOunces: 100, meals: [.breakfast, .lunch, .dinner])

    /// The default on the unit's own grid: 100 oz, or 3 L rather than
    /// 2.96 L, so every screen shows the same metric goal.
    static func defaultGoals(for unit: MeasurementUnit) -> DailyChecklistGoals {
        DailyChecklistGoals(waterFluidOunces: snappedWater(Self.default.waterFluidOunces, for: unit), meals: Self.default.meals)
    }

    /// The water goals the editor offers, as fluid ounces, by unit: half
    /// a litre or 16 oz up to 6 L / 200 oz.
    static func waterRange(for unit: MeasurementUnit) -> ClosedRange<Double> {
        unit == .metric ? (500 / 29.5735)...(6_000 / 29.5735) : 16...200
    }

    /// A stepped goal on the unit's own grid, 250 mL or a whole ounce, so
    /// stepping from the 100 oz default reads 3.25, 3.5 L rather than
    /// 3.2, 3.5, 3.7 L.
    static func snappedWater(_ fluidOunces: Double, for unit: MeasurementUnit) -> Double {
        let range = waterRange(for: unit)
        let snapped = unit == .metric
            ? (fluidOunces * 29.5735 / 250).rounded() * 250 / 29.5735
            : fluidOunces.rounded()
        return min(max(snapped, range.lowerBound), range.upperBound)
    }

    init(waterFluidOunces: Double, meals: [MealCategory]) {
        self.waterFluidOunces = waterFluidOunces
        self.meals = meals
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        waterFluidOunces = try container.decodeIfPresent(Double.self, forKey: .waterFluidOunces)
            ?? Self.default.waterFluidOunces
        let meals = try container.decodeIfPresent([MealCategory].self, forKey: .meals) ?? []
        self.meals = meals.isEmpty ? Self.default.meals : meals
    }
}

/// Email captured during the onboarding mailing-list step. Stored locally
/// so the address survives a relaunch; pushing it to the spec'd
/// `email_subscribers` Supabase table + Resend welcome email + 7-day
/// pg_cron retargeting is a separate piece of work that needs the
/// backend in place. The local record carries enough context that the
/// eventual sync job can replay the row 1:1 from this struct.
struct EmailSubscription: Codable, Hashable, Sendable {
    let email: String
    let capturedAt: Date
}

/// One bodyweight measurement, stored in canonical metric (kilograms).
/// The Today scroll's weight section renders the trend over the most
/// recent 14 days and exposes the deltas; everything else converts
/// to/from imperial at the UI boundary based on `bodyMetrics.unit`.
struct WeightEntry: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let kg: Double

    init(id: UUID = UUID(), date: Date, kg: Double) {
        self.id = id
        self.date = date
        self.kg = kg
    }
}

/// One workout session in the legacy free-form log
/// (`profile.workoutHistory`). The Train tab's structured workout
/// flow uses `WorkoutSession`/`StoredWorkoutSession` instead — see
/// `DataStore.logWorkout` for the deprecation note. Free-form name
/// (e.g. "Push day", "Hill sprints") plus the spec'd sets/reps/duration
/// fields — intentionally lightweight so this isn't a competing gym
/// app, just enough structure to feed the daily card subtitle and a
/// future Analytics-tab workout summary.
struct WorkoutEntry: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let name: String
    let sets: Int
    let reps: Int
    let durationMinutes: Int

    init(
        id: UUID = UUID(),
        date: Date,
        name: String,
        sets: Int,
        reps: Int,
        durationMinutes: Int
    ) {
        self.id = id
        self.date = date
        self.name = name
        self.sets = sets
        self.reps = reps
        self.durationMinutes = durationMinutes
    }
}

/// Per-day macro and water totals consumed. Keyed by start-of-day so a
/// dose logged at 11:55 pm and another at 12:05 am sit in different
/// daily buckets, matching the dialing the user sees on the Lifestyle
/// rings. Currently populated by the meal-scanner flow; manual logging
/// is a follow-up.
struct DailyConsumption: Codable, Hashable, Sendable {
    var date: Date
    var caloriesKcal: Int
    var proteinG: Int
    var carbsG: Int
    var fatG: Int
    var waterOz: Int
    /// Sub-ounce part of the day's water total, in (-0.5, 0.5]. `waterOz`
    /// stays the rounded whole-ounce total every existing reader uses;
    /// this carries what rounding dropped so metric logs stay exact
    /// (+1 L is 33.81 oz, not 34). Optional so buckets persisted before
    /// it existed decode unchanged and it's omitted from the JSON when nil.
    var waterOzRemainder: Double?

    static func empty(on date: Date, calendar: Calendar = .current) -> DailyConsumption {
        DailyConsumption(
            date: calendar.startOfDay(for: date),
            caloriesKcal: 0,
            proteinG: 0,
            carbsG: 0,
            fatG: 0,
            waterOz: 0
        )
    }
}

struct UserProfile: Codable, Sendable {
    var name: String
    var goals: [String]
    var memberSince: Date
    var healthConnected: Bool
    var hapticFeedbackEnabled: Bool
    var doseRemindersEnabled: Bool
    var biometricLockEnabled: Bool
    var bodyMetrics: BodyMetrics
    /// Calorie + macro targets shown on the Meals tab. Populated from
    /// the onboarding daily-targets screen on first run; the user can edit
    /// the numbers later. Optional so older profiles decode cleanly and so
    /// the Meals tab can detect "not yet computed" and re-prompt.
    var nutritionTargets: NutritionTargets?
    /// Water goal and counted meals for Today's checklist. Nil until the
    /// user changes them; read through `checklistGoalsOrDefault`.
    var checklistGoals: DailyChecklistGoals?
    /// Set when the user opts in on the onboarding email-capture step.
    /// Local-only today; will be drained into Supabase + Resend when the
    /// backend ships.
    var emailSubscription: EmailSubscription?
    /// Bodyweight history surfaced on the Today scroll's weight
    /// sparkline (14-day window). Newest-last so the sparkline
    /// iteration order matches the visual axis without re-sorting on
    /// every render.
    var weightHistory: [WeightEntry]
    /// Filenames (relative to the app's Documents directory) of progress
    /// photos the user has captured. The actual JPEG data lives on disk —
    /// the profile carries only the references so the JSON stays compact.
    var progressPhotoFilenames: [String]
    /// Per-day consumption totals keyed by ISO yyyy-MM-dd start-of-day
    /// strings. Stored as a dictionary so the meal-scanner roll-up can
    /// upsert today's bucket without scanning the array.
    var dailyConsumption: [String: DailyConsumption]
    /// Legacy free-form workout log — see `WorkoutEntry`. The Train
    /// tab's structured flow writes to `StoredWorkoutSession` via
    /// `WorkoutSessionService` instead. Newest-last so callers
    /// iterating forward see chronological order without re-sorting.
    ///
    /// **Deprecated**: `WorkoutLogMigrationService.migrateIfNeeded`
    /// drains this on first launch after Plan C lands and flips the
    /// `workoutLegacyMigrationCompleted` marker. New writes go via
    /// `DataStore.logWorkout`'s now-shimmed implementation, which
    /// constructs a `WorkoutSession` and persists through the
    /// SwiftData repository. Field kept on the schema so older builds
    /// can still read the profile blob — a CloudKit roll-back to a
    /// pre-migration build wouldn't see "missing column" decode errors.
    var workoutHistory: [WorkoutEntry]
    /// Marker set once `WorkoutLogMigrationService` has copied any
    /// existing `workoutHistory` into `StoredWorkoutSession`. Once true
    /// the migration is permanently skipped, so a user who created
    /// post-migration sessions via the new path never has them
    /// duplicated on a subsequent relaunch.
    var workoutLegacyMigrationCompleted: Bool = false
    /// JPEG-encoded profile avatar uploaded from the photo library. Stored
    /// inline so the avatar travels with the profile across exports and
    /// iCloud sync. Compressed before save — see DataStore.updateAvatar.
    var avatarImageData: Data?
    /// Optional short personal bio surfaced on the customization sheet and
    /// the profile header. Free-form, capped at ~280 chars in the UI.
    var bio: String
    /// One of `goals`, marked by the user as their headline focus. Surfaced
    /// at the top of the goals card and used by the home tab to feature
    /// matching peptide recommendations. Empty/nil means no pin.
    var primaryGoal: String?
    /// User-defined foods surfaced in the food library's "My Foods"
    /// tab. Travels on the profile so CloudKit sync carries it across
    /// the user's devices alongside everything else they care about
    /// (targets, weight history). Newest-first so the tab lands on the
    /// just-added food without re-sorting.
    var customFoods: [CustomFood]
    /// Set of food IDs the user has starred in the food library —
    /// barcodes for OFF results, `custom:<uuid>` for `customFoods`.
    /// Encoded as an array on disk because Set lacks a deterministic
    /// JSON ordering; decoded back into a Set so membership checks are
    /// O(1) in the result list.
    var favoriteFoodIDs: Set<String>
    /// Library recipes the user hearted (`LibraryRecipe.id` slugs). They
    /// lead the recipe library and the Meals tab's favourites row.
    var favoriteRecipeIDs: Set<String>
    /// Individual meal log entries — the building block for the per-
    /// category breakdown card and (eventually) HealthKit dietary-
    /// energy samples. The aggregate `dailyConsumption` still drives
    /// the macro rings; this is the per-meal sidecar. Newest-last so
    /// chronological iteration matches the visual log order.
    var mealHistory: [MealEntry]
    /// Legacy carrier of the meal → Apple Health toggle, which earlier
    /// builds synced through the profile. The toggle is device-local now
    /// (`HealthSyncSettings.nutritionEnabledKey`) because Health
    /// permission is granted per device; this value only seeds it once.
    var healthKitNutritionEnabled: Bool
    /// Daily wellness check-ins. One entry per calendar day; a
    /// re-save on the same day replaces the previous entry through
    /// `LifestyleDataLogic.logOutcome`. Newest-last so chronological
    /// iteration matches visual timeline order.
    var outcomeHistory: [OutcomeEntry]
    /// Blood-work entries — the optimisation cohort's signal for
    /// "is this protocol moving real biomarkers?" Multiple entries
    /// per panel allowed (one per draw date); ordering enforced on
    /// the view side. CloudKit-synced so a user can see their full
    /// labs history on any device.
    var labHistory: [LabValue]
    /// Identifier of the timezone the user was in on the last app
    /// launch. Compared against `TimeZone.current` on every launch
    /// so the travel-detection prompt can fire when the user has
    /// crossed into a new zone — either to offer a schedule shift
    /// to local clock, or to keep doses on the origin clock.
    /// Stored as `String` (the IANA identifier) for stable diffs;
    /// `nil` only on a fresh install before the first launch.
    var lastKnownTimezoneIdentifier: String?
    /// Calendar days the streaks treat as kept: a missed day covered
    /// by the monthly freeze, which is spent automatically. Stored as
    /// local `DayKey.compact` strings ("yyyyMMdd") so they match the
    /// engines' day keys in any time zone.
    var streakFreezeDays: Set<String>
    /// Days the user marked "something's missing" in the diary (local
    /// `DayKey.compact`). Their intake stays out of the expenditure
    /// estimate and the weekly numbers (`UncountedDaysEngine`).
    var incompleteDays: Set<String>
    /// Saved recipes — named combinations of one or more foods.
    /// Lets the user one-tap-log a composite meal ("breakfast
    /// bowl") that would otherwise require several separate
    /// food-library taps. Newest-first by updatedAt so the recipe
    /// list reads "what I just edited" on top.
    var recipes: [Recipe]
    /// Free-form journal entries attached to specific protocols
    /// on specific days. The qualitative companion to the
    /// quantitative dose / meal / lab data — captures "felt
    /// great after BPC today" or "side-effect: mild headache"
    /// without the user reaching for a separate notes app.
    var protocolNotes: [ProtocolNote]
    /// User-controlled opt-in for the AI weekly summary feature
    /// (Pro-only, defaults to off — it sends HRV to Anthropic).
    /// Surfaces as a toggle on the Profile → Settings row. `false`
    /// suppresses both the Sunday notification and the Today card.
    /// Profiles saved while the default was on are reset once by
    /// `WeeklySummaryOptInMigration`.
    var weeklySummaryEnabled: Bool
    /// True once the user turned the weekly summary on themselves.
    /// Syncs with the profile, so `WeeklySummaryOptInMigration` running
    /// later on another device leaves that choice alone.
    var weeklySummaryOptInConfirmed: Bool
    /// Cached weekly summaries keyed by ISO week-start ("yyyy-MM-dd"
    /// of the Monday). One entry per generated week — capped on
    /// write to the most-recent 26 weeks so the JSON stays small
    /// (~13 KB at full cap). Health data (HRV), so persisted only in
    /// the device-local `WeeklySummaryLocalStore`, never in iCloud.
    var weeklySummaries: [String: WeeklySummary]
    /// Biology tab preferences — visible / hidden / ordered
    /// biomarkers + intro-seen flag. Defaults so existing
    /// profiles decoded without this field land on
    /// `BiologyConfig.default` cleanly.
    var biologyConfig: BiologyConfig
    /// Today screen arrangement — section order and hidden sections
    /// from the "Edit today" sheet. Defaults so profiles decoded
    /// without this field land on `TodayLayout.default`.
    var todayLayout: TodayLayout
    /// Training preferences (days/week, equipment access, plate
    /// inventory, rest-timer default, auto-progression toggle).
    /// Populated by the redesigned onboarding's "Activity & schedule"
    /// + "Equipment access" steps; nil for profiles created before
    /// the training pivot.
    var trainingPreferences: TrainingPreferences?
    /// User-committed goal completion date, set on the onboarding
    /// "By when?" step. Drives the projection chart's right-axis
    /// label, the ProjectionChart math, and (eventually) a "X weeks
    /// until your goal" surface on Home. Optional so older profiles
    /// decode cleanly and so the field can be edited later without
    /// re-running onboarding.
    var goalDate: Date?
    /// When `goalDate` was last set or cleared, so a sync keeps the newer
    /// choice — including a cleared date — instead of the first non-nil.
    /// Nil on profiles that predate it.
    var goalDateUpdatedAt: Date?
    /// User-defined habits surfaced on Home (Morning Workout, Read 20
    /// pages, …). New-style data — older profiles decode to an empty
    /// list. See `HabitsService` for the streak / heatmap math.
    var habits: [Habit]
    /// Per-day check-ins for each habit. Stored separately from
    /// `habits` so a heavy log (years of daily entries) doesn't bloat
    /// the habit array's diffing cost.
    var habitEntries: [HabitEntry]
    /// One-off and repeating reminders for the rest of life (change the
    /// bed sheets, pay the bills). Not habits: no streaks, no score.
    /// Travels in the habits column; older profiles decode to empty.
    var lifeReminders: [LifeReminder]
    /// Things to work on in free time (learn a language, a side project)
    /// and what was logged toward them. Not habits: no daily check, no
    /// streak. Travel in the habits column; older profiles decode to empty.
    var personalGoals: [PersonalGoal]
    var personalGoalLogs: [PersonalGoalLog]
    /// Cumulative lifetime "Atlas Score" — earned only from real logged
    /// behavior (see `MomentumEngine`). Ratcheted upward by
    /// `DataStore.accrueMomentumIfNeeded`; never decreases. CloudKit-
    /// synced so the level travels with the user across devices.
    var atlasScore: Int
    /// Cached level for `atlasScore`. Derivable from the score, but stored
    /// so a fresh profile starts at level 1 (not a false "Level 1" unlock)
    /// and so level-up detection has a stable baseline across save passes.
    var atlasLevel: Int
    /// Points already banked toward `atlasScore` for `lastMomentumAwardDay`.
    /// Lets accrual be idempotent per day — re-running on the same day only
    /// banks the *increase* over what today already earned, so toggling a
    /// habit off and on can't double-count.
    var momentumAwardedToday: Int
    /// Start-of-day the `momentumAwardedToday` ledger applies to. A new day
    /// resets the ledger to zero before accruing.
    var lastMomentumAwardDay: Date?
    /// Rolling per-day Atlas Score history for the progress trend chart.
    /// Capped to a recent window on write so the profile blob stays small.
    var momentumHistory: [MomentumDayPoint]
    /// Daily supplements checked off on Today, each carrying its own
    /// taken days. Older profiles decode to an empty list. See
    /// `SupplementEngine` for the streak and reminder rules.
    var supplements: [Supplement]
    /// The type the user picked for an Apple Health workout Health
    /// recorded wrongly or vaguely ("Workout"), keyed by the sample's uuid
    /// string, valued by `CardioActivity.rawValue`. Atlas can't change
    /// another app's samples, so the pick is laid over every fetch (see
    /// `WorkoutTypeOverrideStore`). Older profiles decode to empty.
    var workoutTypeOverrides: [String: String]
    /// Compounds the user added to the peptide library. Synced here so the
    /// library matches on every device; `custom-peptides.json` stays this
    /// device's cache. Never edited or deleted, so copies union by id.
    var customPeptides: [Peptide]
    /// The adaptive calorie-targets switch. Nil until a device first saves
    /// it; `DataStore.adaptiveTargetsSetting` then reads the device's
    /// older UserDefaults value.
    var adaptiveTargets: AdaptiveTargetsSetting?
    /// The chosen minimum day and the days it was met. Nil until the
    /// user first changes it or meets it; readers fall back to
    /// `MinimumDay.default`.
    var minimumDay: MinimumDay?
    /// The training period counted on Today ("Day 23 of 84"). Nil until
    /// the user picks a start day.
    var program: ProgramPlan?
    /// Lose, gain or maintain at a weekly rate, which sets the adaptive
    /// calories and the check-in's pace. Nil until the user picks one in
    /// the targets editor.
    var dietPhase: DietPhase?
    /// When the user works. Nil until they first open the work hours
    /// screen; nothing moves around work until it is switched on.
    var workSchedule: WorkSchedule?
    /// Diet, pregnancy and interacting medicines, for personal supplement
    /// advice. Nil until the user first fills them in.
    var healthFacts: HealthFacts?
    /// The pause turned on for sickness, travel or time off, and the days
    /// earlier pauses covered. Nil until the first pause.
    var routinePause: RoutinePause?

    init(
        name: String,
        goals: [String],
        memberSince: Date,
        healthConnected: Bool,
        hapticFeedbackEnabled: Bool = true,
        doseRemindersEnabled: Bool = false,
        biometricLockEnabled: Bool = false,
        bodyMetrics: BodyMetrics = .unspecified,
        nutritionTargets: NutritionTargets? = nil,
        checklistGoals: DailyChecklistGoals? = nil,
        emailSubscription: EmailSubscription? = nil,
        weightHistory: [WeightEntry] = [],
        progressPhotoFilenames: [String] = [],
        dailyConsumption: [String: DailyConsumption] = [:],
        workoutHistory: [WorkoutEntry] = [],
        workoutLegacyMigrationCompleted: Bool = false,
        avatarImageData: Data? = nil,
        bio: String = "",
        primaryGoal: String? = nil,
        customFoods: [CustomFood] = [],
        favoriteFoodIDs: Set<String> = [],
        favoriteRecipeIDs: Set<String> = [],
        mealHistory: [MealEntry] = [],
        healthKitNutritionEnabled: Bool = false,
        outcomeHistory: [OutcomeEntry] = [],
        labHistory: [LabValue] = [],
        lastKnownTimezoneIdentifier: String? = nil,
        streakFreezeDays: Set<String> = [],
        incompleteDays: Set<String> = [],
        recipes: [Recipe] = [],
        protocolNotes: [ProtocolNote] = [],
        weeklySummaryEnabled: Bool = false,
        weeklySummaryOptInConfirmed: Bool = false,
        weeklySummaries: [String: WeeklySummary] = [:],
        biologyConfig: BiologyConfig = .default,
        todayLayout: TodayLayout = .default,
        trainingPreferences: TrainingPreferences? = nil,
        goalDate: Date? = nil,
        goalDateUpdatedAt: Date? = nil,
        habits: [Habit] = [],
        habitEntries: [HabitEntry] = [],
        lifeReminders: [LifeReminder] = [],
        personalGoals: [PersonalGoal] = [],
        personalGoalLogs: [PersonalGoalLog] = [],
        atlasScore: Int = 0,
        atlasLevel: Int = 1,
        momentumAwardedToday: Int = 0,
        lastMomentumAwardDay: Date? = nil,
        momentumHistory: [MomentumDayPoint] = [],
        supplements: [Supplement] = [],
        workoutTypeOverrides: [String: String] = [:],
        customPeptides: [Peptide] = [],
        adaptiveTargets: AdaptiveTargetsSetting? = nil,
        minimumDay: MinimumDay? = nil,
        program: ProgramPlan? = nil,
        dietPhase: DietPhase? = nil,
        workSchedule: WorkSchedule? = nil,
        healthFacts: HealthFacts? = nil,
        routinePause: RoutinePause? = nil
    ) {
        self.name = name
        self.goals = goals
        self.memberSince = memberSince
        self.healthConnected = healthConnected
        self.hapticFeedbackEnabled = hapticFeedbackEnabled
        self.doseRemindersEnabled = doseRemindersEnabled
        self.biometricLockEnabled = biometricLockEnabled
        self.bodyMetrics = bodyMetrics.backfillingAgeRecordedAt(Date())
        self.nutritionTargets = nutritionTargets
        self.checklistGoals = checklistGoals
        self.emailSubscription = emailSubscription
        self.weightHistory = weightHistory
        self.progressPhotoFilenames = progressPhotoFilenames
        self.dailyConsumption = dailyConsumption
        self.workoutHistory = workoutHistory
        self.workoutLegacyMigrationCompleted = workoutLegacyMigrationCompleted
        self.avatarImageData = avatarImageData
        self.bio = bio
        self.primaryGoal = primaryGoal
        self.customFoods = customFoods
        self.favoriteFoodIDs = favoriteFoodIDs
        self.favoriteRecipeIDs = favoriteRecipeIDs
        self.mealHistory = mealHistory
        self.healthKitNutritionEnabled = healthKitNutritionEnabled
        self.outcomeHistory = outcomeHistory
        self.labHistory = labHistory
        self.lastKnownTimezoneIdentifier = lastKnownTimezoneIdentifier
        self.streakFreezeDays = streakFreezeDays
        self.incompleteDays = incompleteDays
        self.recipes = recipes
        self.protocolNotes = protocolNotes
        self.weeklySummaryEnabled = weeklySummaryEnabled
        self.weeklySummaryOptInConfirmed = weeklySummaryOptInConfirmed
        self.weeklySummaries = weeklySummaries
        self.biologyConfig = biologyConfig
        self.todayLayout = todayLayout
        self.trainingPreferences = trainingPreferences
        self.goalDate = goalDate
        self.goalDateUpdatedAt = goalDateUpdatedAt
        self.habits = habits
        self.habitEntries = habitEntries
        self.lifeReminders = lifeReminders
        self.personalGoals = personalGoals
        self.personalGoalLogs = personalGoalLogs
        self.atlasScore = atlasScore
        self.atlasLevel = atlasLevel
        self.momentumAwardedToday = momentumAwardedToday
        self.lastMomentumAwardDay = lastMomentumAwardDay
        self.momentumHistory = momentumHistory
        self.supplements = supplements
        self.workoutTypeOverrides = workoutTypeOverrides
        self.customPeptides = customPeptides
        self.adaptiveTargets = adaptiveTargets
        self.minimumDay = minimumDay
        self.program = program
        self.dietPhase = dietPhase
        self.workSchedule = workSchedule
        self.healthFacts = healthFacts
        self.routinePause = routinePause
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        goals = try container.decode([String].self, forKey: .goals)
        memberSince = try container.decode(Date.self, forKey: .memberSince)
        healthConnected = try container.decode(Bool.self, forKey: .healthConnected)
        hapticFeedbackEnabled = try container.decodeIfPresent(Bool.self, forKey: .hapticFeedbackEnabled) ?? true
        doseRemindersEnabled = try container.decodeIfPresent(Bool.self, forKey: .doseRemindersEnabled) ?? false
        biometricLockEnabled = try container.decodeIfPresent(Bool.self, forKey: .biometricLockEnabled) ?? false
        bodyMetrics = (try container.decodeIfPresent(BodyMetrics.self, forKey: .bodyMetrics) ?? .unspecified)
            .backfillingAgeRecordedAt(Date())
        nutritionTargets = try container.decodeIfPresent(NutritionTargets.self, forKey: .nutritionTargets)
        checklistGoals = try container.decodeIfPresent(DailyChecklistGoals.self, forKey: .checklistGoals)
        emailSubscription = try container.decodeIfPresent(EmailSubscription.self, forKey: .emailSubscription)
        weightHistory = try container.decodeIfPresent([WeightEntry].self, forKey: .weightHistory) ?? []
        progressPhotoFilenames = try container.decodeIfPresent([String].self, forKey: .progressPhotoFilenames) ?? []
        dailyConsumption = try container.decodeIfPresent([String: DailyConsumption].self, forKey: .dailyConsumption) ?? [:]
        workoutHistory = try container.decodeIfPresent([WorkoutEntry].self, forKey: .workoutHistory) ?? []
        workoutLegacyMigrationCompleted = try container.decodeIfPresent(Bool.self, forKey: .workoutLegacyMigrationCompleted) ?? false
        avatarImageData = try container.decodeIfPresent(Data.self, forKey: .avatarImageData)
        bio = try container.decodeIfPresent(String.self, forKey: .bio) ?? ""
        primaryGoal = try container.decodeIfPresent(String.self, forKey: .primaryGoal)
        customFoods = try container.decodeIfPresent([CustomFood].self, forKey: .customFoods) ?? []
        favoriteFoodIDs = Set(
            try container.decodeIfPresent([String].self, forKey: .favoriteFoodIDs) ?? []
        )
        favoriteRecipeIDs = Set(
            try container.decodeIfPresent([String].self, forKey: .favoriteRecipeIDs) ?? []
        )
        mealHistory = try container.decodeIfPresent([MealEntry].self, forKey: .mealHistory) ?? []
        healthKitNutritionEnabled = try container.decodeIfPresent(Bool.self, forKey: .healthKitNutritionEnabled) ?? false
        outcomeHistory = try container.decodeIfPresent([OutcomeEntry].self, forKey: .outcomeHistory) ?? []
        labHistory = try container.decodeIfPresent([LabValue].self, forKey: .labHistory) ?? []
        lastKnownTimezoneIdentifier = try container.decodeIfPresent(String.self, forKey: .lastKnownTimezoneIdentifier)
        streakFreezeDays = Set(
            try container.decodeIfPresent([String].self, forKey: .streakFreezeDays) ?? []
        )
        incompleteDays = Set(
            try container.decodeIfPresent([String].self, forKey: .incompleteDays) ?? []
        )
        recipes = try container.decodeIfPresent([Recipe].self, forKey: .recipes) ?? []
        protocolNotes = try container.decodeIfPresent([ProtocolNote].self, forKey: .protocolNotes) ?? []
        weeklySummaryEnabled = try container.decodeIfPresent(Bool.self, forKey: .weeklySummaryEnabled) ?? false
        weeklySummaryOptInConfirmed = try container.decodeIfPresent(Bool.self, forKey: .weeklySummaryOptInConfirmed) ?? false
        weeklySummaries = try container.decodeIfPresent([String: WeeklySummary].self, forKey: .weeklySummaries) ?? [:]
        biologyConfig = try container.decodeIfPresent(BiologyConfig.self, forKey: .biologyConfig) ?? .default
        todayLayout = try container.decodeIfPresent(TodayLayout.self, forKey: .todayLayout) ?? .default
        trainingPreferences = try container.decodeIfPresent(TrainingPreferences.self, forKey: .trainingPreferences)
        goalDate = try container.decodeIfPresent(Date.self, forKey: .goalDate)
        goalDateUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .goalDateUpdatedAt)
        habits = try container.decodeIfPresent([Habit].self, forKey: .habits) ?? []
        habitEntries = try container.decodeIfPresent([HabitEntry].self, forKey: .habitEntries) ?? []
        lifeReminders = (try? container.decodeIfPresent([LifeReminder].self, forKey: .lifeReminders)) ?? []
        personalGoals = (try? container.decodeIfPresent([PersonalGoal].self, forKey: .personalGoals)) ?? []
        personalGoalLogs = (try? container.decodeIfPresent([PersonalGoalLog].self, forKey: .personalGoalLogs)) ?? []
        atlasScore = try container.decodeIfPresent(Int.self, forKey: .atlasScore) ?? 0
        atlasLevel = try container.decodeIfPresent(Int.self, forKey: .atlasLevel) ?? 1
        momentumAwardedToday = try container.decodeIfPresent(Int.self, forKey: .momentumAwardedToday) ?? 0
        lastMomentumAwardDay = try container.decodeIfPresent(Date.self, forKey: .lastMomentumAwardDay)
        momentumHistory = try container.decodeIfPresent([MomentumDayPoint].self, forKey: .momentumHistory) ?? []
        supplements = try container.decodeIfPresent([Supplement].self, forKey: .supplements) ?? []
        workoutTypeOverrides = try container.decodeIfPresent([String: String].self, forKey: .workoutTypeOverrides) ?? [:]
        customPeptides = try container.decodeIfPresent([Peptide].self, forKey: .customPeptides) ?? []
        adaptiveTargets = try container.decodeIfPresent(AdaptiveTargetsSetting.self, forKey: .adaptiveTargets)
        // A newer build may add a case these can't read: losing the one
        // field beats failing a whole backup or restore point.
        minimumDay = try? container.decodeIfPresent(MinimumDay.self, forKey: .minimumDay)
        program = try? container.decodeIfPresent(ProgramPlan.self, forKey: .program)
        dietPhase = try? container.decodeIfPresent(DietPhase.self, forKey: .dietPhase)
        workSchedule = try? container.decodeIfPresent(WorkSchedule.self, forKey: .workSchedule)
        healthFacts = try? container.decodeIfPresent(HealthFacts.self, forKey: .healthFacts)
        routinePause = try? container.decodeIfPresent(RoutinePause.self, forKey: .routinePause)
    }

    var checklistGoalsOrDefault: DailyChecklistGoals {
        checklistGoals ?? .defaultGoals(for: bodyMetrics.unit)
    }

    static var fresh: UserProfile {
        UserProfile(
            name: "",
            goals: [],
            memberSince: Date(),
            healthConnected: false
        )
    }
}
