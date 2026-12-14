import Foundation

/// Pure rules for the minimum day: whether a day met it, how the week
/// stands, and which gentle line to show. Nothing here ever reads as zero.
enum MinimumDayEngine {

    /// One day's facts, gathered by the caller from the diary and Health.
    struct DayInput: Equatable, Sendable {
        var mealsLogged: Int
        var proteinG: Int
        var proteinTargetG: Int?
        /// Nil when Health isn't connected, so a walk can't be measured.
        var steps: Double?
        var checkedIn: Bool
        /// The own part (medicine or a habit) done that day; nil when it
        /// can't count: no dose planned, the habit not due or gone.
        var ownPartDone: Bool? = nil
    }

    /// `unmeasured` parts (no protein target, no Health) neither count
    /// for nor against the day.
    enum PartState: Equatable, Sendable {
        case done, notYet, unmeasured
    }

    static func state(of part: MinimumDay.Part, in input: DayInput) -> PartState {
        switch part {
        case .logFood:
            return input.mealsLogged > 0 ? .done : .notYet
        case .protein:
            guard let target = input.proteinTargetG, target > 0 else { return .unmeasured }
            return input.proteinG >= target ? .done : .notYet
        case .walk:
            guard let steps = input.steps else { return .unmeasured }
            return steps >= Double(MinimumDay.walkSteps) ? .done : .notYet
        case .checkIn:
            return input.checkedIn ? .done : .notYet
        }
    }

    static func ownPartState(in input: DayInput) -> PartState {
        switch input.ownPartDone {
        case nil: .unmeasured
        case true?: .done
        case false?: .notYet
        }
    }

    /// Met when every measurable chosen part is done. A day with nothing
    /// measurable chosen isn't met, so an empty choice can't count.
    static func isMet(_ input: DayInput, parts: Set<MinimumDay.Part>) -> Bool {
        allDone(parts.map { state(of: $0, in: input) })
    }

    /// The same, with the own part from the day it was chosen: a day
    /// before that is judged as it was then, so choosing one never
    /// counts an older day it didn't count before.
    static func isMet(_ input: DayInput, minimum: MinimumDay, dayKey: String) -> Bool {
        var states = minimum.parts.map { state(of: $0, in: input) }
        if let own = minimum.ownPart, dayKey >= own.since {
            states.append(ownPartState(in: input))
        }
        return allDone(states)
    }

    private static func allDone(_ states: [PartState]) -> Bool {
        let measured = states.filter { $0 != .unmeasured }
        return !measured.isEmpty && measured.allSatisfy { $0 == .done }
    }

    /// What the own part is, as the sheet offers it.
    enum OwnChoice: Hashable, Sendable {
        case off, doses, habit(UUID)
    }

    static func choice(of ownPart: MinimumDay.OwnPart?) -> OwnChoice {
        guard let ownPart else { return .off }
        return ownPart.habitID.map(OwnChoice.habit) ?? .doses
    }

    /// The own part for `choice`, counting from `day`. The same choice
    /// picked again keeps its start.
    static func ownPart(for choice: OwnChoice, current: MinimumDay.OwnPart?, on day: Date, calendar: Calendar) -> MinimumDay.OwnPart? {
        guard choice != self.choice(of: current) else { return current }
        let since = DayKey.compact(day, calendar: calendar)
        switch choice {
        case .off: return nil
        case .doses: return MinimumDay.OwnPart(habitID: nil, since: since)
        case .habit(let id): return MinimumDay.OwnPart(habitID: id, since: since)
        }
    }

    /// The own part's state for the day: a dose taken (one is enough),
    /// or the habit done. Nil when it can't count that day.
    static func ownPartDone(_ ownPart: MinimumDay.OwnPart?, dosesPlanned: Int, dosesTaken: Int, habitDue: Bool, habitDone: Bool) -> Bool? {
        guard let ownPart else { return nil }
        if ownPart.habitID == nil {
            return dosesPlanned > 0 ? dosesTaken > 0 : nil
        }
        return habitDue || habitDone ? habitDone : nil
    }

    /// Days met so far in the calendar week holding `date`, up to and
    /// including that day.
    static func metDays(inWeekOf date: Date, metDayKeys: Set<String>, calendar: Calendar) -> Int {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: date) else { return 0 }
        let last = calendar.startOfDay(for: date)
        var day = week.start
        var count = 0
        while day <= last {
            if metDayKeys.contains(DayKey.compact(day, calendar: calendar)) { count += 1 }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        return count
    }

    /// The line under the week count. Never a zero or a reset.
    enum Status: Equatable, Sendable {
        /// Today's minimum is done.
        case doneToday
        /// Nothing met yet, ever.
        case start
        /// The week so far has nothing and last week fell short.
        case newWeek
        /// Yesterday was missed.
        case newDay
        /// On track; today still to do.
        case keepGoing
    }

    /// Met days counted from a program's day 1, so the total reads as
    /// "34 days since 1 January" rather than a number with no anchor.
    struct SinceStart: Equatable, Sendable {
        let count: Int
        let start: Date
    }

    struct Summary: Equatable, Sendable {
        let metThisWeek: Int
        let total: Int
        let status: Status
        /// Nil without a program; then `total` is shown on its own.
        var sinceStart: SinceStart? = nil
        /// Days that keep this week: five, less one per paused day.
        var weeklyGoal: Int = MinimumDay.weeklyGoal

        var weekProgress: Double { min(Double(metThisWeek) / Double(weeklyGoal), 1) }
        /// The week's count as shown, capped at the goal: a kept week is a
        /// kept week, not "6 of 5".
        var shownThisWeek: Int { min(metThisWeek, weeklyGoal) }
    }

    /// A paused day is neutral: it leaves the week, so the week asks for
    /// one day less, never below one. The two free days stay free.
    static func weeklyGoal(pausedDays: Int) -> Int {
        max(1, MinimumDay.weeklyGoal - pausedDays)
    }

    /// Paused days in the calendar week holding `date`, the whole week.
    static func pausedDays(inWeekOf date: Date, pausedDayKeys: Set<String>, calendar: Calendar) -> Int {
        guard !pausedDayKeys.isEmpty, let week = calendar.dateInterval(of: .weekOfYear, for: date) else { return 0 }
        var day = week.start
        var count = 0
        while day < week.end {
            if pausedDayKeys.contains(DayKey.compact(day, calendar: calendar)) { count += 1 }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        return count
    }

    /// `metDayKeys` plus today when today is met but not yet recorded.
    /// A day already recorded as met stays met, even when the parts or the
    /// protein target have changed since, so a browsed past day agrees
    /// with the count that includes it. A day in `pausedDayKeys` counts
    /// neither for nor against: it shrinks its week's goal, and a paused
    /// yesterday isn't a missed one.
    static func summary(
        metDayKeys: Set<String>,
        metToday: Bool,
        now: Date,
        programStart: Date? = nil,
        pausedDayKeys: Set<String> = [],
        calendar: Calendar
    ) -> Summary {
        let todayKey = DayKey.compact(now, calendar: calendar)
        let metToday = metToday || metDayKeys.contains(todayKey)
        var keys = metDayKeys
        if metToday { keys.insert(todayKey) }
        let thisWeek = metDays(inWeekOf: now, metDayKeys: keys, calendar: calendar)
        // A paused day that was met anyway counts as met, not also as a
        // day off the goal.
        let neutral = pausedDayKeys.subtracting(keys)
        return Summary(
            metThisWeek: thisWeek,
            total: keys.count,
            status: status(
                keys: keys, metToday: metToday, thisWeek: thisWeek, now: now,
                pausedDayKeys: neutral, calendar: calendar
            ),
            sinceStart: programStart.map {
                SinceStart(count: metDays(onOrAfter: $0, metDayKeys: keys, calendar: calendar), start: $0)
            },
            weeklyGoal: weeklyGoal(pausedDays: pausedDays(inWeekOf: now, pausedDayKeys: neutral, calendar: calendar))
        )
    }

    /// Met days on or after `start`'s calendar day. Compact keys are
    /// zero-padded "yyyyMMdd", so string order is date order.
    static func metDays(onOrAfter start: Date, metDayKeys: Set<String>, calendar: Calendar) -> Int {
        let startKey = DayKey.compact(start, calendar: calendar)
        return metDayKeys.filter { $0 >= startKey }.count
    }

    private static func status(
        keys: Set<String>,
        metToday: Bool,
        thisWeek: Int,
        now: Date,
        pausedDayKeys: Set<String>,
        calendar: Calendar
    ) -> Status {
        if metToday { return .doneToday }
        if keys.isEmpty { return .start }
        if thisWeek == 0,
           let lastWeekDay = calendar.date(byAdding: .day, value: -7, to: now),
           let lastWeekEnd = calendar.dateInterval(of: .weekOfYear, for: lastWeekDay)?.end,
           let lastWeekSunday = calendar.date(byAdding: .day, value: -1, to: lastWeekEnd),
           metDays(inWeekOf: lastWeekSunday, metDayKeys: keys, calendar: calendar)
            < weeklyGoal(pausedDays: pausedDays(inWeekOf: lastWeekSunday, pausedDayKeys: pausedDayKeys, calendar: calendar)) {
            return .newWeek
        }
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: now) else { return .keepGoing }
        let yesterdayKey = DayKey.compact(yesterday, calendar: calendar)
        return keys.contains(yesterdayKey) || pausedDayKeys.contains(yesterdayKey) ? .keepGoing : .newDay
    }
}
