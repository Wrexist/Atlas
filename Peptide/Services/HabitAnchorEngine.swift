import Foundation

/// Places an anchored habit reminder on a given day: before that
/// evening's bedtime, after that morning's wake, or after that day's
/// shift and the commute home. Read from Work & sleep the way the
/// bedtime reminder reads it, so "before bed" moves with the next day's
/// shift and with a bedtime picked when the day was closed.
enum HabitAnchorEngine {
    /// A before-bed habit this close to the bedtime reminder rides on
    /// that one ring instead of its own.
    static let bedtimeFoldMinutes = 15

    /// The anchor's minute after `day`'s midnight: past 1440 is after
    /// midnight, still that day's (a before-bed reminder at 00:15 belongs
    /// to the evening before). Nil when the day can't place it: no known
    /// bedtime or wake, or no shift that day.
    static func minute(
        for anchor: HabitReminderAnchor,
        on day: Date,
        work: WorkSchedule?,
        calendar: Calendar,
        close: (Date) -> EveningClose? = { _ in nil }
    ) -> Int? {
        let day = calendar.startOfDay(for: day)
        switch anchor {
        case .beforeBed(let minutes):
            return bedtime(evening: day, work: work, calendar: calendar, close: close).map { $0 - minutes }
        case .afterWake(let minutes):
            return wake(on: day, work: work, calendar: calendar, close: close).map { $0 + minutes }
        case .afterWork(let minutes):
            guard let work, let shift = work.shift(on: day, calendar: calendar) else { return nil }
            return shift.endOnStartDay + work.commuteMinutes + minutes
        }
    }

    /// `minute(for:on:...)` as a date, or nil when the day can't place it.
    static func fireDate(
        for anchor: HabitReminderAnchor,
        on day: Date,
        work: WorkSchedule?,
        calendar: Calendar,
        close: (Date) -> EveningClose? = { _ in nil }
    ) -> Date? {
        guard let minute = minute(for: anchor, on: day, work: work, calendar: calendar, close: close), minute >= 0 else { return nil }
        return BedtimeReminderEngine.date(minute: minute, after: day, calendar: calendar)
    }

    /// Half an hour before tonight's bedtime while that is still ahead:
    /// the "Before bed" a one-off reminder offers. Nil without a bedtime.
    static func beforeBedTonight(
        work: WorkSchedule?,
        now: Date,
        calendar: Calendar,
        close: (Date) -> EveningClose? = { _ in nil }
    ) -> Date? {
        guard let date = fireDate(for: .standard(.beforeBed), on: now, work: work, calendar: calendar, close: close),
              date > now
        else { return nil }
        return date
    }

    /// The evening's bedtime, minutes after its midnight: the one picked
    /// when the day was closed, else the planned one.
    static func bedtime(evening: Date, work: WorkSchedule?, calendar: Calendar, close: (Date) -> EveningClose?) -> Int? {
        close(evening)?.bedtimeMinute
            ?? BedtimeReminderEngine.plannedBedtime(work: work, evening: evening, calendar: calendar)
    }

    /// The morning's wake, minutes after `day`'s midnight: the one a
    /// shift sets (its start less the commute and the morning) when it
    /// follows a night's sleep, else last night's bedtime plus the sleep
    /// the user needs.
    static func wake(on day: Date, work: WorkSchedule?, calendar: Calendar, close: (Date) -> EveningClose?) -> Int? {
        guard let evening = calendar.date(byAdding: .day, value: -1, to: day) else { return nil }
        let bedMinute = bedtime(evening: evening, work: work, calendar: calendar, close: close)
        let bed = bedMinute.flatMap { BedtimeReminderEngine.date(minute: $0, after: evening, calendar: calendar) }
        if let shiftWake = BedtimeReminderEngine.wake(work: work, evening: evening, calendar: calendar),
           bed.map({ BedtimeReminderEngine.sleepMinutes(from: $0, to: shiftWake) != nil }) ?? true {
            return minutes(from: day, to: shiftWake, calendar: calendar)
        }
        guard let bedMinute, let work else { return nil }
        let minute = bedMinute + work.sleepNeed - 24 * 60
        return minute >= 0 ? minute : nil
    }

    /// Whether a before-bed habit at `fire` rides on the bedtime reminder
    /// ringing at `ring`.
    static func foldsIntoBedtime(_ fire: Date, ring: Date) -> Bool {
        abs(fire.timeIntervalSince(ring)) <= TimeInterval(bedtimeFoldMinutes * 60)
    }

    /// The before-bed habits the bedtime reminder at `ring` names instead
    /// of each ringing on its own: due that evening, not done yet, and
    /// placed within `bedtimeFoldMinutes` of it, and not held by the
    /// habits' pause (`heldUntil`), which silences them on their own too.
    /// `HabitReminderEngine` leaves exactly these out, so one evening
    /// rings once.
    static func bedtimeHabits(
        _ habits: [Habit],
        entries: [HabitEntry],
        ring: Date,
        work: WorkSchedule?,
        calendar: Calendar,
        heldUntil: Date? = nil,
        close: (Date) -> EveningClose? = { _ in nil }
    ) -> [Habit] {
        let today = calendar.startOfDay(for: ring)
        let evenings = [calendar.date(byAdding: .day, value: -1, to: today), today].compactMap { $0 }
        return habits.filter { habit in
            guard !habit.archived, habit.reminderTime != nil,
                  let anchor = habit.reminderAnchor, anchor.kind == .beforeBed
            else { return false }
            return evenings.contains { evening in
                guard habit.schedule.isDue(on: evening, calendar: calendar),
                      !HabitReminderEngine.isDone(habit, on: evening, entries: entries, calendar: calendar),
                      let fire = fireDate(for: anchor, on: evening, work: work, calendar: calendar, close: close),
                      !PauseEngine.isHeld(fire, until: heldUntil)
                else { return false }
                return foldsIntoBedtime(fire, ring: ring)
            }
        }
    }

    /// Wall-clock minutes after `day`'s midnight, as
    /// `BedtimeReminderEngine.date(minute:after:calendar:)` reads them, so
    /// a daylight-saving day is not an hour off.
    private static func minutes(from day: Date, to date: Date, calendar: Calendar) -> Int {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: date)).day ?? 0
        let clock = calendar.dateComponents([.hour, .minute], from: date)
        return days * 24 * 60 + (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
    }
}
