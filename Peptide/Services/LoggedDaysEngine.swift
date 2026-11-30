import Foundation

/// "Days logged" on Profile: calendar days with anything on them.
enum LoggedDaysEngine {
    /// The number of calendar days that hold at least one of `dates` or
    /// `dayKeys`. Day keys are `DayKey.dashed` values, the form supplement
    /// check-offs are stored in.
    static func count(_ dates: [Date], dayKeys: [String] = [], calendar: Calendar = .current) -> Int {
        Set(dates.map { DayKey.dashed($0, calendar: calendar) }).union(dayKeys).count
    }
}
