import Foundation

/// The easier first weeks back after a break from lifting: after 14 days
/// or more without a finished workout, week 1 runs at 85 % of the last
/// working load with two thirds of the sets, week 2 at 95 %, then normal
/// progression. A pause the user turned on is days without a workout too,
/// so it counts the same way. A sick pause of 3 days or more eases the
/// next two sessions too, however short the gap: at 95 %, or the first
/// week's 85 % after a week or more sick. Pure, so every rule is pinned by
/// a test.
///
/// After a 10-week break, untrained adults lost strength and size but in
/// the first 5 weeks back regained faster than new trainees, level with
/// continuous trainers by week 20 (RCT, n = 42, Scand J Med Sci Sports
/// 2024). A short ramp is enough; muscle memory does the rest.
enum ReturnRampEngine {
    enum Step: Equatable, Sendable {
        case firstWeek, secondWeek

        var adjustment: ProgressionEngine.Adjustment {
            switch self {
            case .firstWeek: .returnFirstWeek
            case .secondWeek: .returnSecondWeek
            }
        }
    }

    struct Ramp: Equatable, Sendable {
        let step: Step
        /// Whole days between the last workout before the break and the
        /// first one back, or today while the break still runs. After a
        /// sick pause, the days it covered.
        let daysOff: Int
        /// The ramp comes from a sick pause rather than days without a
        /// workout.
        var afterIllness = false
    }

    static let minimumGapDays = 14
    /// From six weeks off, each step lasts two weeks instead of one.
    static let longGapDays = 42
    static let stepDays = 7
    static let longStepDays = 14
    static let firstWeekLoadFactor = 0.85
    static let secondWeekLoadFactor = 0.95
    static let setFactor = 2.0 / 3.0
    static let minimumSets = 2
    /// A sick pause this long or longer eases the sessions after it.
    static let minimumSickDays = 3
    /// From a week sick, those sessions take the first week's step.
    static let longSickDays = 7
    /// How many sessions back a sick pause eases.
    static let sessionsAfterIllness = 2

    /// The ramp a workout at `now` falls in: the break's, or the sick
    /// pause's (`afterIllness`) when it is the gentler of the two. A first
    /// week after a long break is already the gentlest step.
    static func ramp(workoutDays: [Date], pause: RoutinePause?, now: Date, calendar: Calendar) -> Ramp? {
        let gap = ramp(workoutDays: workoutDays, now: now, calendar: calendar)
        if gap?.step == .firstWeek { return gap }
        return afterIllness(pause: pause, workoutDays: workoutDays, now: now, calendar: calendar) ?? gap
    }

    /// The ramp after a sick pause of `minimumSickDays` or more, for the
    /// first `sessionsAfterIllness` workout days from the day it ended
    /// (or while it still runs). Nil for any other pause or once those
    /// sessions are done, so the loads come back over two sessions instead
    /// of all at once.
    static func afterIllness(pause: RoutinePause?, workoutDays: [Date], now: Date, calendar: Calendar) -> Ramp? {
        // An injury with no area kept the user off like an illness; one
        // placed on an area was trained around, and that area has its own
        // carry-over week (`InjuryEngine`).
        guard let pause, pause.reason == .sick || (pause.reason == .injured && pause.area == nil) else { return nil }
        let today = calendar.startOfDay(for: now)
        let firstSick = firstPausedDay(endingRunAt: calendar.startOfDay(for: pause.start), in: pause, calendar: calendar)
        // Ended early, the pause keeps today; otherwise it ends at midnight.
        let lastSick = calendar.startOfDay(for: pause.resumeAt.addingTimeInterval(-1))
        let sickDays = dayCount(from: firstSick, to: lastSick, calendar: calendar) + 1
        guard sickDays >= minimumSickDays, firstSick <= today else { return nil }
        let firstBack = calendar.startOfDay(for: pause.resumeAt)
        let back = Set(workoutDays.map { calendar.startOfDay(for: $0) }).filter { $0 >= firstBack && $0 <= today }
        guard back.count < sessionsAfterIllness else { return nil }
        return Ramp(step: sickDays >= longSickDays ? .firstWeek : .secondWeek, daysOff: sickDays, afterIllness: true)
    }

    /// The first day of the run of paused days leading up to `day`, so a
    /// second sick pause started right after the first counts both:
    /// starting a pause moves its `start` to now.
    private static func firstPausedDay(endingRunAt day: Date, in pause: RoutinePause, calendar: Calendar) -> Date {
        var first = day
        while let previous = calendar.date(byAdding: .day, value: -1, to: first).map({ calendar.startOfDay(for: $0) }),
              pause.dayKeys.contains(DayKey.compact(previous, calendar: calendar)) {
            first = previous
        }
        return first
    }

    /// The ramp a workout at `now` falls in, read from the days of the
    /// user's finished workouts. Nil without any workout before (nothing
    /// to ramp back to), without a break, or once the ramp has run out.
    static func ramp(workoutDays: [Date], now: Date, calendar: Calendar) -> Ramp? {
        let today = calendar.startOfDay(for: now)
        let days = Set(workoutDays.map { calendar.startOfDay(for: $0) }).filter { $0 <= today }.sorted()
        guard let last = days.last else { return nil }
        let sinceLast = dayCount(from: last, to: today, calendar: calendar)
        if sinceLast >= minimumGapDays { return Ramp(step: .firstWeek, daysOff: sinceLast) }
        guard let back = days.indices.dropFirst().last(where: { index in
            dayCount(from: days[index - 1], to: days[index], calendar: calendar) >= minimumGapDays
        }) else { return nil }
        let daysOff = dayCount(from: days[back - 1], to: days[back], calendar: calendar)
        let step = daysOff >= longGapDays ? longStepDays : stepDays
        switch dayCount(from: days[back], to: today, calendar: calendar) {
        case ..<step: return Ramp(step: .firstWeek, daysOff: daysOff)
        case ..<(2 * step): return Ramp(step: .secondWeek, daysOff: daysOff)
        default: return nil
        }
    }

    /// Two thirds of the working sets, rounded, never under two and never
    /// more than there were.
    static func setCount(working: Int) -> Int {
        min(working, max(minimumSets, Int((Double(working) * setFactor).rounded())))
    }

    /// Drops the last pending working sets down to `setCount`. Warm-ups,
    /// logged sets and sets that don't log reps stay.
    static func trimmed(_ sets: [SetEntry]) -> [SetEntry] {
        let working = sets.filter { !$0.isWarmup && $0.supportsRepLogging }
        var surplus = working.count - setCount(working: working.count)
        let kept = sets.reversed().filter { set in
            guard surplus > 0, !set.completed, !set.isWarmup, set.supportsRepLogging else { return true }
            surplus -= 1
            return false
        }
        return Array(kept.reversed())
    }

    /// Puts back the working sets `trimmed` dropped, up to `target`, at
    /// the `seeded` load. Only an exercise left as it was trimmed: nothing
    /// logged, every working set still at `seeded`, and `setCount` of them.
    static func restored(_ sets: [SetEntry], to target: Int, seeded: ProgressionEngine.Suggestion) -> [SetEntry] {
        let working = sets.filter { !$0.isWarmup && $0.supportsRepLogging }
        guard let last = working.last,
              working.count < target,
              working.count == setCount(working: target),
              !sets.contains(where: \.completed),
              working.allSatisfy({ $0.weightKg == seeded.weightKg && $0.reps == seeded.reps })
        else { return sets }
        let lastIndex = sets.last?.index ?? 0
        return sets + (1...(target - working.count)).map { offset in
            SetEntry(index: lastIndex + offset, weightKg: seeded.weightKg, reps: seeded.reps, measurement: last.measurement)
        }
    }

    /// Drops the sets `restored` put back when the first week's ramp comes
    /// back on. Only an exercise left as it was restored: nothing logged,
    /// `target` working sets, every one still at `seeded`.
    static func retrimmed(_ sets: [SetEntry], from target: Int, seeded: ProgressionEngine.Suggestion) -> [SetEntry] {
        let working = sets.filter { !$0.isWarmup && $0.supportsRepLogging }
        guard working.count == target,
              !sets.contains(where: \.completed),
              working.allSatisfy({ $0.weightKg == seeded.weightKg && $0.reps == seeded.reps })
        else { return sets }
        return trimmed(sets)
    }

    private static func dayCount(from start: Date, to end: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }
}
