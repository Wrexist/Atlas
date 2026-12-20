import Foundation

/// Progress, pace, free time and the nudge plan for `PersonalGoal`s. Pure: every
/// function takes the clock and calendar it reads.
enum GoalEngine {
    /// A stretch of time a goal's target is counted in. `end` is exclusive.
    struct Period: Equatable, Sendable {
        let start: Date
        let end: Date

        /// A total goal with no deadline never ends.
        var isOpenEnded: Bool { end == .distantFuture }
    }

    /// Where the user is against an even spread of the target over the
    /// period. Never about misses: "behind" only changes what is offered.
    enum Pace: Equatable, Sendable {
        case done, ahead, onTrack, behind
    }

    struct Progress: Equatable, Sendable {
        let done: Int
        let target: Int
        let period: Period
        /// Whole days left in the period, today included; nil without an end.
        let daysLeft: Int?
        let pace: Pace

        var fraction: Double { target > 0 ? min(1, Double(done) / Double(target)) : 0 }
        var remaining: Int { max(0, target - done) }
        var isComplete: Bool { target > 0 && done >= target }
    }

    /// A goal with its progress, in the order it should be offered.
    struct Candidate: Equatable, Sendable {
        let goal: PersonalGoal
        let progress: Progress
    }

    /// Time with nothing planned in it, in minutes after midnight.
    struct FreeWindow: Equatable, Sendable {
        let start: Int
        let end: Int

        var length: Int { end - start }
    }

    /// A planned notification toward a goal.
    struct Nudge: Equatable, Identifiable, Sendable {
        let goal: PersonalGoal
        let fireDate: Date
        let done: Int
        let target: Int

        var id: String { "\(goal.id.uuidString)-\(Int(fireDate.timeIntervalSince1970))" }
    }

    /// How much today asks of the person, from the coach brain's read of
    /// the day. A light day only offers short sittings, a rest day none.
    enum Load: Equatable, Sendable {
        case usual, light, rest

        init(_ reason: LighterDayEngine.Reason?) {
            switch reason {
            case nil: self = .usual
            case .illnessRest?: self = .rest
            case _?: self = .light
            }
        }

        func allows(_ goal: PersonalGoal) -> Bool {
            switch self {
            case .usual: true
            case .light: goal.sessionMinutes <= GoalEngine.lightSittingLimit
            case .rest: false
            }
        }
    }

    /// What else is going on today besides work: how heavy it is and the
    /// times already spoken for, such as the planned workout.
    struct Conditions: Equatable, Sendable {
        var load: Load = .usual
        var busy: [FreeWindow] = []
    }

    /// The day starts here for nudging, unless a shift or sleep says otherwise.
    static let wakeMinute = 7 * 60 + 30
    /// Nudges stop this long before bedtime, and never run past 22:30.
    static let windDownMinutes = 60
    static let latestMinute = 22 * 60 + 30
    /// A gap shorter than this is not free time.
    static let minimumWindow = 20
    /// The nudge rings this long into the gap, not the second it opens.
    static let nudgeLead = 10
    static let nudgeDays = 3
    /// The longest sitting a light day still offers.
    static let lightSittingLimit = 20
    /// Logs needed before a goal's usual time is trusted.
    static let usualMinimumLogs = 5
    /// iOS keeps 64 pending requests for the whole app; goals take few.
    static let notificationLimit = 8
    static let maxNudgesPerDay = 3

    // MARK: - Periods and progress

    static func period(of goal: PersonalGoal, now: Date, calendar: Calendar) -> Period {
        let today = calendar.startOfDay(for: now)
        switch goal.cadence {
        case .daily:
            return Period(start: today, end: calendar.date(byAdding: .day, value: 1, to: today) ?? today)
        case .weekly:
            return interval(.weekOfYear, now: now, today: today, calendar: calendar, fallbackDays: 7)
        case .monthly:
            return interval(.month, now: now, today: today, calendar: calendar, fallbackDays: 30)
        case .total:
            let start = calendar.startOfDay(for: goal.startDate ?? goal.createdAt)
            let end = goal.deadline
                .flatMap { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0)) }
                ?? Date.distantFuture
            return Period(start: start, end: end)
        }
    }

    private static func interval(
        _ component: Calendar.Component, now: Date, today: Date, calendar: Calendar, fallbackDays: Int
    ) -> Period {
        if let found = calendar.dateInterval(of: component, for: now) {
            return Period(start: found.start, end: found.end)
        }
        return Period(start: today, end: calendar.date(byAdding: .day, value: fallbackDays, to: today) ?? today)
    }

    static func progress(of goal: PersonalGoal, entries: [PersonalGoalLog], now: Date, calendar: Calendar) -> Progress {
        let current = period(of: goal, now: now, calendar: calendar)
        let done = entries
            .filter { $0.goalId == goal.id && $0.date >= current.start && $0.date < current.end }
            .reduce(0) { $0 + $1.amount }
        let today = calendar.startOfDay(for: now)
        let daysLeft = current.isOpenEnded
            ? nil
            : max(0, calendar.dateComponents([.day], from: today, to: current.end).day ?? 0)
        return Progress(
            done: done,
            target: goal.target,
            period: current,
            daysLeft: daysLeft,
            pace: pace(done: done, target: goal.target, period: current, today: today, calendar: calendar)
        )
    }

    private static func pace(done: Int, target: Int, period: Period, today: Date, calendar: Calendar) -> Pace {
        if target > 0, done >= target { return .done }
        guard !period.isOpenEnded,
              let total = calendar.dateComponents([.day], from: period.start, to: period.end).day, total > 0
        else { return .onTrack }
        let since = calendar.dateComponents([.day], from: period.start, to: today).day ?? 0
        let elapsed = min(total, max(1, since + 1))
        let through = Double(target) * Double(elapsed) / Double(total)
        let before = Double(target) * Double(elapsed - 1) / Double(total)
        if Double(done) >= through { return .ahead }
        return Double(done) >= before ? .onTrack : .behind
    }

    // MARK: - Who is up

    /// Whether the goal may be worked on at all on `day`: not paused, past
    /// its start, before its deadline, on one of its days, and not a
    /// workday when it leaves those alone.
    static func isActive(_ goal: PersonalGoal, on day: Date, work: WorkSchedule?, calendar: Calendar) -> Bool {
        guard !goal.isPaused else { return false }
        let dayStart = calendar.startOfDay(for: day)
        if let start = goal.startDate, dayStart < calendar.startOfDay(for: start) { return false }
        if let deadline = goal.deadline, dayStart > calendar.startOfDay(for: deadline) { return false }
        if !goal.days.isEmpty {
            guard let weekday = HabitWeekday.from(date: day, calendar: calendar), goal.days.contains(weekday) else {
                return false
            }
        }
        if goal.skipsWorkdays, let work, work.isEnabled, work.shift(on: day, calendar: calendar) != nil {
            return false
        }
        return true
    }

    /// The goals still open on `day`, the one that most needs time first:
    /// behind before on track before ahead, then by priority, then the
    /// least done.
    static func ranked(
        _ goals: [PersonalGoal], entries: [PersonalGoalLog], on day: Date, work: WorkSchedule?, now: Date, calendar: Calendar
    ) -> [Candidate] {
        goals
            .filter { isActive($0, on: day, work: work, calendar: calendar) }
            .map { Candidate(goal: $0, progress: progress(of: $0, entries: entries, now: now, calendar: calendar)) }
            .filter { !$0.progress.isComplete }
            .sorted { lhs, rhs in
                let left = urgency(lhs.progress.pace)
                let right = urgency(rhs.progress.pace)
                if left != right { return left < right }
                if lhs.goal.priority.weight != rhs.goal.priority.weight {
                    return lhs.goal.priority.weight > rhs.goal.priority.weight
                }
                return lhs.progress.fraction < rhs.progress.fraction
            }
    }

    private static func urgency(_ pace: Pace) -> Int {
        switch pace {
        case .behind:  return 0
        case .onTrack: return 1
        case .ahead:   return 2
        case .done:    return 3
        }
    }

    // MARK: - Free time

    /// The gaps of `day` that work leaves open between waking and
    /// winding down, at least `minimumWindow` long.
    static func freeWindows(
        on day: Date, work: WorkSchedule?, calendar: Calendar, busy: [FreeWindow] = []
    ) -> [FreeWindow] {
        let bedtime = work?.bedtime(beforeWorkday: false) ?? DayRingEngine.defaultBedtime
        let end = min(bedtime - windDownMinutes, latestMinute)
        guard end > wakeMinute else { return [] }
        let blocks = WorkScheduleEngine.blocks(on: day, schedule: work, calendar: calendar).sorted { $0.start < $1.start }
        var windows: [FreeWindow] = []
        var cursor = wakeMinute
        for block in blocks {
            if block.start > cursor {
                windows.append(FreeWindow(start: cursor, end: min(block.start, end)))
            }
            cursor = max(cursor, block.end)
            if cursor >= end { break }
        }
        if cursor < end {
            windows.append(FreeWindow(start: cursor, end: end))
        }
        return subtracting(busy, from: windows)
    }

    static func subtracting(_ busy: [FreeWindow], from windows: [FreeWindow]) -> [FreeWindow] {
        busy.reduce(windows) { open, block in
            open.flatMap { window -> [FreeWindow] in
                guard block.start < window.end, block.end > window.start else { return [window] }
                var parts: [FreeWindow] = []
                if block.start > window.start { parts.append(FreeWindow(start: window.start, end: block.start)) }
                if block.end < window.end { parts.append(FreeWindow(start: block.end, end: window.end)) }
                return parts
            }
        }
        .filter { $0.length >= minimumWindow }
    }

    /// Minutes left in the free gap `now` is in, when it is a real one.
    static func freeMinutes(at now: Date, work: WorkSchedule?, calendar: Calendar, busy: [FreeWindow] = []) -> Int? {
        let minute = minuteOfDay(now, calendar: calendar)
        guard let window = freeWindows(on: now, work: work, calendar: calendar, busy: busy)
            .first(where: { $0.start <= minute && minute < $0.end })
        else { return nil }
        let left = window.end - minute
        return left >= minimumWindow ? left : nil
    }

    /// The goal to offer right now: the most needing one whose sitting
    /// fits the time that is left.
    static func suggestion(
        goals: [PersonalGoal], entries: [PersonalGoalLog], work: WorkSchedule?, now: Date, calendar: Calendar,
        conditions: Conditions = Conditions()
    ) -> (candidate: Candidate, freeMinutes: Int)? {
        guard conditions.load != .rest,
              let free = freeMinutes(at: now, work: work, calendar: calendar, busy: conditions.busy)
        else { return nil }
        let fitting = ranked(goals, entries: entries, on: now, work: work, now: now, calendar: calendar)
            .first { $0.goal.sessionMinutes <= free && conditions.load.allows($0.goal) }
        return fitting.map { (candidate: $0, freeMinutes: free) }
    }

    // MARK: - Nudges

    /// The notifications to schedule: the next few days' free gaps, one
    /// nudge each, most needing goal first, at most `maxNudgesPerDay` a
    /// day and `notificationLimit` in all.
    static func plan(
        goals: [PersonalGoal], entries: [PersonalGoalLog], work: WorkSchedule?, now: Date, calendar: Calendar,
        conditions: Conditions = Conditions()
    ) -> [Nudge] {
        let today = calendar.startOfDay(for: now)
        let nowMinute = minuteOfDay(now, calendar: calendar)
        var nudges: [Nudge] = []
        for offset in 0..<nudgeDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            // Only today is known to be heavy or has a workout in it.
            let dayConditions = offset == 0 ? conditions : Conditions()
            guard dayConditions.load != .rest else { continue }
            var windows = freeWindows(on: day, work: work, calendar: calendar, busy: dayConditions.busy)
            if offset == 0 {
                windows = windows.compactMap { trimmed($0, from: nowMinute + 5) }
            }
            var used = Set<Int>()
            var count = 0
            let dayLimit = dayConditions.load == .light ? 1 : maxNudgesPerDay
            // A later day is read as its own period: a daily goal done today
            // is open again tomorrow, a new week starts at nothing.
            let reference = offset == 0 ? now : day
            for candidate in ranked(goals, entries: entries, on: day, work: work, now: reference, calendar: calendar) {
                let goal = candidate.goal
                guard count < dayLimit, dayConditions.load.allows(goal), allowsNudge(candidate, on: day, calendar: calendar) else { continue }
                let wanted = goal.nudges == .often ? 2 : 1
                let usual = usualMinute(of: goal, entries: entries, calendar: calendar)
                var placed = 0
                for index in windows.indices.sorted { (holds(usual, windows[$0]) ? 0 : 1, $0) < (holds(usual, windows[$1]) ? 0 : 1, $1) } {
                    let window = windows[index]
                    guard placed < wanted, count < dayLimit, !used.contains(index),
                          let minute = fireMinute(for: goal, in: window, usual: usual),
                          let fire = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
                    else { continue }
                    used.insert(index)
                    placed += 1
                    count += 1
                    nudges.append(Nudge(goal: goal, fireDate: fire, done: candidate.progress.done, target: goal.target))
                }
            }
        }
        return Array(nudges.sorted { $0.fireDate < $1.fireDate }.prefix(notificationLimit))
    }

    /// How often a goal asks. Rarely: every other day, and only while
    /// behind (a daily goal has no behind, so it just asks). Normal: any day unless the goal is ahead. Often: always.
    private static func allowsNudge(_ candidate: Candidate, on day: Date, calendar: Calendar) -> Bool {
        switch candidate.goal.nudges {
        case .off:
            return false
        case .rarely:
            let ordinal = calendar.ordinality(of: .day, in: .era, for: day) ?? 0
            let needsNudge = candidate.progress.pace == .behind || candidate.goal.cadence == .daily
            return needsNudge && (ordinal + Int(candidate.goal.id.uuid.0)) % 2 == 0
        case .normal:
            return candidate.progress.pace != .ahead
        case .often:
            return true
        }
    }

    private static func trimmed(_ window: FreeWindow, from minute: Int) -> FreeWindow? {
        let start = max(window.start, minute)
        return window.end - start >= minimumWindow ? FreeWindow(start: start, end: window.end) : nil
    }

    /// When in the gap the nudge rings: a little in, inside the goal's part
    /// of the day, on a multiple of five, with the sitting and a little
    /// slack still to fit before the gap closes.
    private static func fireMinute(for goal: PersonalGoal, in window: FreeWindow, usual: Int?) -> Int? {
        let span = goal.timeOfDay.span
        let usualStart = holds(usual, window) ? (usual ?? 0) - nudgeLead : 0
        let earliest = max(window.start + nudgeLead, span.lowerBound, usualStart)
        let rounded = (earliest + 4) / 5 * 5
        let latest = min(window.end, span.upperBound) - goal.sessionMinutes - nudgeLead
        return rounded <= latest ? rounded : nil
    }

    private static func holds(_ minute: Int?, _ window: FreeWindow) -> Bool {
        minute.map { window.start <= $0 && $0 < window.end } ?? false
    }

    /// The time of day the person usually works on a goal: the median of
    /// their logs, once there are enough of them to be a habit.
    static func usualMinute(of goal: PersonalGoal, entries: [PersonalGoalLog], calendar: Calendar) -> Int? {
        let minutes = entries.filter { $0.goalId == goal.id }.map { minuteOfDay($0.date, calendar: calendar) }.sorted()
        return minutes.count >= usualMinimumLogs ? minutes[minutes.count / 2] : nil
    }

    private static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }
}

/// The words for amounts, progress and pace.
enum GoalFormat {
    static func minutes(_ value: Int) -> String {
        if value < 60 { return String(localized: "\(value) min") }
        let hours = value / 60
        let rest = value % 60
        if rest == 0 { return String(localized: "\(hours) h") }
        return String(localized: "\(hours) h \(rest) min")
    }

    /// "45 min", "3 sessions", "120 pages".
    static func amount(_ goal: PersonalGoal, _ value: Int) -> String {
        switch goal.measure {
        case .minutes:
            return minutes(value)
        case .sessions:
            return value == 1 ? String(localized: "1 session") : String(localized: "\(value) sessions")
        case .amount:
            return goal.unit.isEmpty ? "\(value)" : "\(value) \(goal.unit)"
        }
    }

    /// "45 min of 2 h 30 min".
    static func progressLine(_ goal: PersonalGoal, _ progress: GoalEngine.Progress) -> String {
        String(localized: "\(amount(goal, progress.done)) of \(amount(goal, goal.target))")
    }

    static func cadence(_ cadence: GoalCadence) -> String {
        switch cadence {
        case .daily:   return String(localized: "today")
        case .weekly:  return String(localized: "this week")
        case .monthly: return String(localized: "this month")
        case .total:   return String(localized: "in total")
        }
    }

    /// The pace chip, kind about being behind.
    static func pace(_ pace: GoalEngine.Pace) -> String {
        switch pace {
        case .done:    return String(localized: "Reached")
        case .ahead:   return String(localized: "Ahead")
        case .onTrack: return String(localized: "On track")
        case .behind:  return String(localized: "Room to catch up")
        }
    }

    /// "5 days left", "Last day", or the deadline's date for an open period.
    static func timeLeft(_ progress: GoalEngine.Progress) -> String? {
        guard let days = progress.daysLeft else { return nil }
        switch days {
        case ...0: return nil
        case 1:    return String(localized: "Last day")
        default:   return String(localized: "\(days) days left")
        }
    }

    /// The notification body.
    static func nudgeBody(_ nudge: GoalEngine.Nudge) -> String {
        let goal = nudge.goal
        let after = min(goal.target, nudge.done + goal.step)
        return String(
            localized: "You have free time. \(amount(goal, goal.step)) takes you to \(amount(goal, after)) of \(amount(goal, goal.target)).",
            comment: "Body of a nudge toward a goal the user set; the amounts read like '15 min' or '3 sessions'."
        )
    }
}
