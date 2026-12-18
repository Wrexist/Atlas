import Foundation

/// Lose, gain or maintain at a planned weekly rate, as a share of body
/// weight. The adaptive targets set calories from it and the weekly
/// check-in compares the scale against it. Rides the profile blob
/// (`ProfileExtension`), so no new CloudKit field.
struct DietPhase: Codable, Equatable, Sendable {
    enum Direction: String, Codable, CaseIterable, Identifiable, Sendable {
        case lose, maintain, gain

        var id: String { rawValue }

        var title: String {
            switch self {
            case .lose:     return String(localized: "Lose weight")
            case .maintain: return String(localized: "Maintain weight")
            case .gain:     return String(localized: "Gain weight")
            }
        }

        /// The protein and calorie strategy the direction stands for.
        var intent: NutritionMath.GoalIntent {
            switch self {
            case .lose:     return .deficit
            case .maintain: return .maintenance
            case .gain:     return .surplus
            }
        }

        /// The rates coaching supports, in hundredths of a percent.
        var recommendedBasisPoints: ClosedRange<Int> {
            switch self {
            case .lose:     return 25...100
            case .maintain: return 0...0
            case .gain:     return 10...50
            }
        }

        /// What the stepper allows: a little past the recommended range,
        /// which then shows a warning.
        var allowedBasisPoints: ClosedRange<Int> {
            switch self {
            case .lose:     return 10...150
            case .maintain: return 0...0
            case .gain:     return 5...100
            }
        }

        var defaultBasisPoints: Int {
            switch self {
            case .lose:     return 50
            case .maintain: return 0
            case .gain:     return 25
            }
        }

        /// -1 when losing, 0 when maintaining, +1 when gaining.
        var sign: Double {
            switch self {
            case .lose:     return -1
            case .maintain: return 0
            case .gain:     return 1
            }
        }
    }

    var direction: Direction
    /// Planned weekly change in hundredths of a percent of body weight
    /// (50 = 0.50 %). Whole numbers, so the stepper's 0.05 % steps compare
    /// exactly. 0 when maintaining.
    var weeklyBasisPoints: Int
    /// When the phase was last changed, so a sync keeps the newer one.
    var updatedAt: Date

    static let stepBasisPoints = 5

    init(direction: Direction, weeklyBasisPoints: Int? = nil, updatedAt: Date) {
        self.direction = direction
        self.weeklyBasisPoints = weeklyBasisPoints ?? direction.defaultBasisPoints
        self.updatedAt = updatedAt
    }

    /// The weekly rate as a fraction of body weight (0.005 = 0.5 %).
    var weeklyFraction: Double { Double(weeklyBasisPoints) / 10_000 }

    var isRecommendedRate: Bool { direction.recommendedBasisPoints.contains(weeklyBasisPoints) }

    /// Planned change in kg a week at `weightKg`; negative when losing.
    func weeklyChangeKg(atKg weightKg: Double) -> Double {
        direction.sign * weightKg * weeklyFraction
    }

    /// Calories a day above (positive) or below maintenance that move the
    /// scale at the planned rate.
    func dailyCalorieOffset(atKg weightKg: Double) -> Double {
        weeklyChangeKg(atKg: weightKg) * AdaptiveTDEEEngine.kcalPerKg / 7
    }

    /// Goals where keeping muscle matters more than losing fast.
    static let muscleGoals: Set<String> = ["buildMuscle", "recomp"]

    /// Daily deficits above about 500 kcal stopped lean-mass gains in
    /// training studies (Murphy & Koehler 2022, Scand J Med Sci Sports
    /// 32:125); 0.5 % of body weight a week is the lower cap for anyone
    /// under about 91 kg, so whichever is smaller applies.
    static let muscleDeficitCapKcal: Double = 500
    static let muscleRateCapBasisPoints = 50

    /// True when losing this fast likely slows muscle growth on a
    /// muscle goal. Only drives a note in the editor; it never changes
    /// the target.
    func slowsMuscleGain(atKg weightKg: Double?, goalRaw: String?) -> Bool {
        guard let goalRaw, Self.muscleGoals.contains(goalRaw) else { return false }
        return isSteepDeficit(atKg: weightKg)
    }

    /// Losing faster than the muscle caps above, whatever the goal. Today's
    /// plan stops asking for extra sets then: the deficit, not the volume,
    /// limits growth.
    func isSteepDeficit(atKg weightKg: Double?) -> Bool {
        guard direction == .lose else { return false }
        if weeklyBasisPoints > Self.muscleRateCapBasisPoints { return true }
        guard let weightKg, weightKg > 0 else { return false }
        return -dailyCalorieOffset(atKg: weightKg) > Self.muscleDeficitCapKcal
    }

    /// The least deficit `steepDeficitKcal` calls steep.
    static let steepDeficitFloorKcal: Double = 300

    /// The daily deficit past which eating, not a plan, counts as a steep
    /// cut at `weightKg`: the smaller of the two muscle caps above, or the
    /// calorie cap alone when the weight isn't known. Never under
    /// `steepDeficitFloorKcal`, so a light body's ordinary cut, or a
    /// logging gap, isn't read as a steep one.
    static func steepDeficitKcal(atKg weightKg: Double?) -> Double {
        guard let weightKg, weightKg > 0 else { return muscleDeficitCapKcal }
        let rateCap = weightKg * Double(muscleRateCapBasisPoints) / 10_000 * AdaptiveTDEEEngine.kcalPerKg / 7
        return max(steepDeficitFloorKcal, min(muscleDeficitCapKcal, rateCap))
    }

    /// The same phase with nothing changed but the timestamp.
    func isSame(as other: DietPhase) -> Bool {
        direction == other.direction && weeklyBasisPoints == other.weeklyBasisPoints
    }
}
