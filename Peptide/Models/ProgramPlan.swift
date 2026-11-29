import Foundation

/// The training period with a first day: "Day 23 of 84" motivates where a
/// bare date doesn't, and weight, photos and lifts compare back to day 1.
/// Rides the profile blob (`ProfileExtension`), so no new CloudKit field.
struct ProgramPlan: Codable, Equatable, Sendable {
    /// Day 1 as a calendar date ("2027-01-01", `DayKey.dashed`), so a
    /// trip across time zones doesn't move it.
    var startDay: String
    var lengthDays: Int
    /// The day 1 whose waist was saved. Health holds the reading itself;
    /// moving the start day asks for it again.
    var waistLoggedDay: String?
    /// When the plan was last changed, so a sync keeps the newer one.
    var updatedAt: Date

    static let defaultLengthDays = 84
    /// 8, 12 and 16 weeks.
    static let lengthChoices = [56, 84, 112]

    init(start: Date, lengthDays: Int, waistLoggedDay: String? = nil, updatedAt: Date, calendar: Calendar = .current) {
        self.startDay = DayKey.dashed(start, calendar: calendar)
        self.lengthDays = lengthDays
        self.waistLoggedDay = waistLoggedDay
        self.updatedAt = updatedAt
    }

    var waistLogged: Bool { waistLoggedDay == startDay }

    /// Start of day 1 in `calendar`'s time zone.
    func start(in calendar: Calendar) -> Date {
        let parts = startDay.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return calendar.startOfDay(for: updatedAt) }
        return date
    }

    /// The same plan with nothing changed but the timestamp.
    func isSame(as other: ProgramPlan) -> Bool {
        startDay == other.startDay && lengthDays == other.lengthDays && waistLoggedDay == other.waistLoggedDay
    }
}
