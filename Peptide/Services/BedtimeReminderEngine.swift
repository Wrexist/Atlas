import Foundation

/// When tonight's wind-down reminder rings and how much sleep it names.
/// The bedtime is the one picked when the day was closed, else the one
/// the user set in Work & sleep or Atlas learned, moved earlier for a full
/// night before an early shift (as the close sheet suggests it). Never a
/// guess: with neither, nothing rings.
enum BedtimeReminderEngine {
    /// How long before bed it rings.
    static let leadMinutes = 30
    /// "15 min more" puts it off this long, once.
    static let laterMinutes = 15
    /// Past this, the wake is for an evening shift rather than after a
    /// night's sleep, so the reminder names no sleep.
    static let longestNight = 12 * 60

    struct Plan: Equatable, Sendable {
        let bed: Date
        let fireDate: Date
        /// Tomorrow's wake, when tomorrow's shift says when it is.
        let wake: Date?
    }

    /// The next reminder to ring: last night's or tonight's, whichever
    /// is still ahead. An evening whose bedtime was already tapped away
    /// (on the Now card or with "Going to bed") rings nothing.
    static func plan(
        now: Date,
        work: WorkSchedule?,
        calendar: Calendar,
        close: (Date) -> EveningClose?
    ) -> Plan? {
        let today = calendar.startOfDay(for: now)
        for offset in [-1, 0] {
            guard let evening = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let closed = close(evening)
            guard closed?.bedtimeAcknowledged != true,
                  let minute = closed?.bedtimeMinute ?? plannedBedtime(work: work, evening: evening, calendar: calendar),
                  let bed = date(minute: minute, after: evening, calendar: calendar),
                  let fire = calendar.date(byAdding: .minute, value: -leadMinutes, to: bed),
                  fire > now
            else { continue }
            return Plan(bed: bed, fireDate: fire, wake: wake(work: work, evening: evening, calendar: calendar))
        }
        return nil
    }

    /// The evening's bedtime from Work & sleep: the user's own, else the
    /// learned one for the kind of day ahead, moved earlier for a full
    /// night before tomorrow's shift, but never before home from tonight's
    /// shift plus half an hour. Nil while neither is known or Atlas
    /// doesn't plan bedtime around work.
    static func plannedBedtime(work: WorkSchedule?, evening: Date, calendar: Calendar) -> Int? {
        guard let work = work?.planning(.bedtime), let tomorrow = tomorrow(after: evening, calendar: calendar),
              let usual = work.bedtimeMinutes
                ?? work.usualBedtime(beforeWorkday: WorkLearningEngine.isWorkday(tomorrow, schedule: work, calendar: calendar))
        else { return nil }
        let fullNight = WorkScheduleEngine.bedtime(
            before: work.shift(on: tomorrow, calendar: calendar),
            commute: work.commuteMinutes,
            latest: usual,
            sleep: work.sleepNeed,
            morning: work.morningNeed
        ) ?? usual
        return WorkScheduleEngine.bedtime(
            fullNight,
            after: WorkScheduleEngine.blocks(on: calendar.startOfDay(for: evening), schedule: work, calendar: calendar)
        )
    }

    /// When the user gets up tomorrow: the shift's start, less the
    /// commute and the morning. Nil on a day off.
    static func wake(work: WorkSchedule?, evening: Date, calendar: Calendar) -> Date? {
        guard let work = work?.planning(.bedtime), let tomorrow = tomorrow(after: evening, calendar: calendar),
              let shift = work.shift(on: tomorrow, calendar: calendar)
        else { return nil }
        return calendar.date(byAdding: .minute, value: shift.start - work.commuteMinutes - work.morningNeed, to: tomorrow)
    }

    /// Whole minutes of sleep from `bed` to `wake`; nil without a wake,
    /// or for one that isn't after a night's sleep.
    static func sleepMinutes(from bed: Date, to wake: Date?) -> Int? {
        guard let wake else { return nil }
        let minutes = Int(wake.timeIntervalSince(bed) / 60)
        return (1...longestNight).contains(minutes) ? minutes : nil
    }

    /// `minute` after the evening's midnight on the wall clock: past 1440
    /// is the next morning, set by hour so a daylight-saving night reads
    /// right.
    static func date(minute: Int, after evening: Date, calendar: Calendar) -> Date? {
        let day = calendar.date(byAdding: .day, value: minute / (24 * 60), to: calendar.startOfDay(for: evening)) ?? evening
        let wall = minute % (24 * 60)
        return calendar.date(bySettingHour: wall / 60, minute: wall % 60, second: 0, of: day)
    }

    private static func tomorrow(after evening: Date, calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: evening))
    }
}
