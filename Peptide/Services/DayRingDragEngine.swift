import Foundation

/// What a finger on the day ring changes. Each handle sits where its
/// time is on the clock; dragging it turns the angle into a minute,
/// snapped, and that minute into the setting it stands for. Pure, so the
/// ring on the Work & sleep page and the one in setup move the same way.
enum DayRingDragEngine {
    enum Handle: String, CaseIterable, Sendable {
        case bedtime
        case wake
        case workStart
        case workEnd

        var isSleep: Bool { self == .bedtime || self == .wake }
        /// Sleep moves in the half hours its pickers offer; work in quarters.
        var step: Int { isSleep ? 30 : 15 }
    }

    /// The shortest shift a drag can leave.
    static let minimumShift = 60

    /// Where each handle sits on `day`'s clock. Sleep handles only on a
    /// night that follows the usual bedtime, not the day-sleep after a
    /// night shift; work handles only on a shift that ends the same day.
    static func handles(in day: DayRingEngine.Day) -> [Handle: Int] {
        var result: [Handle: Int] = [:]
        if day.arc(.nightShift) == nil {
            result[.bedtime] = DayRingEngine.wrap(day.bedtime)
            result[.wake] = DayRingEngine.wrap(day.wake)
        }
        if let shift = day.shift, !shift.isOvernight {
            result[.workStart] = shift.start
            result[.workEnd] = shift.end
        }
        return result
    }

    /// The clock minute at an angle in turns from midnight at the top,
    /// clockwise, rounded to `step`.
    static func minute(turns: Double, step: Int) -> Int {
        let raw = (turns - turns.rounded(.down)) * Double(DayRingEngine.dayMinutes)
        let snapped = Int((raw / Double(step)).rounded()) * step
        return DayRingEngine.wrap(snapped)
    }

    /// The usual bedtime a drag to `minute` sets, as minutes after the
    /// evening's midnight, kept to the bedtimes the picker offers.
    static func bedtime(at minute: Int) -> Int {
        let evening = minute < 12 * 60 ? minute + DayRingEngine.dayMinutes : minute
        let choices = WorkSchedule.bedtimeChoices
        return min(max(evening, choices.first ?? evening), choices.last ?? evening)
    }

    /// The sleep need a drag of the wake handle to `minute` sets, after a
    /// bedtime of `bedtime` on the clock, kept to the picker's range.
    static func sleep(wakingAt minute: Int, bedtime: Int) -> Int {
        let length = DayRingEngine.wrap(minute - bedtime)
        let choices = WorkSchedule.sleepChoices
        return min(max(length, choices.first ?? length), choices.last ?? length)
    }

    /// `shift` with one end moved to `minute`. The shift keeps at least
    /// `minimumShift` and stays within the day; a break that no longer
    /// fits moves to the middle.
    static func moving(_ shift: WorkSchedule.Shift, _ handle: Handle, to minute: Int) -> WorkSchedule.Shift {
        var moved = shift
        switch handle {
        case .workStart:
            moved.start = min(minute, shift.end - minimumShift)
        case .workEnd:
            let end = minute == 0 ? DayRingEngine.dayMinutes - handle.step : minute
            moved.end = max(end, shift.start + minimumShift)
        case .bedtime, .wake:
            return shift
        }
        if let breakStart = moved.breakStart,
           breakStart < moved.start || breakStart + moved.breakMinutes > moved.end {
            let middle = (moved.start + moved.end - moved.breakMinutes) / 2
            moved.breakStart = middle / 15 * 15
        }
        return moved
    }
}
