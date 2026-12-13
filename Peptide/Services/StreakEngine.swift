import Foundation

/// The one implementation of dose-streak math.
///
/// Three copies of this used to exist — `DataStore.currentStreak`,
/// `InsightEngine.calculateStreak` and `WeeklySummaryEngine.doseStreak` —
/// and they disagreed: only the first honoured streak freezes, and the
/// weekly recap tolerated a single missed day where the other two
/// tolerated two. The home ring, the insight line and the Sunday recap
/// could therefore quote three different numbers for the same user.
///
/// The rules, in one place:
///
/// - A day with at least one completed entry extends the streak.
/// - A day with entries but none completed **breaks** it. The user was
///   scheduled and didn't log.
/// - A day with no entries at all is a bye — an every-other-day or
///   weekday protocol has legitimate off days — and doesn't extend the
///   streak either. Up to `emptyDayTolerance` in a row are forgiven;
///   the next one ends the streak.
/// - A day with no entries on which no active protocol had a dose due
///   (a weekly protocol's off days, a planned wash-out) is neutral: it
///   neither extends the streak nor counts toward the bye tolerance.
/// - A day covered by a redeemed streak freeze counts as completed.
/// - A day a pause covered (sick, travel, time off) without a taken dose
///   is passed over: it neither extends nor breaks the streak, and isn't
///   a bye toward the tolerance, as the other streaks treat it.
/// - Today is allowed to be un-logged without breaking anything: a user
///   opening the app at 09:00 hasn't necessarily dosed yet, so the walk
///   starts at yesterday.
///
/// Callers pass entries already filtered to *active* protocols. A paused
/// protocol's history shouldn't keep crediting a streak the user is no
/// longer running.
enum StreakEngine {

    /// Consecutive bye days forgiven before the streak ends. Two covers
    /// every-other-day and most weekday schedules without letting a
    /// genuinely abandoned protocol coast.
    static let emptyDayTolerance = 2

    /// How a single day scores against the streak.
    private enum DayVerdict {
        case extends
        case neutral
        case bye
        case breaks
        case paused
    }

    // MARK: - Public API

    /// The user's streak as of `today`, walking backwards.
    ///
    /// `entriesByDay` is keyed by `calendar.startOfDay(for:)` and must
    /// already be filtered to active protocols — see
    /// `activeEntriesByDay(entries:protocols:calendar:)`. `isDoseDay`
    /// says whether anything was scheduled on a day — see
    /// `doseDays(protocols:calendar:)`.
    static func currentStreak(
        entriesByDay: [Date: [ProtocolEntry]],
        frozenDayKeys: Set<String>,
        pausedDayKeys: Set<String> = [],
        isDoseDay: (Date) -> Bool = { _ in true },
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        // The walk stops at the first logged day, so it ends however long
        // the run is: a fixed cap froze a years-long streak below its best.
        guard let earliest = entriesByDay.keys.min().map({ calendar.startOfDay(for: $0) }) else { return 0 }
        let todayStart = calendar.startOfDay(for: today)

        // Grace: an un-logged today doesn't break the streak, it just
        // doesn't extend it yet, so start the walk at yesterday.
        let todayCompleted = entriesByDay[todayStart]?.contains(where: \.completed) ?? false
        let startOffset = todayCompleted ? 0 : 1

        var streak = 0
        var consecutiveEmptyDays = 0

        // Re-anchored each step, as in `bestStreak`: where DST starts at
        // midnight a day's start is 01:00, and stepping by days from it
        // would keep that wall time and miss every earlier key.
        var cursor = calendar.date(byAdding: .day, value: -startOffset, to: todayStart).map { calendar.startOfDay(for: $0) }
        while let date = cursor, date >= earliest {
            cursor = calendar.date(byAdding: .day, value: -1, to: date).map { calendar.startOfDay(for: $0) }
            switch verdict(for: date, in: entriesByDay, frozenDayKeys: frozenDayKeys, pausedDayKeys: pausedDayKeys, isDoseDay: isDoseDay, calendar: calendar) {
            case .extends:
                consecutiveEmptyDays = 0
                streak += 1
            case .neutral:
                continue
            case .bye:
                consecutiveEmptyDays += 1
                if consecutiveEmptyDays > emptyDayTolerance { return streak }
            case .breaks:
                return streak
            case .paused:
                break
            }
        }

        return streak
    }

    /// The longest streak the history contains, walking forward from the
    /// earliest logged day. Same rules as `currentStreak`, so a
    /// three-times-a-week user's best can exceed a naive
    /// consecutive-calendar-days count.
    static func bestStreak(
        entriesByDay: [Date: [ProtocolEntry]],
        frozenDayKeys: Set<String>,
        pausedDayKeys: Set<String> = [],
        isDoseDay: (Date) -> Bool = { _ in true },
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        guard let earliest = entriesByDay.keys.min() else { return 0 }
        let todayStart = calendar.startOfDay(for: today)

        var best = 0
        var current = 0
        var consecutiveEmptyDays = 0
        var day = calendar.startOfDay(for: earliest)

        while day <= todayStart {
            switch verdict(for: day, in: entriesByDay, frozenDayKeys: frozenDayKeys, pausedDayKeys: pausedDayKeys, isDoseDay: isDoseDay, calendar: calendar) {
            case .extends:
                consecutiveEmptyDays = 0
                current += 1
                best = max(best, current)
            case .neutral:
                break
            case .bye:
                consecutiveEmptyDays += 1
                if consecutiveEmptyDays > emptyDayTolerance {
                    current = 0
                    consecutiveEmptyDays = 0
                }
            case .breaks:
                current = 0
                consecutiveEmptyDays = 0
            case .paused:
                break
            }

            // Re-normalise: where DST starts at midnight, start of day is
            // 01:00, and adding a day would keep that wall time and miss
            // every later start-of-day key.
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }

        return best
    }

    /// Entries grouped by start-of-day and filtered to active protocols —
    /// the shape both streak functions expect. `DataStore` keeps its own
    /// cached equivalent; other callers hold a flat array and use this.
    static func activeEntriesByDay(
        entries: [ProtocolEntry],
        protocols: [PeptideProtocol],
        calendar: Calendar = .current
    ) -> [Date: [ProtocolEntry]] {
        let activeIDs = Set(protocols.filter { $0.status == .active }.map(\.id))
        let active = entries.filter { activeIDs.contains($0.protocolId) }
        return Dictionary(grouping: active) { calendar.startOfDay(for: $0.date) }
    }

    /// Whether any active protocol had a dose due on a day, for the
    /// streak functions' `isDoseDay`.
    static func doseDays(
        protocols: [PeptideProtocol],
        calendar: Calendar = .current
    ) -> (Date) -> Bool {
        let active = protocols.filter { $0.status == .active }
        return { day in active.contains { $0.hasDoseDue(on: day, calendar: calendar) } }
    }

    // MARK: - Private

    private static func verdict(
        for date: Date,
        in entriesByDay: [Date: [ProtocolEntry]],
        frozenDayKeys: Set<String>,
        pausedDayKeys: Set<String>,
        isDoseDay: (Date) -> Bool,
        calendar: Calendar
    ) -> DayVerdict {
        // A redeemed freeze shields the day whether it was empty or
        // logged-and-missed — that's what the user spent it on.
        if !frozenDayKeys.isEmpty, frozenDayKeys.contains(StreakFreezeService.dayKey(for: date, calendar: calendar)) {
            return .extends
        }

        let dayEntries = entriesByDay[date] ?? []
        if dayEntries.contains(where: \.completed) { return .extends }
        if !pausedDayKeys.isEmpty, pausedDayKeys.contains(DayKey.compact(date, calendar: calendar)) { return .paused }
        if dayEntries.isEmpty { return isDoseDay(date) ? .bye : .neutral }
        return .breaks
    }
}
