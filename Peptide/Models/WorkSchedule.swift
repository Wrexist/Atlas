import Foundation

/// When the user is at work: a usual week plus single days that differ
/// (an extra shift, a swapped one, a day off). Reminders, Today's plan,
/// the evening close and the session builder read it through
/// `WorkScheduleEngine`, so nothing asks for a workout mid-shift.
/// Rides the profile blob (`ProfileExtension`), so no new CloudKit field.
struct WorkSchedule: Codable, Equatable, Sendable {
    /// One shift, on the clock of the day it starts.
    struct Shift: Codable, Hashable, Sendable {
        /// Minutes after midnight.
        var start: Int
        /// Minutes after midnight. At or before `start` it ends the next
        /// morning: a night shift.
        var end: Int
        /// Start of the break, minutes after the shift day's midnight; nil
        /// without one.
        var breakStart: Int?
        var breakMinutes: Int

        /// The usual office day new weekdays start from.
        static let standard = Shift(start: 8 * 60, end: 17 * 60, breakStart: 12 * 60, breakMinutes: 30)
        static let breakLengths = [15, 30, 45, 60]

        var isOvernight: Bool { end <= start }

        /// The end on the start day's clock: past 1440 for a night shift.
        var endOnStartDay: Int { isOvernight ? end + 24 * 60 : end }

        /// Time at work, less the break.
        var workMinutes: Int { endOnStartDay - start - (breakStart == nil ? 0 : breakMinutes) }

        /// The break on the start day's clock, when it falls inside the shift.
        var pause: Range<Int>? {
            guard let breakStart, breakMinutes > 0 else { return nil }
            let begins = breakStart < start ? breakStart + 24 * 60 : breakStart
            let ends = begins + breakMinutes
            guard begins >= start, ends <= endOnStartDay else { return nil }
            return begins..<ends
        }
    }

    var isEnabled: Bool
    /// `Calendar` weekday (1 = Sunday) to its usual shift. A weekday
    /// missing here is off.
    var weekly: [Int: Shift]
    /// Single days, `DayKey.dashed`, that work a different shift than
    /// the usual week, or one on a usual day off.
    var extraShifts: [String: Shift]
    /// Single days, `DayKey.dashed`, off although the week works them.
    var daysOff: Set<String>
    /// Travel each way, counted as busy around every shift.
    var commuteMinutes: Int
    /// When it was last changed, so a sync keeps the newer one.
    var updatedAt: Date

    static let commuteChoices = [0, 15, 30, 45, 60]

    /// Monday to Friday, eight to five, off until switched on.
    static func starter(updatedAt: Date = Date()) -> WorkSchedule {
        WorkSchedule(
            isEnabled: false,
            weekly: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, Shift.standard) }),
            extraShifts: [:],
            daysOff: [],
            commuteMinutes: 0,
            updatedAt: updatedAt
        )
    }

    /// The shift worked on `day`: that day's exception when there is one,
    /// else the usual week's. Nil on a day off or while switched off.
    func shift(on day: Date, calendar: Calendar) -> Shift? {
        guard isEnabled else { return nil }
        let key = DayKey.dashed(day, calendar: calendar)
        if daysOff.contains(key) { return nil }
        return extraShifts[key] ?? weekly[calendar.component(.weekday, from: day)]
    }

    /// The usual week's shift on a weekday, exceptions aside.
    func usualShift(weekday: Int) -> Shift? {
        isEnabled ? weekly[weekday] : nil
    }

    /// Whether `day` differs from the usual week.
    func isException(_ day: Date, calendar: Calendar) -> Bool {
        let key = DayKey.dashed(day, calendar: calendar)
        return daysOff.contains(key) || extraShifts[key] != nil
    }

    /// Exceptions before `day` plan nothing any more.
    func pruned(before day: Date, calendar: Calendar) -> WorkSchedule {
        let today = DayKey.dashed(day, calendar: calendar)
        var copy = self
        copy.extraShifts = extraShifts.filter { $0.key >= today }
        copy.daysOff = daysOff.filter { $0 >= today }
        return copy
    }
}

extension Notification.Name {
    /// Posted after the work hours are saved. Today plans around them.
    static let workScheduleDidChange = Notification.Name("atlas.workScheduleDidChange")
}
