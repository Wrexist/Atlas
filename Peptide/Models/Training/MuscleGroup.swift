import Foundation

/// Collapsed taxonomy behind the Train tab filter tiles. The
/// underlying dataset uses 17 raw muscle strings; we keep the raw
/// strings on `Exercise` for the detail screen and only collapse at
/// the filter layer so the UI stays clean without losing information.
enum MuscleGroup: String, CaseIterable, Codable, Identifiable, Sendable {
    case chest
    case back
    case shoulders
    case arms
    case legs
    case glutes
    case core
    case fullBody
    /// Cardio and plyometrics. The raw value predates the mobility split
    /// and stays, because custom exercises store it.
    case cardioMobility
    case mobility

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .chest:          return String(localized: "Chest")
        case .back:           return String(localized: "muscle.back", defaultValue: "Back")
        case .shoulders:      return String(localized: "Shoulders")
        case .arms:           return String(localized: "Arms")
        case .legs:           return String(localized: "Legs")
        case .glutes:         return String(localized: "Glutes")
        case .core:           return String(localized: "Core")
        case .fullBody:       return String(localized: "Full Body")
        case .cardioMobility: return String(localized: "Cardio")
        case .mobility:       return String(localized: "Mobility")
        }
    }

    /// A raw dataset muscle, or one of this enum's raw values (which older
    /// custom exercises store), as the app names it. Matched without case.
    static func displayName(forRawMuscle raw: String) -> String {
        if let group = allCases.first(where: { $0.rawValue.lowercased() == raw.lowercased() }) {
            return group.displayName
        }
        switch raw.lowercased() {
        case "quadriceps":  return String(localized: "Quads")
        case "abdominals":  return String(localized: "Abs")
        case "middle back": return String(localized: "Mid back")
        case "lower back":  return String(localized: "Lower back")
        case "lats":        return String(localized: "Lats")
        case "traps":       return String(localized: "Traps")
        case "neck":        return String(localized: "Neck")
        case "biceps":      return String(localized: "Biceps")
        case "triceps":     return String(localized: "Triceps")
        case "forearms":    return String(localized: "Forearms")
        case "hamstrings":  return String(localized: "Hamstrings")
        case "calves":      return String(localized: "Calves")
        case "adductors":   return String(localized: "Adductors")
        case "abductors":   return String(localized: "Abductors")
        default: return raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }

    /// The muscles a custom exercise can name: the dataset's own, which
    /// light only their heads, rather than whole regions like `arms`, so a
    /// custom curl counts as biceps work and not triceps too. The last
    /// three are whole-body kinds with no single muscle.
    static let customExerciseMuscles: [String] = [
        "chest", "shoulders", "biceps", "triceps", "forearms",
        "lats", "middle back", "lower back", "traps", "neck",
        "abdominals", "quadriceps", "hamstrings", "glutes", "calves",
        "adductors", "abductors",
        MuscleGroup.fullBody.rawValue, MuscleGroup.cardioMobility.rawValue, MuscleGroup.mobility.rawValue,
    ]

    /// Maps a raw dataset muscle string (e.g. "lats", "middle back",
    /// "quadriceps") to its collapsed group. Returns `nil` for
    /// unrecognized strings so callers can decide whether to fall
    /// through to `.fullBody` (compound) or just skip the exercise.
    /// Also accepts this enum's own raw values, which custom exercises
    /// store as their muscles.
    static func fromRaw(_ raw: String) -> MuscleGroup? {
        switch raw.lowercased() {
        case "chest":                                            return .chest
        case "back", "lats", "middle back", "lower back",
             "traps":                                            return .back
        case "shoulders", "neck":                                return .shoulders
        case "arms", "biceps", "triceps", "forearms":            return .arms
        case "legs", "quadriceps", "hamstrings", "calves",
             "adductors":                                        return .legs
        // Abductors (gluteus medius/minimus) anatomically sit with the
        // glutes — `AnatomicalMuscle.fromRaw` already maps them that
        // way, so the collapsed group matches (audit Train M5).
        case "glutes", "abductors":                              return .glutes
        case "core", "abdominals":                               return .core
        case "fullbody":                                         return .fullBody
        case "cardiomobility", "cardio":                         return .cardioMobility
        case "mobility":                                         return .mobility
        default:                                                 return nil
        }
    }
}
