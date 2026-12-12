import Foundation

/// The values the portion wheel scrolls through: quarters for servings
/// and packages, 5 g steps for grams. A current amount off that grid
/// (123 g typed exactly, 15 pieces from search) joins the list, so opening the wheel never
/// changes the amount by itself.
enum PortionWheelEngine {
    /// Up to 20, the most pieces smart food search reads ("15 st").
    static let countRange: ClosedRange<Double> = 0.25...20
    static let countStep: Double = 0.25
    /// The step of the −/+ buttons beside a count: halves.
    static let countNudge: Double = 0.5
    static let gramsStep: Double = 5

    static func countValues(including current: Double) -> [Double] {
        values(in: countRange, step: countStep, including: current)
    }

    static func gramValues(including current: Double) -> [Double] {
        values(in: FoodPortionInput.gramsRange, step: gramsStep, including: current)
    }

    /// One nudge up or down, onto the half grid and inside the range:
    /// 0.75 goes up to 1, not 1.25.
    static func nudged(_ count: Double, up: Bool) -> Double {
        let grid = countNudge
        let next = up
            ? ((count / grid).rounded(.down) + 1) * grid
            : ((count / grid).rounded(.up) - 1) * grid
        return min(countRange.upperBound, max(countRange.lowerBound, next))
    }

    private static func values(in range: ClosedRange<Double>, step: Double, including current: Double) -> [Double] {
        var values = Array(stride(from: range.lowerBound, through: range.upperBound, by: step))
        if current.isFinite, current > 0, !values.contains(current) {
            values.append(current)
            values.sort()
        }
        return values
    }
}
