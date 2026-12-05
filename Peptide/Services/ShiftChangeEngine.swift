import Foundation

/// Notices when the work hours no longer match the user's days: on two
/// of the last three days the schedule called workdays, they slept
/// through the time to leave or trained during the shift. Today then
/// asks once whether the shifts changed. Quiet until the new year, so
/// the holidays' days off don't count, and for two weeks after an answer.
enum ShiftChangeEngine {
    /// Days looked back over, today left out.
    static let lookBackDays = 3
    /// Days that must not look like work before asking.
    static let minimumDays = 2
    /// An hour's grace after the time to leave.
    static let lateWakeMinutes = 60
    /// Days the question stays away after an answer.
    static let quietDays = 14
    /// No question before this: the holidays break every pattern.
    static let firstAskDay = DateComponents(year: 2027, month: 1, day: 1)

    private static let askedKey = "atlas.shiftChangeAsked"

    /// How many of the last days the schedule called workdays didn't
    /// look like work.
    static func daysOffSchedule(
        schedule: WorkSchedule,
        nights: [SleepScoreEngine.Night],
        workouts: [Date],
        now: Date,
        calendar: Calendar
    ) -> Int {
        let today = calendar.startOfDay(for: now)
        return (1...lookBackDays).filter { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today),
                  let shift = schedule.shift(on: day, calendar: calendar) else { return false }
            let leave = shift.start - schedule.commuteMinutes
            let wake = NowInputEngine.wake(on: day, nights: nights, calendar: calendar)
                .map { NowActionEngine.minuteOfDay($0, calendar: calendar) }
            // A night shift starts after the day's sleep; only a leave
            // time the day's wake can pass counts.
            let sleptThrough = wake.map { leave >= 0 && $0 > leave + lateWakeMinutes } ?? false
            let trainedAtWork = workouts.contains { start in
                calendar.isDate(start, inSameDayAs: day)
                    && (shift.start..<shift.endOnStartDay).contains(NowActionEngine.minuteOfDay(start, calendar: calendar))
            }
            return sleptThrough || trainedAtWork
        }.count
    }

    /// Whether Today should ask now.
    static func shouldAsk(
        schedule: WorkSchedule,
        nights: [SleepScoreEngine.Night],
        workouts: [Date],
        now: Date,
        lastAsked: Date?,
        calendar: Calendar
    ) -> Bool {
        guard schedule.isEnabled,
              let first = calendar.date(from: firstAskDay), now >= first else { return false }
        if let lastAsked, let quietUntil = calendar.date(byAdding: .day, value: quietDays, to: lastAsked), now < quietUntil {
            return false
        }
        return daysOffSchedule(schedule: schedule, nights: nights, workouts: workouts, now: now, calendar: calendar) >= minimumDays
    }

    static func lastAsked(defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: askedKey) as? Date
    }

    static func markAsked(_ now: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(now, forKey: askedKey)
    }

    static func eraseAll(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: askedKey)
    }
}
