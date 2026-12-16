import Foundation

/// Today's result: how much of the user's own plan the day held, 0 to 100.
/// Behaviour only, as `WinsEngine` counts it: moving, eating to the
/// targets, bed on time, logging and the habits. Never a reading such as
/// sleep score, HRV or energy, which the user can't simply do.
///
/// Each part's weight is shared out over the parts that apply today, so a
/// day without a protein target or a planned bedtime isn't marked down for
/// it. A paused day, or one with nothing in it, gets no number at all:
/// the result never shows a zero.
enum DayScoreEngine {
    enum Part: String, Codable, CaseIterable, Sendable {
        case move, protein, bedtime, calories, logging, habits

        /// Out of 100 across all six.
        var weight: Double {
            switch self {
            case .move: 30
            case .protein: 25
            case .bedtime: 15
            case .calories, .logging, .habits: 10
            }
        }

        var title: String {
            switch self {
            case .move: String(localized: "Movement")
            case .protein: String(localized: "Protein")
            case .bedtime: String(localized: "Bedtime")
            case .calories: String(localized: "Calories")
            case .logging: String(localized: "Logging", comment: "Day result part: meals logged")
            case .habits: String(localized: "Habits")
            }
        }

        var systemImage: String {
            switch self {
            case .move: "figure.walk"
            case .protein: "fork.knife"
            case .bedtime: "bed.double.fill"
            case .calories: "flame.fill"
            case .logging: "square.and.pencil"
            case .habits: "checkmark.circle.fill"
            }
        }
    }

    /// Labels, not grades: every band shares the one accent colour.
    enum Band: String, Codable, CaseIterable, Sendable {
        case top, strong, good, counts

        static func forScore(_ score: Int) -> Band {
            switch score {
            case 85...: .top
            case 70..<85: .strong
            case 50..<70: .good
            default: .counts
            }
        }

        var title: String {
            switch self {
            case .top: String(localized: "Top day")
            case .strong: String(localized: "Strong day")
            case .good: String(localized: "Good day")
            case .counts: String(localized: "The day counts")
            }
        }
    }

    struct PartCredit: Codable, Equatable, Sendable {
        let part: Part
        /// 0...1.
        let credit: Double
    }

    /// Today's facts, all from what Today already derives.
    struct Input: Equatable, Sendable {
        /// A routine pause (sick, travel, time off) covers the day.
        var isPaused = false
        var workoutDone = false
        /// A training day by the week's plan.
        var workoutPlanned = false
        /// Last night's close (or "Not today") made today a rest day.
        var plannedRest = false
        /// Nil without Health step data.
        var steps: Double?
        var stepGoal = StepGoalEngine.defaultGoal
        var proteinEatenG = 0
        var proteinTargetG: Int?
        var caloriesEaten = 0
        var calorieTarget: Int?
        var mealsLogged = 0
        /// "Is today's log complete?" as answered at the close; nil when
        /// it wasn't asked or answered. A no leaves the food parts out:
        /// a log the user says is missing meals can't judge the day's
        /// protein or calories.
        var loggedEverything: Bool?
        /// Minutes past the planned bedtime that Health saw sleep start;
        /// negative is early. Nil without a planned bedtime or a sleep start.
        var bedtimeMinutesLate: Int?
        var habitsDue = 0
        var habitsDone = 0
        var dosesDue = 0
        var dosesDone = 0
    }

    /// Calories count in full within this share of the target, and fall
    /// to nothing at `calorieZeroShare`.
    static let calorieFullShare = WinsEngine.calorieTolerance
    static let calorieZeroShare = 0.3
    /// In bed within the wins card's grace counts in full; the credit
    /// falls to nothing at this many minutes late.
    static let bedtimeGraceMinutes = Int(WinsEngine.bedtimeGrace / 60)
    static let bedtimeZeroMinutes = 90
    /// Two meals logged is a logged day.
    static let mealsForFullLogging = 2
    /// A part at or above this credit reads as earned.
    static let earnedCredit = 0.8

    /// Nil when the day is paused, nothing applies or nothing was done.
    static func result(_ input: Input) -> DayResult? {
        guard !input.isPaused else { return nil }
        let credits = Part.allCases.compactMap { part in
            credit(part, input).map { PartCredit(part: part, credit: min(1, max(0, $0))) }
        }
        let applied = credits.reduce(0) { $0 + $1.part.weight }
        let earned = credits.reduce(0) { $0 + $1.part.weight * $1.credit }
        guard applied > 0, earned > 0 else { return nil }
        let score = min(100, max(1, Int((earned / applied * 100).rounded())))
        return DayResult(score: score, band: .forScore(score), credits: credits)
    }

    /// The part's credit today, or nil when it doesn't apply.
    static func credit(_ part: Part, _ input: Input) -> Double? {
        switch part {
        case .move:
            return moveCredit(input)
        case .protein:
            guard input.loggedEverything != false else { return nil }
            return share(input.proteinEatenG, of: input.proteinTargetG)
        case .bedtime:
            return input.bedtimeMinutesLate.map { bedtimeCredit(minutesLate: $0) }
        case .calories:
            guard input.loggedEverything != false, input.caloriesEaten > 0 else { return nil }
            return calorieCredit(eaten: input.caloriesEaten, target: input.calorieTarget)
        case .logging:
            // "Logged everything" on a day with no meals is no log at all.
            if input.loggedEverything == true, input.mealsLogged > 0 { return 1 }
            return min(1, Double(input.mealsLogged) / Double(mealsForFullLogging))
        case .habits:
            return share(input.habitsDone + input.dosesDone, of: input.habitsDue + input.dosesDue)
        }
    }

    /// A workout, or a rest day planned the night before, is the whole
    /// part; otherwise steps count toward it.
    private static func moveCredit(_ input: Input) -> Double? {
        if input.workoutDone || input.plannedRest { return 1 }
        guard input.workoutPlanned || input.steps != nil else { return nil }
        return StepGoalEngine.progress(steps: input.steps ?? 0, goal: input.stepGoal)
    }

    private static func share(_ done: Int, of target: Int?) -> Double? {
        guard let target, target > 0 else { return nil }
        return Double(done) / Double(target)
    }

    static func calorieCredit(eaten: Int, target: Int?) -> Double? {
        guard let target, target > 0 else { return nil }
        let off = abs(Double(eaten - target)) / Double(target)
        guard off > calorieFullShare else { return 1 }
        return max(0, 1 - (off - calorieFullShare) / (calorieZeroShare - calorieFullShare))
    }

    static func bedtimeCredit(minutesLate: Int) -> Double {
        guard minutesLate > bedtimeGraceMinutes else { return 1 }
        let span = Double(bedtimeZeroMinutes - bedtimeGraceMinutes)
        return max(0, 1 - Double(minutesLate - bedtimeGraceMinutes) / span)
    }

    /// Minutes from the planned bedtime to sleep start; nil without both,
    /// or when the sleep start belongs to another night.
    static func bedtimeMinutesLate(planned: Date?, sleepStart: Date?) -> Int? {
        guard let planned, let sleepStart, WinsEngine.isSameNight(sleepStart, planned: planned) else { return nil }
        return Int((sleepStart.timeIntervalSince(planned) / 60).rounded())
    }

    // MARK: - Comparison

    /// The one chip under the score. Only ever upward: a day below the
    /// week's average gets none.
    enum Comparison: Equatable, Sendable {
        /// The first week: "Day 3".
        case day(Int)
        case personalBest
        case bestThisWeek
        case aboveAverage(Int)
    }

    /// Scored days before a personal best can be named.
    static let personalBestAfterDays = 7

    /// `earlier` is every scored day before today; `lastWeek` the scores
    /// of the seven days before today.
    static func comparison(score: Int, earlier: [Int], lastWeek: [Int]) -> Comparison? {
        guard earlier.count >= personalBestAfterDays else { return .day(earlier.count + 1) }
        if score > (earlier.max() ?? 0) { return .personalBest }
        guard let best = lastWeek.max() else { return nil }
        if score >= best { return .bestThisWeek }
        let average = Double(lastWeek.reduce(0, +)) / Double(lastWeek.count)
        let above = score - Int(average.rounded())
        return above > 0 ? .aboveAverage(above) : nil
    }
}
