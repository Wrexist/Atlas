import Foundation

/// The day's result as shown when the day was closed, kept on the day's
/// `WinsDay` (device-local) so the next closes can compare and look for
/// patterns. See `DayScoreEngine`.
struct DayResult: Codable, Equatable, Sendable {
    var score: Int
    var band: DayScoreEngine.Band
    /// The parts that applied that day, each with its credit.
    var credits: [DayScoreEngine.PartCredit]
    /// When "Close the day" was tapped.
    var closedAt: Date?

    func credit(_ part: DayScoreEngine.Part) -> Double? {
        credits.first { $0.part == part }?.credit
    }

    /// Earned parts, the heaviest share of the score first.
    var earnedParts: [DayScoreEngine.Part] {
        credits
            .filter { $0.credit >= DayScoreEngine.earnedCredit }
            .sorted { $0.part.weight * $0.credit > $1.part.weight * $1.credit }
            .map(\.part)
    }
}
