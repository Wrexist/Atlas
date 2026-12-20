import Foundation

/// Turns the user's weekly group classes into what the rest of Train reads:
/// when the next one is, which muscles it tires (so the session builder and
/// Today's plan leave them alone), which days to mark, and how often the
/// user actually went. Pure, so every case is pinned by a test.
enum GroupClassEngine {
    struct Occurrence: Equatable, Sendable {
        let classID: UUID
        let name: String
        let kind: GroupClass.Kind
        let start: Date
        let end: Date
        /// Marked missed: shown, but it tires nothing.
        var isSkipped = false
    }

    /// Longer than the slowest recovery window (72 h, stretched to 90 h at low readiness).
    private static let lookBackDays = 4

    /// What a class asks of each head, in hard sets per hour. A heuristic
    /// like `MuscleRecoveryEngine.legSetsPerHour`, not a measured dose: a
    /// barbell class is light loads for many reps, so a full-body hour
    /// counts as about a third of a hard session on the legs and a quarter
    /// on the upper body.
    static func setsPerHour(_ kind: GroupClass.Kind) -> [AnatomicalMuscle: Double] {
        switch kind {
        case .barbell:
            return [
                .quadRectus: 3, .quadLateralis: 3, .quadMedialis: 3, .glutes: 3,
                .hamstringLateral: 2, .hamstringMedial: 2, .gastrocnemius: 1, .soleus: 1,
                .pecSternal: 2, .pecClavicular: 2, .lats: 2, .rhomboids: 1, .trapsUpper: 1, .lowerBack: 1,
                .deltAnterior: 2, .deltLateralFront: 2, .deltPosterior: 1.5,
                .biceps: 2, .tricepsLong: 2, .tricepsLateral: 2, .abdominals: 1.5,
            ]
        case .cycling:
            return [
                .quadRectus: 2, .quadLateralis: 2, .quadMedialis: 2, .glutes: 2,
                .hamstringLateral: 1, .hamstringMedial: 1, .gastrocnemius: 1, .soleus: 1,
            ]
        case .circuit:
            return [
                .quadRectus: 2, .quadLateralis: 2, .quadMedialis: 2, .glutes: 2,
                .hamstringLateral: 1, .hamstringMedial: 1, .pecSternal: 1, .deltAnterior: 1,
                .tricepsLong: 1, .abdominals: 1.5,
            ]
        case .other:
            return [:]
        }
    }

    /// Every occurrence that starts on a day in `from...through`, skipped
    /// days left out unless `includeSkipped`.
    static func occurrences(
        of groupClass: GroupClass,
        from: Date,
        through: Date,
        includeSkipped: Bool = false,
        calendar: Calendar
    ) -> [Occurrence] {
        let first = max(calendar.startOfDay(for: from), calendar.startOfDay(for: groupClass.startDay))
        let last = calendar.startOfDay(for: through)
        let skipped = Set(groupClass.skippedDays.map { calendar.startOfDay(for: $0) })
        var result: [Occurrence] = []
        var day = first
        while day <= last {
            defer { day = calendar.date(byAdding: .day, value: 1, to: day) ?? last.addingTimeInterval(1) }
            guard calendar.component(.weekday, from: day) == groupClass.weekday.calendarWeekdayValue,
                  includeSkipped || !skipped.contains(day),
                  let start = calendar.date(bySettingHour: groupClass.startMinute / 60, minute: groupClass.startMinute % 60, second: 0, of: day),
                  let end = calendar.date(byAdding: .minute, value: groupClass.durationMinutes, to: start)
            else { continue }
            result.append(Occurrence(
                classID: groupClass.id, name: groupClass.name, kind: groupClass.kind,
                start: start, end: end, isSkipped: skipped.contains(day)
            ))
        }
        return result
    }

    /// The next class that hasn't ended, within two weeks. A skipped one
    /// still counts, so the card can offer to undo the skip.
    static func next(_ classes: [GroupClass], now: Date, calendar: Calendar) -> Occurrence? {
        guard let horizon = calendar.date(byAdding: .day, value: 14, to: now) else { return nil }
        return classes
            .flatMap { occurrences(of: $0, from: now, through: horizon, includeSkipped: true, calendar: calendar) }
            .filter { $0.end > now }
            .min { $0.start < $1.start }
    }

    /// Days with a class, for the calendar. Skipped days leave their mark.
    static func days(of classes: [GroupClass], from: Date, through: Date, calendar: Calendar) -> Set<Date> {
        Set(classes.flatMap { occurrences(of: $0, from: from, through: through, includeSkipped: true, calendar: calendar) }
            .map { calendar.startOfDay(for: $0.start) })
    }

    /// Fatigue per head, in hard sets, from classes already done and from
    /// one still to come today. Today's class counts in full from the
    /// morning: a heavy leg session at noon would leave the legs spent for
    /// an evening class, so the plan treats them as taken.
    static func fatigue(
        _ classes: [GroupClass],
        readiness: ReadinessEngine.Level? = nil,
        now: Date,
        calendar: Calendar
    ) -> [AnatomicalMuscle: Double] {
        guard !classes.isEmpty,
              let from = calendar.date(byAdding: .day, value: -lookBackDays, to: now)
        else { return [:] }
        let scale = MuscleRecoveryEngine.windowScale(for: readiness)
        var fatigue: [AnatomicalMuscle: Double] = [:]
        for groupClass in classes {
            let load = setsPerHour(groupClass.kind)
            for occurrence in occurrences(of: groupClass, from: from, through: now, calendar: calendar) {
                let hoursAgo = max(0, now.timeIntervalSince(occurrence.end) / 3600)
                let hours = Double(groupClass.durationMinutes) / 60
                for (muscle, perHour) in load {
                    let remaining = 1 - hoursAgo / (MuscleRecoveryEngine.recoveryHours(for: muscle) * scale)
                    guard remaining > 0 else { continue }
                    fatigue[muscle, default: 0] += perHour * hours * remaining
                }
            }
        }
        return fatigue
    }

    /// Classes attended of those scheduled in the last `weeks` weeks.
    static func attendance(of groupClass: GroupClass, weeks: Int = 8, now: Date, calendar: Calendar) -> (went: Int, scheduled: Int) {
        guard let from = calendar.date(byAdding: .day, value: -7 * weeks, to: now) else { return (0, 0) }
        let past = occurrences(of: groupClass, from: from, through: now, includeSkipped: true, calendar: calendar)
            .filter { $0.end <= now }
        let went = occurrences(of: groupClass, from: from, through: now, calendar: calendar)
            .filter { $0.end <= now }
        return (went.count, past.count)
    }

    /// The class on `occurrence`'s day marked missed, or back if it was.
    static func togglingSkip(_ groupClass: GroupClass, on day: Date, calendar: Calendar) -> GroupClass {
        var copy = groupClass
        let start = calendar.startOfDay(for: day)
        if let index = copy.skippedDays.firstIndex(where: { calendar.startOfDay(for: $0) == start }) {
            copy.skippedDays.remove(at: index)
        } else {
            copy.skippedDays.append(start)
        }
        return copy
    }

    /// A short key that changes when a class is added, moved or skipped,
    /// so a cached day plan is made again.
    static func fingerprint(_ classes: [GroupClass]) -> String {
        guard !classes.isEmpty else { return "-" }
        return classes.map {
            "\($0.id.uuidString.prefix(8)):\($0.kind.rawValue):\($0.weekday.rawValue):\($0.startMinute):\($0.durationMinutes):\($0.skippedDays.count)"
        }.joined(separator: ",")
    }

    /// What to eat around a class, by how near it is.
    enum Fuel: Equatable, Sendable {
        /// A class starts within five hours: a meal with carbohydrates.
        case eatBefore
        /// A class that ended within three hours: protein to recover.
        case proteinAfter
    }

    static func fuel(for occurrence: Occurrence, now: Date) -> Fuel? {
        let untilStart = occurrence.start.timeIntervalSince(now) / 3600
        if untilStart > 0 && untilStart <= 5 { return .eatBefore }
        let sinceEnd = now.timeIntervalSince(occurrence.end) / 3600
        if sinceEnd >= 0 && sinceEnd <= 3 { return .proteinAfter }
        return nil
    }

    // MARK: - Learning from Health

    /// What Health's workouts say a class is like in practice.
    struct Learned: Equatable, Sendable {
        /// Occurrences with a Health workout started near the class.
        var sessions: Int
        /// Typical length, once two sessions agree: the median, to 5 minutes.
        var minutes: Int?
        /// Typical active energy, once two sessions have it: the median, to 10.
        var activeKcal: Int?
    }

    /// Workouts that aren't a class: movement or a cool-down, and dives.
    private static let notAClass: Set<CardioActivity> = [.walking, .cooldown, .diving]

    /// How far a workout's start may be from the class's, in minutes.
    private static let matchWindowMinutes = 75.0
    /// Shorter than this is a warm-up or a stray start, not the class.
    private static let minimumMatchSeconds: TimeInterval = 20 * 60

    /// The Health workouts that are the user's classes of the last six
    /// weeks (one per class day, near its start), and what they add up to.
    /// `matched` lets a spinning class recorded as a ride leave the leg
    /// load of runs and rides, since the class already tires those muscles.
    static func learn(
        _ classes: [GroupClass],
        workouts: [ImportedCardioWorkout],
        now: Date,
        calendar: Calendar
    ) -> (learned: [UUID: Learned], matched: Set<UUID>) {
        guard !classes.isEmpty, !workouts.isEmpty,
              let from = calendar.date(byAdding: .day, value: -RunPlanEngine.windowDays, to: now)
        else { return ([:], []) }
        let candidates = workouts.filter { !notAClass.contains($0.activity) && $0.duration >= minimumMatchSeconds }
        var learned: [UUID: Learned] = [:]
        var matched: Set<UUID> = []
        for groupClass in classes {
            var found: [ImportedCardioWorkout] = []
            for occurrence in occurrences(of: groupClass, from: from, through: now, calendar: calendar) where occurrence.start <= now {
                let near = candidates
                    .filter {
                        abs($0.start.timeIntervalSince(occurrence.start)) <= matchWindowMinutes * 60
                            && !matched.contains($0.id) && fits($0.activity, groupClass.kind)
                    }
                    .min { abs($0.start.timeIntervalSince(occurrence.start)) < abs($1.start.timeIntervalSince(occurrence.start)) }
                if let near {
                    matched.insert(near.id)
                    found.append(near)
                }
            }
            guard !found.isEmpty else { continue }
            let minutes = found.map { $0.duration / 60 }
            let kcal = found.compactMap(\.activeKilocalories)
            learned[groupClass.id] = Learned(
                sessions: found.count,
                minutes: found.count >= 2 ? median(minutes).map { roundedTo(5, $0, within: 20...120) } : nil,
                activeKcal: kcal.count >= 2 ? median(kcal).map { roundedTo(10, $0, within: 50...1500) } : nil
            )
        }
        return (learned, matched)
    }

    /// A run is never a class; a ride is one only for a cycling class, so a
    /// ride before or after a barbell class stays leg work.
    private static func fits(_ activity: CardioActivity, _ kind: GroupClass.Kind) -> Bool {
        switch activity {
        case .running: false
        case .cycling: kind == .cycling
        default: true
        }
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    private static func roundedTo(_ step: Double, _ value: Double, within range: ClosedRange<Int>) -> Int {
        min(max(Int((value / step).rounded() * step), range.lowerBound), range.upperBound)
    }

    // MARK: - Targets on a class day

    /// What a class day adds to the day's targets.
    struct Boost: Equatable, Sendable {
        var kcal: Int
        var carbsG: Int
    }

    /// Share of a class's active energy added back to the day's calories.
    /// Under 1 on purpose: a watch's and a formula's estimate run high, and
    /// the goal's deficit shouldn't vanish on a class day.
    static let eatBackShare = 0.6
    /// The most a class day adds, so one odd reading can't set a huge target.
    static let maxBoostKcal = 600
    /// Share of the added calories that goes to carbohydrate.
    private static let carbShare = 0.75

    /// Active energy of an hour of this kind, as MET minus the 1 MET of
    /// rest, from the Compendium of Physical Activities: group strength with
    /// weights about 5, indoor cycling classes about 8.5, circuit or
    /// interval classes about 8.
    private static func met(_ kind: GroupClass.Kind) -> Double {
        switch kind {
        case .barbell: 5
        case .cycling: 8.5
        case .circuit: 8
        case .other: 4
        }
    }

    /// Calories and carbohydrate to add on `day`: the day's classes that
    /// weren't skipped, each at its learned active energy or, without one,
    /// the formula with `weightKg` (75 when unknown). Nil when the day has
    /// none or the amount rounds to nothing.
    static func targetBoost(
        _ classes: [GroupClass],
        learned: [UUID: Learned],
        on day: Date,
        weightKg: Double?,
        calendar: Calendar
    ) -> Boost? {
        let start = calendar.startOfDay(for: day)
        let weight = weightKg ?? 75
        var active = 0.0
        for groupClass in classes {
            guard !occurrences(of: groupClass, from: start, through: start, calendar: calendar).isEmpty else { continue }
            let known = learned[groupClass.id]
            if let kcal = known?.activeKcal {
                active += Double(kcal)
            } else {
                let hours = Double(known?.minutes ?? groupClass.durationMinutes) / 60
                active += (met(groupClass.kind) - 1) * weight * hours
            }
        }
        let kcal = min(Int((active * eatBackShare / 10).rounded()) * 10, maxBoostKcal)
        guard kcal >= 50 else { return nil }
        return Boost(kcal: kcal, carbsG: Int((Double(kcal) * carbShare / 4 / 5).rounded()) * 5)
    }
}
