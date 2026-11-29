import Foundation

/// The training period with a first day: "Day 23 of 84" motivates where a
/// bare date doesn't, and weight, photos and lifts compare back to day 1.
/// Rides the profile blob (`ProfileExtension`), so no new CloudKit field.
struct ProgramPlan: Codable, Equatable, Sendable {
    /// Start of day 1.
    var start: Date
    var lengthDays: Int
    /// Set once the day-one waist is saved. Health holds the reading
    /// itself, so this is all the sheet can tick off.
    var waistLogged = false
    /// When the plan was last changed, so a sync keeps the newer one.
    var updatedAt: Date

    static let defaultLengthDays = 84
    /// 8, 12 and 16 weeks.
    static let lengthChoices = [56, 84, 112]
}
