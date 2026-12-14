import Foundation

/// One logged set within an exercise within a workout session. Stored
/// inline on `WorkoutExerciseEntry.sets` rather than as its own
/// SwiftData row because (a) reads always pull the whole session and
/// (b) a typical session has 20-40 sets — fine to encode as a JSON
/// blob on the parent.
///
/// Weight is canonicalized to **kilograms** so the persisted history
/// survives a metric/imperial unit toggle. The UI converts on read /
/// write using `MeasurementUnit` from the user's profile.
/// Sanity bounds for manually entered set values. Lower bounds are hard
/// floors — negative weight or reps are never legitimate and would
/// silently subtract from session volume. Upper bounds sit far beyond
/// elite performance (world-record squat ≈ 505 kg) so no real lift is
/// ever rejected; they exist to stop a fat-fingered or pasted "9999"
/// from becoming a permanent personal record. Weight 0 stays valid —
/// it is the bodyweight track (audit Train H3).
enum SetEntryLimits {
    static let weightKg: ClosedRange<Double> = 0...1000
    static let reps: ClosedRange<Int> = 0...500
    /// An hour: past any plank or lever, short of a stopwatch left running.
    static let holdSeconds: ClosedRange<Int> = 0...3600

    static func clampWeightKg(_ value: Double) -> Double {
        guard value.isFinite else { return weightKg.lowerBound }
        return min(max(value, weightKg.lowerBound), weightKg.upperBound)
    }

    static func clampReps(_ value: Int) -> Int {
        min(max(value, reps.lowerBound), reps.upperBound)
    }

    static func clampHoldSeconds(_ value: Int) -> Int {
        min(max(value, holdSeconds.lowerBound), holdSeconds.upperBound)
    }
}

struct SetEntry: Codable, Hashable, Identifiable, Sendable {
    /// Optional additive metadata. Older records retain recorded-load × reps;
    /// equipment names never imply a multiplier.
    struct Measurement: Codable, Hashable, Sendable {
        enum Kind: String, Codable, CaseIterable, Sendable {
            case repetitions, bodyweight, timed, distance, assisted
        }
        enum Load: String, Codable, CaseIterable, Sendable {
            case recorded, total, eachPair, perSide
        }
        var kind: Kind = .repetitions
        var load: Load = .recorded
        var seconds: Double?
        var meters: Double?
    }
    let id: UUID
    /// Position within the parent exercise's set list — 1-indexed for
    /// display. Sets are sorted by `index` on read; mutating the index
    /// is how the user reorders.
    var index: Int
    var weightKg: Double
    var reps: Int
    /// Rate of Perceived Exertion, 1.0–10.0 in half-point increments.
    /// Optional because the user only fills it in when they want to.
    var rpe: Double?
    /// Free-form per-set note (e.g. "form felt off", "knee twinge").
    /// Capped at ~200 chars in the UI.
    var note: String?
    /// True when the user has checked the set off in the active workout
    /// screen. Incomplete sets aren't counted toward volume / PRs.
    var completed: Bool
    /// True for ramp-up sets that shouldn't count toward working volume
    /// or trigger PR detection. Drives the "W" badge on the set row.
    var isWarmup: Bool
    /// Wall-clock timestamp the set was checked off. Nil until completed.
    /// Used to compute realized rest intervals for future analytics.
    var completedAt: Date?
    var measurement: Measurement?
    /// The lifter flagged a joint hurting on this set. Optional so sets
    /// saved before the flag existed still decode; nil reads as no pain.
    var pain: Bool?

    init(
        id: UUID = UUID(),
        index: Int,
        weightKg: Double,
        reps: Int,
        rpe: Double? = nil,
        note: String? = nil,
        completed: Bool = false,
        isWarmup: Bool = false,
        completedAt: Date? = nil,
        measurement: Measurement? = nil,
        pain: Bool? = nil
    ) {
        self.id = id
        self.index = index
        self.weightKg = weightKg
        self.reps = reps
        self.rpe = rpe
        self.note = note
        self.completed = completed
        self.isWarmup = isWarmup
        self.completedAt = completedAt
        self.measurement = measurement
        self.pain = pain
    }

    /// Seconds a hold opens at when it has no target and no history.
    static let defaultHoldSeconds = 20.0

    /// An unlogged hold of `seconds`: no load, no reps.
    static func hold(id: UUID = UUID(), index: Int, seconds: Double) -> SetEntry {
        SetEntry(id: id, index: index, weightKg: 0, reps: 0, measurement: Measurement(kind: .timed, seconds: seconds))
    }

    /// A hold (plank, L-sit, lever) logged in seconds rather than reps.
    var isTimed: Bool {
        measurement?.kind == .timed
    }

    /// Whole seconds held, or the seconds still to hold before it's logged.
    var heldSeconds: Int {
        guard let seconds = measurement?.seconds, seconds.isFinite else { return 0 }
        // Clamped as a Double first: Int() traps past Int.max.
        return Int(min(max(seconds, 0), Double(SetEntryLimits.holdSeconds.upperBound)))
    }

    /// Volume contribution of this set: `weight * reps`, in kg. Zero
    /// for incomplete or warm-up sets so the volume aggregate sums to
    /// the user's working volume only.
    var volumeKg: Double {
        externalVolumeKg ?? 0
    }

    /// The existing live logger edits reps/load. Other measurements must not
    /// silently become rep prescriptions when a saved workout is repeated.
    var supportsRepLogging: Bool {
        measurement == nil || measurement?.kind == .repetitions || measurement?.kind == .bodyweight
    }

    /// True when `weightKg` is everything on the bar, so the plate
    /// calculator can split it — not a per-side or per-hand figure.
    var isWholeBarLoad: Bool {
        guard let measurement else { return true }
        return measurement.kind == .repetitions && (measurement.load == .recorded || measurement.load == .total)
    }

    var externalVolumeKg: Double? {
        guard completed, !isWarmup, weightKg.isFinite, weightKg > 0, reps > 0,
              measurement == nil || measurement?.kind == .repetitions || measurement?.kind == .bodyweight
        else { return nil }
        // Per-side records describe one side's recorded reps, not an implied pair.
        let multiplier = measurement?.load == .eachPair ? 2.0 : 1.0
        let result = weightKg * Double(reps) * multiplier
        return result.isFinite ? result : nil
    }

    /// Epley 1RM estimate for the working load. Returns `nil` for
    /// warm-up sets, incomplete sets, 0 reps, or more reps than Epley
    /// holds for — 60 kg × 40 would otherwise claim a 140 kg max.
    var estimatedOneRepMaxKg: Double? {
        guard completed, !isWarmup, reps > 0, reps <= Self.maxEstimableReps, weightKg > 0,
              measurement == nil || measurement?.kind == .repetitions else { return nil }
        if reps == 1 { return weightKg }
        return weightKg * (1.0 + Double(reps) / 30.0)
    }

    /// Past about a dozen reps a set tests endurance, not strength.
    static let maxEstimableReps = 12
}
