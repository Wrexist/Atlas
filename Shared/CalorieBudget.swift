import Foundation

/// Where a day stands against its calorie target, judged the same way on
/// Today, Meals, the log success panel and the widgets. Landing within 5%
/// either side counts as reached: 2,080 of 2,000 is on target everywhere,
/// not "full" on one screen and "+80 over" on the next.
enum CalorieBudget: Equatable, Sendable {
    case left(Int)
    case reached
    case over(Int)

    /// Share of the target either side that still counts as reached.
    static let tolerance = 0.05

    /// Nil when there is no target to judge against.
    static func of(total: Int, target: Int) -> CalorieBudget? {
        guard target > 0 else { return nil }
        let band = Double(target) * tolerance
        let remaining = target - total
        if Double(remaining) > band { return .left(remaining) }
        if Double(-remaining) > band { return .over(-remaining) }
        return .reached
    }

    var isOver: Bool {
        if case .over = self { return true }
        return false
    }
}
