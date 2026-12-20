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
}
