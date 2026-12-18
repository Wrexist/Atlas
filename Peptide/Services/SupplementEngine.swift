import Foundation

/// The rules behind daily supplements: what counts as taken today, the
/// streak, the 7-day dots and which reminders to plan. Every day is a
/// local calendar day of the injected calendar, so "today" resets at the
/// user's midnight and tests can pin a time zone.
enum SupplementEngine {
    /// Supplement share of iOS's 64 pending requests, beside habits (26)
    /// and the daily meal / training / weigh-in nudges (21).
    static let reminderLimit = 12

    /// Length of the dot row in a supplement's settings.
    static let weekLength = 7

    struct Row: Identifiable, Equatable, Sendable {
        let supplement: Supplement
        let isTaken: Bool
        /// Set when it has caffeine and its time is past the cut-off for
        /// tonight's sleep; see `SupplementPlanEngine.markingLateCaffeine`.
        var caffeineCutoff: Date?
        var id: UUID { supplement.id }
    }

    struct DayDot: Identifiable, Equatable, Sendable {
        let day: Date
        let isTaken: Bool
        let isToday: Bool
        var id: Date { day }
    }

    /// One reminder for every supplement due at the same minute, so
    /// three at 08:00 buzz once.
    struct PlannedReminder: Equatable, Sendable {
        let supplements: [Supplement]
        let trigger: ReminderTriggerEngine.Trigger
        let id: String
        /// The meal or weigh-in reminder it rings with, if any.
        var joined: ReminderMergeEngine.Anchor?

        var fireDate: Date { trigger.nextFireDate }
    }

    // MARK: - Days

    /// "2026-10-28" for the local day containing `date`.
    static func dayKey(for date: Date, calendar: Calendar) -> String {
        DayKey.dashed(date, calendar: calendar)
    }

    static func isTaken(_ supplement: Supplement, on date: Date, calendar: Calendar) -> Bool {
        supplement.takenDays.contains(dayKey(for: date, calendar: calendar))
    }

    /// Checks the supplement off for `date`'s day, or un-checks it when it
    /// already was. Keeps `takenDays` sorted and free of duplicates.
    static func toggled(_ supplement: Supplement, on date: Date, calendar: Calendar) -> Supplement {
        let key = dayKey(for: date, calendar: calendar)
        var days = Set(supplement.takenDays)
        if days.contains(key) {
            days.remove(key)
        } else {
            days.insert(key)
        }
        var copy = supplement
        copy.takenDays = days.sorted()
        return copy
    }

    // MARK: - Streak

    /// Consecutive days taken, ending today. A today that isn't checked
    /// off yet is still open, so it neither counts nor breaks the run. A
    /// day in `frozenDayKeys` (a used streak freeze) bridges a gap the
    /// way it does for meal and habit streaks; a paused day is passed over.
    static func streak(
        _ supplement: Supplement,
        now: Date,
        frozenDayKeys: Set<String> = [],
        pausedDayKeys: Set<String> = [],
        calendar: Calendar
    ) -> Int {
        let taken = Set(supplement.takenDays)
        let isTaken = { (day: Date) in taken.contains(dayKey(for: day, calendar: calendar)) }
        var day = calendar.startOfDay(for: now)
        if !isTaken(day) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        return StreakFreezeService.bridgedRun(
            endingAt: day, isDone: isTaken, frozenDayKeys: frozenDayKeys, pausedDayKeys: pausedDayKeys, calendar: calendar
        )
    }

    /// The last `weekLength` days, oldest first, ending today.
    static func week(_ supplement: Supplement, now: Date, calendar: Calendar) -> [DayDot] {
        let today = calendar.startOfDay(for: now)
        let taken = Set(supplement.takenDays)
        return (0..<weekLength).reversed().compactMap { (offset: Int) -> DayDot? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return DayDot(
                day: day,
                isTaken: taken.contains(dayKey(for: day, calendar: calendar)),
                isToday: offset == 0
            )
        }
    }

    // MARK: - Today

    /// Timed supplements in clock order, then the any-time ones in the
    /// order they were added.
    static func ordered(_ supplements: [Supplement]) -> [Supplement] {
        supplements.sorted { (lhs: Supplement, rhs: Supplement) -> Bool in
            if let left = lhs.minuteOfDay, let right = rhs.minuteOfDay, left != right { return left < right }
            if (lhs.minuteOfDay == nil) != (rhs.minuteOfDay == nil) { return lhs.minuteOfDay != nil }
            return lhs.createdAt < rhs.createdAt
        }
    }

    /// The supplements that existed on `date`'s day, in `ordered` order,
    /// so a browsed past day doesn't list one added since as missed.
    static func rows(_ supplements: [Supplement], on date: Date, calendar: Calendar) -> [Row] {
        let day = calendar.startOfDay(for: date)
        return ordered(supplements)
            .filter { calendar.startOfDay(for: $0.createdAt) <= day }
            .map { Row(supplement: $0, isTaken: isTaken($0, on: date, calendar: calendar)) }
    }

    // MARK: - Reminders

    /// Repeating daily reminders (see `ReminderTriggerEngine`), one per
    /// reminder moment covering every supplement due then, skipping a day
    /// they are all taken. Times less than half an hour apart, or that
    /// close to a meal or weigh-in reminder in `anchors`, ring together
    /// (see `ReminderMergeEngine`). Soonest first; moments are kept whole,
    /// in the order their first supplement is given, while they fit in
    /// `limit`.
    ///
    /// - Parameters:
    ///   - work: a reminder joined to a meal or weigh-in reminder rings
    ///     wherever that one moves on a day; one taken at a moment (with
    ///     `times`, the moments its times were resolved from) moves with
    ///     that moment; the rest wait for the break at work.
    ///   - fast: while it runs, a supplement taken with a meal skips that
    ///     occurrence, as no meal is coming.
    ///   - budget: past its daily cap, a moment rings with the nearest
    ///     one that day (see `ReminderBudgetEngine`).
    ///   - isTrainingOff: whether the day containing a date has no workout
    ///     left in it (a rest day, or one already trained). A pre-workout
    ///     supplement stays quiet then.
    static func reminderPlan(
        _ supplements: [Supplement],
        now: Date,
        calendar: Calendar,
        anchors: [ReminderMergeEngine.Anchor] = [],
        limit: Int = reminderLimit,
        work: WorkSchedule? = nil,
        times: SupplementPlanEngine.Times? = nil,
        fast: FastSession? = nil,
        heldUntil: Date? = nil,
        budget: ReminderBudgetEngine.Plan = .off,
        isTrainingOff: @escaping (Date) -> Bool = { _ in false }
    ) -> [PlannedReminder] {
        let timed = supplements.filter { $0.reminderEnabled && $0.minuteOfDay != nil }
        let placements = ReminderMergeEngine.placements(for: timed.compactMap(\.minuteOfDay), anchors: anchors)
        var byMinute: [Group] = []
        for supplement in timed {
            guard let minute = supplement.minuteOfDay, let placement = placements[minute] else { continue }
            if let index = byMinute.firstIndex(where: { $0.minuteOfDay == placement.minute }) {
                byMinute[index].supplements.append(supplement)
            } else {
                byMinute.append(Group(minuteOfDay: placement.minute, joined: placement.joined, supplements: [supplement]))
            }
        }
        let reminders = work?.planning(.reminders)
        let groups = byMinute.map { group -> (owner: Group, triggers: [ReminderTriggerEngine.Trigger]) in
            let slots: [ReminderTriggerEngine.Slot] = (1...7).compactMap { weekday in
                let beforeWorkday = !WorkScheduleEngine.usualBlocks(weekday: weekday % 7 + 1, schedule: work?.planning(.bedtime)).isEmpty
                guard let minute = firingMinute(group, times: times, work: work, beforeWorkday: beforeWorkday, blocks: {
                    WorkScheduleEngine.usualBlocks(weekday: weekday, schedule: $0)
                }) else { return nil }
                return ReminderTriggerEngine.Slot(weekday: weekday, hour: minute / 60, minute: minute % 60)
            }
            let isSkipped: (Date) -> Bool = { day in
                group.supplements.allSatisfy {
                    isTaken($0, on: day, calendar: calendar)
                        || (isWithFood($0) && isFasting(fast, at: day))
                        || ($0.moment == .preWorkout && isTrainingOff(day))
                }
            }
            let triggers = ReminderTriggerEngine.triggers(
                for: slots, now: now, calendar: calendar,
                isSkipped: isSkipped,
                moved: { date in
                    let day = calendar.startOfDay(for: date)
                    let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) ?? day
                    let beforeWorkday = !WorkScheduleEngine.blocks(on: tomorrow, schedule: work?.planning(.bedtime), calendar: calendar).isEmpty
                    guard let minute = firingMinute(group, times: times, work: work, beforeWorkday: beforeWorkday, blocks: {
                        WorkScheduleEngine.blocks(on: day, schedule: $0, calendar: calendar)
                    }) else { return nil }
                    return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
                }
            ) + DailyReminderEngine.restoredTriggers(
                group.minuteOfDay, rule: .breakOrNearest, weekdays: Array(1...7), slots: slots, work: reminders,
                now: now, calendar: calendar, isSkipped: isSkipped
            )
            // Held by a pause first, so a held repeat stays one ring; past
            // the daily cap it then rings with the nearest moment instead.
            let held = PauseEngine.deferring(triggers, until: heldUntil, calendar: calendar)
            let budgeted = ReminderBudgetEngine.applied(held, priority: .supplement, plan: budget, now: now, calendar: calendar)
            return (owner: group, triggers: budgeted)
        }
        return ReminderTriggerEngine.capped(groups, limit: limit, calendar: calendar)
            .map {
                PlannedReminder(
                    supplements: $0.owner.supplements,
                    trigger: $0.trigger,
                    id: reminderIdentifier(minuteOfDay: $0.owner.minuteOfDay, triggerKey: $0.trigger.key),
                    joined: $0.owner.joined
                )
            }
            .sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
    }

    /// The minute `supplement` rings on `date`'s day, as `reminderPlan`
    /// places it before merging: moved with its moment, then out of work.
    /// Nil when it has no time or work leaves no room.
    static func firedMinute(
        _ supplement: Supplement,
        on date: Date,
        times: SupplementPlanEngine.Times?,
        work: WorkSchedule?,
        calendar: Calendar
    ) -> Int? {
        guard let minute = supplement.minuteOfDay else { return nil }
        let day = calendar.startOfDay(for: date)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        let beforeWorkday = !WorkScheduleEngine.blocks(on: tomorrow, schedule: work?.planning(.bedtime), calendar: calendar).isEmpty
        let group = Group(minuteOfDay: minute, joined: nil, supplements: [supplement])
        return firingMinute(group, times: times, work: work, beforeWorkday: beforeWorkday, blocks: {
            WorkScheduleEngine.blocks(on: day, schedule: $0, calendar: calendar)
        })
    }

    /// Supplements that ring together, at the minute they were merged to.
    private struct Group {
        let minuteOfDay: Int
        let joined: ReminderMergeEngine.Anchor?
        var supplements: [Supplement]
    }

    /// Where `group` rings on one day: with the meal or weigh-in reminder
    /// it joined, where that one rings; else as far from its own minute
    /// as its moment moved that day; then, like any supplement, at the
    /// break or the nearer edge if that is at work. Nil when work leaves
    /// no room.
    private static func firingMinute(
        _ group: Group,
        times: SupplementPlanEngine.Times?,
        work: WorkSchedule?,
        beforeWorkday: Bool,
        blocks: (WorkSchedule?) -> [WorkScheduleEngine.Block]
    ) -> Int? {
        var minute = group.minuteOfDay
        if let anchor = group.joined, let kind = anchor.kind {
            minute = DailyReminderEngine.firedMinute(kind, planned: anchor.minute, work: work, blocks: blocks) ?? minute
        } else if let times, let moment = group.supplements.lazy.compactMap(\.moment).first {
            let moved = times.firing(work: work, beforeWorkday: beforeWorkday, blocks: blocks).minute(of: moment)
            minute = ((minute + moved - times.minute(of: moment)) % 1440 + 1440) % 1440
        }
        let reminders = work?.planning(.reminders)
        return WorkScheduleEngine.minute(
            for: minute, rule: .breakOrNearest, blocks: blocks(reminders),
            tuning: reminders?.tuning() ?? WorkScheduleEngine.Tuning()
        )
    }

    /// Taken with a meal, which a fast leaves out.
    private static func isWithFood(_ supplement: Supplement) -> Bool {
        switch supplement.moment {
        case .breakfast, .lunch, .dinner: true
        case .fasted, .preWorkout, .bedtime, nil: false
        }
    }

    /// Whether `fast` is still running at `date`, before its goal.
    static func isFasting(_ fast: FastSession?, at date: Date) -> Bool {
        guard let fast, fast.isActive else { return false }
        return date >= fast.startedAt && date < fast.targetEnd
    }

    /// Lives in the daily-reminder namespace, so `DailyReminderScheduler`
    /// replaces it on every pass and the dose scheduler leaves it alone.
    static func reminderIdentifier(minuteOfDay: Int, triggerKey: String) -> String {
        "\(NotificationService.dailyIDPrefix)supplement-\(minuteOfDay)-\(triggerKey)"
    }
}
