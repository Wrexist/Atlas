import Foundation

/// "Days logged" on Profile: calendar days with anything on them.
enum LoggedDaysEngine {
    /// The number of calendar days that hold at least one of `dates`.
    static func count(_ dates: [Date], calendar: Calendar = .current) -> Int {
        Set(dates.map { calendar.startOfDay(for: $0) }).count
    }
}
