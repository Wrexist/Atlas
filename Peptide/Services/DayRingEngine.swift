import Foundation

/// One day of work and sleep as arcs on a 24-hour clock: the night that
/// ends that morning, the trip in, the shift around its break, the trip
/// home, and the tail of a night shift that began the day before. Pure,
/// minutes on the clock, so the work-and-sleep ring and the week strip
/// draw the same day the reminders plan around.
enum DayRingEngine {
    /// What an arc is. Each kind appears at most once a day, so it can
    /// key the arc and the ring can animate one day into the next.
    enum Kind: String, CaseIterable, Sendable {
        case sleep
        case nightShift
        case nightCommute
        case commuteIn
        case work
        case pause
        case workAfterBreak
        case commuteOut

        var isWork: Bool { self == .nightShift || self == .work || self == .workAfterBreak }
        var isCommute: Bool { self == .nightCommute || self == .commuteIn || self == .commuteOut }
    }

    /// A stretch of the clock. `start` is 0..<1440; `length` may run past
    /// midnight, where it wraps.
    struct Arc: Equatable, Identifiable, Sendable {
        let kind: Kind
        let start: Int
        let length: Int

        var id: Kind { kind }
    }

    struct Day: Equatable, Sendable {
        let arcs: [Arc]
        let shift: WorkSchedule.Shift?
        /// When the night before starts and ends, on the clock.
        let bedtime: Int
        let wake: Int

        var sleepMinutes: Int { ((wake - bedtime) % dayMinutes + dayMinutes) % dayMinutes }

        func arc(_ kind: Kind) -> Arc? { arcs.first { $0.kind == kind } }
    }

    static let dayMinutes = 24 * 60
    /// The bedtime used before anything is set or learned.
    static let defaultBedtime = 23 * 60

    /// The day whose own shift is `today`, after a day whose shift was
    /// `yesterday`. `bedtime` is the usual one, minutes after the
    /// evening's midnight (past 1440 is after midnight).
    static func day(
        today: WorkSchedule.Shift?,
        yesterday: WorkSchedule.Shift?,
        commute: Int,
        bedtime: Int,
        sleep: Int,
        morning: Int
    ) -> Day {
        var arcs: [Arc] = []
        let night = yesterday.flatMap { $0.isOvernight ? $0 : nil }
        if let night {
            arcs.append(Arc(kind: .nightShift, start: 0, length: night.end))
            if commute > 0 { arcs.append(Arc(kind: .nightCommute, start: night.end, length: commute)) }
        }
        if let today {
            arcs += shiftArcs(today, commute: commute)
        }
        let (bed, wake) = sleepWindow(today: today, night: night, commute: commute, bedtime: bedtime, sleep: sleep, morning: morning)
        let sleepArc = Arc(kind: .sleep, start: wrap(bed), length: ((wake - bed) % dayMinutes + dayMinutes) % dayMinutes)
        return Day(arcs: [sleepArc] + arcs, shift: today, bedtime: wrap(bed), wake: wrap(wake))
    }

    /// The day's ring from a schedule, single-day changes included. The
    /// usual bedtime is the one the user set, else the one learned before
    /// this kind of day, else 23:00.
    static func day(on date: Date, schedule: WorkSchedule, calendar: Calendar) -> Day {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: date) ?? date
        let shift = schedule.shift(on: date, calendar: calendar)
        return day(
            today: shift,
            yesterday: schedule.shift(on: yesterday, calendar: calendar),
            commute: schedule.commuteMinutes,
            bedtime: schedule.bedtime(beforeWorkday: shift != nil),
            sleep: schedule.sleepNeed,
            morning: schedule.morningNeed
        )
    }

    // MARK: - Pieces

    private static func shiftArcs(_ shift: WorkSchedule.Shift, commute: Int) -> [Arc] {
        var arcs: [Arc] = []
        if commute > 0 { arcs.append(Arc(kind: .commuteIn, start: wrap(shift.start - commute), length: commute)) }
        // A night shift is drawn to midnight; the morning shows it as
        // the next day's night shift.
        let end = min(shift.endOnStartDay, dayMinutes)
        if let pause = shift.pause, pause.upperBound <= end {
            arcs.append(Arc(kind: .work, start: shift.start, length: pause.lowerBound - shift.start))
            arcs.append(Arc(kind: .pause, start: wrap(pause.lowerBound), length: pause.count))
            arcs.append(Arc(kind: .workAfterBreak, start: wrap(pause.upperBound), length: end - pause.upperBound))
        } else {
            arcs.append(Arc(kind: .work, start: shift.start, length: end - shift.start))
        }
        if commute > 0, !shift.isOvernight {
            arcs.append(Arc(kind: .commuteOut, start: wrap(shift.end), length: commute))
        }
        return arcs.filter { $0.length > 0 }
    }

    /// The night that ends this morning. After a night shift: from coming
    /// home, as long as the sleep the user needs. Before a day shift: a
    /// full night before the alarm, never later than the usual bedtime,
    /// waking at the alarm or after a full night, whichever is first.
    /// Otherwise the usual bedtime and a full night.
    private static func sleepWindow(
        today: WorkSchedule.Shift?,
        night: WorkSchedule.Shift?,
        commute: Int,
        bedtime: Int,
        sleep: Int,
        morning: Int
    ) -> (bed: Int, wake: Int) {
        if let night {
            let home = night.end + commute
            return (home, home + sleep)
        }
        if let today, !today.isOvernight {
            let alarm = today.start - commute - morning
            let bed = WorkScheduleEngine.bedtime(before: today, commute: commute, latest: bedtime, sleep: sleep, morning: morning) ?? bedtime
            // A full night ends before the alarm after a late shift.
            return (bed, min(alarm + dayMinutes, bed + sleep))
        }
        return (bedtime, bedtime + sleep)
    }

    static func wrap(_ minute: Int) -> Int {
        ((minute % dayMinutes) + dayMinutes) % dayMinutes
    }
}
