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
    /// way it does for meal and habit streaks.
    static func streak(
        _ supplement: Supplement,
        now: Date,
        frozenDayKeys: Set<String> = [],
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
            endingAt: day, isDone: isTaken, frozenDayKeys: frozenDayKeys, calendar: calendar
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
    /// `limit`. Past the daily cap in `budget`, a moment rings with the
    /// nearest one that day (see `ReminderBudgetEngine`).
    static func reminderPlan(
        _ supplements: [Supplement],
        now: Date,
        calendar: Calendar,
        anchors: [ReminderMergeEngine.Anchor] = [],
        limit: Int = reminderLimit,
        work: WorkSchedule? = nil,
        budget: ReminderBudgetEngine.Plan = .off
    ) -> [PlannedReminder] {
        let timed = supplements.filter { $0.reminderEnabled && $0.minuteOfDay != nil }
        let placements = ReminderMergeEngine.placements(for: timed.compactMap(\.minuteOfDay), anchors: anchors)
        var byMinute: [(minuteOfDay: Int, joined: ReminderMergeEngine.Anchor?, supplements: [Supplement])] = []
        for supplement in timed {
            guard let minute = supplement.minuteOfDay, let placement = placements[minute] else { continue }
            if let index = byMinute.firstIndex(where: { $0.minuteOfDay == placement.minute }) {
                byMinute[index].supplements.append(supplement)
            } else {
                byMinute.append((minuteOfDay: placement.minute, joined: placement.joined, supplements: [supplement]))
            }
        }
        let work = work?.planning(.reminders)
        let groups = byMinute.map { group -> (owner: (minuteOfDay: Int, joined: ReminderMergeEngine.Anchor?, supplements: [Supplement]), triggers: [ReminderTriggerEngine.Trigger]) in
            // At work a supplement waits for the break, or the nearer end.
            let slots = DailyReminderEngine.workSlots(
                group.minuteOfDay, rule: .breakOrNearest, weekdays: Array(1...7), work: work
            )
            let isSkipped: (Date) -> Bool = { day in group.supplements.allSatisfy { isTaken($0, on: day, calendar: calendar) } }
            let triggers = ReminderTriggerEngine.triggers(
                for: slots, now: now, calendar: calendar,
                isSkipped: isSkipped,
                moved: {
                    WorkScheduleEngine.firing(group.minuteOfDay, rule: .breakOrNearest, on: $0, schedule: work, calendar: calendar)
                }
            ) + DailyReminderEngine.restoredTriggers(
                group.minuteOfDay, rule: .breakOrNearest, weekdays: Array(1...7), slots: slots, work: work,
                now: now, calendar: calendar, isSkipped: isSkipped
            )
            // Past the daily cap it rings with the nearest moment instead.
            let budgeted = ReminderBudgetEngine.applied(triggers, priority: .supplement, plan: budget, now: now, calendar: calendar)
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

    /// Lives in the daily-reminder namespace, so `DailyReminderScheduler`
    /// replaces it on every pass and the dose scheduler leaves it alone.
    static func reminderIdentifier(minuteOfDay: Int, triggerKey: String) -> String {
        "\(NotificationService.dailyIDPrefix)supplement-\(minuteOfDay)-\(triggerKey)"
    }
}
