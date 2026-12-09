import Foundation

/// Plans the daily reminders as repeating triggers (see
/// `ReminderTriggerEngine`), so they keep coming on days Atlas is not
/// opened. A reminder can still be dropped for a single day: log lunch
/// at 12:10 and today's 12:30 lunch nudge disappears, tomorrow's stays.
/// The plan is rebuilt every time the app comes to the foreground or
/// leaves it.
enum DailyReminderEngine {
    /// Share of iOS's 64 pending slots, beside habits (26) and
    /// supplements (12); doses get what is left. Usually one per kind; a
    /// kind already done today takes one per weekday until the next
    /// re-plan, so this fits three such kinds whole.
    static let requestLimit = 21

    struct Planned: Equatable, Sendable {
        let kind: DailyReminderKind
        let trigger: ReminderTriggerEngine.Trigger
        let id: String

        var fireDate: Date { trigger.nextFireDate }
    }

    /// - Parameters:
    ///   - trainingWeekdays: `Calendar` weekday values (1 = Sunday) the
    ///     workout reminder fires on. Empty means every day — someone
    ///     who skipped picking days in onboarding still gets the nudge.
    ///   - isDone: whether `kind` is already logged on the day containing
    ///     the date. Only consulted for reminders still in the future.
    ///   - limit: kinds are kept whole, in `DailyReminderKind.allCases`
    ///     order, while they fit, else cut to their next occurrence (see
    ///     `ReminderTriggerEngine.capped`).
    ///   - work: a reminder that would ring at work moves around it, by
    ///     `WorkScheduleEngine.rule(for:)`; a weekday with no room for it
    ///     goes quiet.
    ///   - heldUntil: the end of a running pause. Nothing rings before it
    ///     (see `PauseEngine.deferring`).
    ///   - pickedTrainingDays: days the evening close planned a workout
    ///     on. One that falls outside `trainingWeekdays` still gets its
    ///     workout reminder, once.
    static func plan(
        settings: DailyReminderSettings,
        trainingWeekdays: Set<Int>,
        now: Date,
        calendar: Calendar = .current,
        limit: Int = requestLimit,
        work: WorkSchedule? = nil,
        heldUntil: Date? = nil,
        pickedTrainingDays: [Date] = [],
        isDone: (DailyReminderKind, Date) -> Bool
    ) -> [Planned] {
        var groups: [(owner: DailyReminderKind, triggers: [ReminderTriggerEngine.Trigger])] = []
        for kind in DailyReminderKind.allCases {
            let slot = settings.slot(kind)
            guard slot.isEnabled else { continue }
            let weekdays = kind == .workout && !trainingWeekdays.isEmpty ? Array(trainingWeekdays) : Array(1...7)
            let planned = slot.hour * 60 + slot.minute
            let rule = WorkScheduleEngine.rule(for: kind)
            let work = work?.planning(kind == .workout ? .training : .reminders)
            let slots = workSlots(planned, rule: rule, weekdays: weekdays, work: work, kind: kind)
            let triggers = ReminderTriggerEngine.triggers(
                for: slots, now: now, calendar: calendar,
                isSkipped: { isDone(kind, $0) },
                moved: { WorkScheduleEngine.firing(planned, rule: rule, on: $0, schedule: work, calendar: calendar, kind: kind) }
            ) + restoredTriggers(
                planned, rule: rule, weekdays: weekdays, slots: slots, work: work, kind: kind,
                now: now, calendar: calendar, isSkipped: { isDone(kind, $0) }
            )
            // A pick is for one date: a pause drops it rather than moving it
            // to a later day of that weekday, which the user never picked.
            let picked = kind == .workout && !trainingWeekdays.isEmpty ? pickedTriggers(
                planned, rule: rule, days: pickedTrainingDays, trainingWeekdays: trainingWeekdays,
                work: work, now: now, calendar: calendar, isSkipped: { isDone(kind, $0) }
            ).filter { $0.nextFireDate >= heldUntil ?? .distantPast } : []
            groups.append((owner: kind, triggers: PauseEngine.deferring(triggers, until: heldUntil, calendar: calendar) + picked))
        }
        return ReminderTriggerEngine.capped(groups, limit: limit, calendar: calendar)
            .map { Planned(kind: $0.owner, trigger: $0.trigger, id: identifier(kind: $0.owner, triggerKey: $0.trigger.key)) }
            .sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
    }

    /// A reminder planned at `planned` on each of `weekdays`, moved
    /// around each weekday's usual work. A weekday whose work leaves no
    /// room for it gets no slot.
    static func workSlots(
        _ planned: Int,
        rule: WorkScheduleEngine.Rule,
        weekdays: [Int],
        work: WorkSchedule?,
        kind: DailyReminderKind? = nil
    ) -> [ReminderTriggerEngine.Slot] {
        weekdays.compactMap { weekday in
            let blocks = WorkScheduleEngine.usualBlocks(weekday: weekday, schedule: work)
            let tuning = work?.tuning(kind, planned: planned) ?? WorkScheduleEngine.Tuning()
            guard let minute = WorkScheduleEngine.minute(for: planned, rule: rule, blocks: blocks, tuning: tuning) else { return nil }
            return ReminderTriggerEngine.Slot(weekday: weekday, hour: minute / 60, minute: minute % 60)
        }
    }

    /// Where `kind`'s reminder set at `planned` rings on one day, moved
    /// around that day's work as `plan` moves it; nil when the day has no
    /// room. `blocks` gives the day's work for the schedule it plans on.
    static func firedMinute(
        _ kind: DailyReminderKind,
        planned: Int,
        work: WorkSchedule?,
        blocks: (WorkSchedule?) -> [WorkScheduleEngine.Block]
    ) -> Int? {
        let work = work?.planning(kind == .workout ? .training : .reminders)
        return WorkScheduleEngine.minute(
            for: planned, rule: WorkScheduleEngine.rule(for: kind), blocks: blocks(work),
            tuning: work?.tuning(kind, planned: planned) ?? WorkScheduleEngine.Tuning()
        )
    }

    /// One-shots for weekdays the usual week leaves no room on (so they
    /// have no slot) whose next occurrence a single day frees: a day off
    /// on a usual workday gets its workout reminder back. Single days
    /// further out than a week are planned by a later re-plan, which runs
    /// every time Atlas comes to the foreground.
    static func restoredTriggers(
        _ planned: Int,
        rule: WorkScheduleEngine.Rule,
        weekdays: [Int],
        slots: [ReminderTriggerEngine.Slot],
        work: WorkSchedule?,
        kind: DailyReminderKind? = nil,
        now: Date,
        calendar: Calendar,
        isSkipped: (Date) -> Bool
    ) -> [ReminderTriggerEngine.Trigger] {
        guard let work, work.isEnabled else { return [] }
        let slotted = Set(slots.map(\.weekday))
        return weekdays.filter { !slotted.contains($0) }.compactMap { weekday in
            let base = DateComponents(hour: planned / 60, minute: planned % 60, weekday: weekday)
            guard let day = calendar.nextDate(after: calendar.startOfDay(for: now), matching: base, matchingPolicy: .nextTime),
                  let fire = WorkScheduleEngine.firing(planned, rule: rule, on: day, schedule: work, calendar: calendar, kind: kind),
                  fire > now, !isSkipped(fire)
            else { return nil }
            return ReminderTriggerEngine.Trigger(
                key: "w\(weekday)",
                components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire),
                repeats: false,
                nextFireDate: fire
            )
        }
    }

    /// One-shots for days the evening close picked Train on although
    /// they aren't usual training weekdays, moved around that day's work.
    static func pickedTriggers(
        _ planned: Int,
        rule: WorkScheduleEngine.Rule,
        days: [Date],
        trainingWeekdays: Set<Int>,
        work: WorkSchedule?,
        now: Date,
        calendar: Calendar,
        isSkipped: (Date) -> Bool
    ) -> [ReminderTriggerEngine.Trigger] {
        days.compactMap { day in
            let weekday = calendar.component(.weekday, from: day)
            guard !trainingWeekdays.contains(weekday),
                  let fire = WorkScheduleEngine.firing(planned, rule: rule, on: day, schedule: work, calendar: calendar, kind: .workout),
                  fire > now, !isSkipped(fire)
            else { return nil }
            return ReminderTriggerEngine.Trigger(
                key: "p\(weekday)",
                components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire),
                repeats: false,
                nextFireDate: fire
            )
        }
    }

    static func identifier(kind: DailyReminderKind, triggerKey: String) -> String {
        "\(NotificationService.dailyIDPrefix)\(kind.rawValue)-\(triggerKey)"
    }

    /// The entries of one meal slot on `day`, in the order eaten — what
    /// the "Log my usual" action copies from its source day.
    static func meals(
        _ category: MealCategory,
        on day: Date,
        in history: [MealEntry],
        calendar: Calendar = .current
    ) -> [MealEntry] {
        history
            .filter { $0.category == category && calendar.isDate($0.date, inSameDayAs: day) }
            .sorted { $0.date < $1.date }
    }

    static let plausibleWeightKilograms: ClosedRange<Double> = 25...350

    /// A change this big from the last weigh-in is rare: usually a typo
    /// like 28.4 for 82.4 that still sits inside the plausible range.
    static let unusualWeightJumpKilograms = 3.0

    /// How far `kilograms` is from the last weigh-in before `now`'s day,
    /// when that is an unusual jump; nil otherwise. Today's own entry is
    /// the one a new weigh-in replaces, so it isn't the reference.
    /// `history` is oldest first.
    static func unusualWeightJump(
        _ kilograms: Double,
        history: [WeightEntry],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Double? {
        guard let last = history.last(where: { !calendar.isDate($0.date, inSameDayAs: now) }) else { return nil }
        let change = abs(kilograms - last.kg)
        return change >= unusualWeightJumpKilograms ? change : nil
    }

    /// Parses the weight typed into the notification's reply field. Takes
    /// "82,4", "82.4 kg", "181 lb" or a dictated "82.4." alike. A typed
    /// unit wins over the user's display unit, so "181 lb" from a metric
    /// user is 82 kg, not 181. Out-of-range values return nil so a slip of
    /// the thumb ("8.24") never lands in the weight history.
    static func parsedWeightKilograms(_ text: String, unit: MeasurementUnit) -> Double? {
        var numeric = text
            .replacingOccurrences(of: ",", with: ".")
            .filter { $0.isNumber || $0 == "." }
        while numeric.hasSuffix(".") { numeric.removeLast() }
        guard let value = Double(numeric) else { return nil }
        let kilograms = (typedUnit(in: text) ?? unit).kilograms(fromDisplayed: value)
        guard plausibleWeightKilograms.contains(kilograms) else { return nil }
        return kilograms
    }

    /// The unit written after the number, if any: kg / kilo, or lb / lbs /
    /// pound, plus the Swedish "pund".
    private static func typedUnit(in text: String) -> MeasurementUnit? {
        let lowered = text.lowercased()
        if lowered.contains("kg") || lowered.contains("kilo") { return .metric }
        if lowered.contains("lb") || lowered.contains("pound") || lowered.contains("pund") { return .imperial }
        return nil
    }
}
