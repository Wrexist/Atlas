import Foundation

/// User preferences scoped to training. Lives on `UserProfile` (added
/// as an optional field so existing profiles decode cleanly) and is
/// populated during onboarding's "Activity & schedule" + "Equipment
/// access" steps in the redesigned flow.
///
/// Kept separate from `BodyMetrics` because training prefs change at
/// a different cadence (gym moves, schedule shifts) than body
/// composition.
struct TrainingPreferences: Codable, Hashable, Sendable {
    /// The week's training-days goal, the same number on Today and Train:
    /// the saved days per week, or the default when none is saved or it
    /// is zero.
    static func weeklyTargetDays(_ preferences: TrainingPreferences?) -> Int {
        let days = preferences?.daysPerWeek ?? 0
        return days > 0 ? days : TrainingPreferences().daysPerWeek
    }

    var daysPerWeek: Int
    var preferredDays: Set<Weekday>
    var timeOfDay: PreferredTimeOfDay
    /// Default rest seconds applied when neither the routine nor the
    /// exercise specifies one. 90s lines up with the literature
    /// midpoint for hypertrophy work.
    var restTimerDefault: Int
    /// Kilo plates the user has access to. Drives the plate calculator
    /// and the smallest barbell jump in `ProgressionEngine`. Read through
    /// `plates(for:)`, which picks this or the pound set by display unit.
    var plateInventoryKg: [Double]
    /// Pound plates, nil until edited (reads as the standard pound set).
    /// A separate set rather than a conversion: a 45 lb plate is not a
    /// round number of kilos, and gyms stock one system or the other.
    var plateInventoryLb: [Double]?
    /// Empty-bar weights the user changed, by `BarKind` raw value. One
    /// map per unit for the same reason as the plates; an absent bar
    /// reads as `BarKind.standardWeight(for:)`.
    var barWeightsKg: [String: Double]?
    var barWeightsLb: [String: Double]?
    /// Load steps the user changed, by `LoadStepKind` raw value, one map
    /// per unit like the bar weights; an absent kind reads as
    /// `LoadStepKind.standardStep(for:)`.
    var loadStepsKg: [String: Double]?
    var loadStepsLb: [String: Double]?
    /// When true, sessions that hit the routine's target reps on every
    /// set auto-bump the recommended working weight on the next
    /// occurrence of the exercise.
    var autoProgression: Bool
    /// Whether a short night, a late shift, low recovery in Health or a
    /// low-energy check-in shortens the suggested workout and lowers its
    /// loads. Nil until switched (reads as on), so older profiles decode
    /// unchanged.
    var adaptToRecoveryEnabled: Bool?
    var adaptsToRecovery: Bool { adaptToRecoveryEnabled ?? true }
    /// Equipment categories the user has access to. Filters the
    /// exercise library and the program recommendation engine.
    /// Defaults to `[.bodyweight]` — sensible floor that still lets
    /// the app function before onboarding completes.
    var equipmentAccess: Set<EquipmentKind>
    /// Daily step target, nil until edited. Read through `stepGoal`,
    /// which falls back to `StepGoalEngine.defaultGoal`.
    var dailyStepGoal: Int?
    /// Whether Train's muscle card compares this week's sets per muscle
    /// with the weekly target. Nil until switched (reads as on), so older
    /// profiles decode unchanged.
    var weeklySetTargetsEnabled: Bool?
    /// Whether Today's Now card plans an empty training day (the muscle to
    /// train, or easy cardio). Nil until switched (reads as on).
    var dayPlanEnabled: Bool?
    /// Whether the workout asks for reps left after an exercise's last
    /// set. Nil until switched (reads as on).
    var effortPromptEnabled: Bool?
    /// The calisthenics setup, nil until the intro is finished.
    var calisthenics: CalisthenicsPreferences?
    /// Weekly group classes, nil until the first is added.
    var groupClasses: [GroupClass]?

    init(
        daysPerWeek: Int = 3,
        preferredDays: Set<Weekday> = [],
        timeOfDay: PreferredTimeOfDay = .anytime,
        restTimerDefault: Int = 90,
        plateInventoryKg: [Double] = TrainingPreferences.defaultPlatesKg,
        autoProgression: Bool = true,
        equipmentAccess: Set<EquipmentKind> = [.bodyweight]
    ) {
        self.daysPerWeek = daysPerWeek
        self.preferredDays = preferredDays
        self.timeOfDay = timeOfDay
        self.restTimerDefault = restTimerDefault
        self.plateInventoryKg = plateInventoryKg
        self.autoProgression = autoProgression
        self.equipmentAccess = equipmentAccess
    }

    /// Plates that ship pre-selected for a typical commercial gym (kg).
    /// The user can edit them in Profile → Training.
    static let defaultPlatesKg: [Double] = PlateCalculatorEngine.kilogramPlates

    var stepGoal: Int { StepGoalEngine.goal(stored: dailyStepGoal) }

    var showsWeeklySetTargets: Bool { weeklySetTargetsEnabled ?? true }

    var plansDay: Bool { dayPlanEnabled ?? true }

    var asksEffort: Bool { effortPromptEnabled ?? true }

    /// Plates available in `unit`, in that unit.
    func plates(for unit: MeasurementUnit) -> [Double] {
        unit == .metric ? plateInventoryKg : (plateInventoryLb ?? PlateCalculatorEngine.poundPlates)
    }

    mutating func setPlates(_ plates: [Double], for unit: MeasurementUnit) {
        if unit == .metric { plateInventoryKg = plates } else { plateInventoryLb = plates }
    }

    /// Empty weight of `bar`, in `unit`.
    func barWeight(_ bar: BarKind, unit: MeasurementUnit) -> Double {
        let custom = unit == .metric ? barWeightsKg : barWeightsLb
        return custom?[bar.rawValue] ?? bar.standardWeight(for: unit)
    }

    mutating func setBarWeight(_ weight: Double, for bar: BarKind, unit: MeasurementUnit) {
        if unit == .metric {
            barWeightsKg = (barWeightsKg ?? [:]).merging([bar.rawValue: weight]) { _, new in new }
        } else {
            barWeightsLb = (barWeightsLb ?? [:]).merging([bar.rawValue: weight]) { _, new in new }
        }
    }
}

extension TrainingPreferences {
    /// The step between loads of `kind`, in `unit`.
    func loadStep(_ kind: LoadStepKind, unit: MeasurementUnit) -> Double {
        let custom = unit == .metric ? loadStepsKg : loadStepsLb
        return custom?[kind.rawValue] ?? kind.standardStep(for: unit)
    }

    mutating func setLoadStep(_ step: Double, for kind: LoadStepKind, unit: MeasurementUnit) {
        if unit == .metric {
            loadStepsKg = (loadStepsKg ?? [:]).merging([kind.rawValue: step]) { _, new in new }
        } else {
            loadStepsLb = (loadStepsLb ?? [:]).merging([kind.rawValue: step]) { _, new in new }
        }
    }
}

enum Weekday: String, Codable, CaseIterable, Identifiable, Sendable {
    case monday, tuesday, wednesday, thursday, friday, saturday, sunday

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .monday:    return String(localized: "Mon")
        case .tuesday:   return String(localized: "Tue")
        case .wednesday: return String(localized: "Wed")
        case .thursday:  return String(localized: "Thu")
        case .friday:    return String(localized: "Fri")
        case .saturday:  return String(localized: "Sat")
        case .sunday:    return String(localized: "Sun")
        }
    }

    /// `Calendar` API uses 1=Sunday … 7=Saturday. Map onto our
    /// Monday-first enum so the onboarding picker can compose
    /// against the user's locale calendar without leaking the
    /// 1-indexed numbering through the model.
    var calendarWeekdayValue: Int {
        switch self {
        case .sunday:    return 1
        case .monday:    return 2
        case .tuesday:   return 3
        case .wednesday: return 4
        case .thursday:  return 5
        case .friday:    return 6
        case .saturday:  return 7
        }
    }
}

enum PreferredTimeOfDay: String, Codable, CaseIterable, Identifiable, Sendable {
    case morning, midday, evening, anytime

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .morning:  return String(localized: "Morning")
        case .midday:   return String(localized: "Midday")
        case .evening:  return String(localized: "Evening")
        case .anytime:  return String(localized: "Anytime")
        }
    }

    /// The workout time this choice plans on, minutes after midnight; nil
    /// for anytime, which leaves the time to what Atlas learned.
    var workoutMinute: Int? {
        switch self {
        case .morning: 7 * 60
        case .midday:  11 * 60 + 30
        case .evening: 17 * 60
        case .anytime: nil
        }
    }
}
