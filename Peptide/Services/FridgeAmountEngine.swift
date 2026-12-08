import Foundation

/// How much of an item is left, read from the product's amount ("500 g",
/// "1,5 l", "6 st"), and what using some of it leaves.
///
/// An item is `count` packages; at most one of them is opened, and
/// `FridgeItem.openLeft` says how much is left in it. Pure.
enum FridgeAmountEngine {

    enum Unit: String, Sendable {
        case gram, millilitre, piece
    }

    /// One package: its size in grams, millilitres or pieces.
    struct Package: Equatable, Sendable {
        let size: Double
        let unit: Unit
    }

    /// The package an amount describes, or nil when it names no unit or
    /// no size ("en burk", "stor"). A multipack ("4 x 125 g") is the
    /// whole pack: 500 g.
    static func package(_ amount: String?) -> Package? {
        guard let amount else { return nil }
        let text = amount.lowercased().replacingOccurrences(of: ",", with: ".")
        let pattern = #/(?:(\d+)\s*[x×]\s*)?(\d+(?:\.\d+)?)\s*(kg|mg|gram|gr|g|liter|litre|l|dl|cl|ml|st|pcs|pieces|piece|stycken)\b/#
        guard let match = text.matches(of: pattern).last, let size = Double(match.output.2), size > 0 else { return nil }
        let value = size * (match.output.1.flatMap { Double($0) } ?? 1)
        switch match.output.3 {
        case "kg": return Package(size: value * 1000, unit: .gram)
        case "mg": return Package(size: value / 1000, unit: .gram)
        case "gram", "gr", "g": return Package(size: value, unit: .gram)
        case "liter", "litre", "l": return Package(size: value * 1000, unit: .millilitre)
        case "dl": return Package(size: value * 100, unit: .millilitre)
        case "cl": return Package(size: value * 10, unit: .millilitre)
        case "ml": return Package(size: value, unit: .millilitre)
        default: return Package(size: value, unit: .piece)
        }
    }

    /// Everything left: the whole packages plus what is in the opened one.
    static func left(_ item: FridgeItem, package: Package) -> Double {
        Double(max(0, item.count - 1)) * package.size + min(package.size, max(0, item.openLeft ?? package.size))
    }

    /// The item after `amount` of it is used, or nil when that was all of
    /// it. Using more than the opened package holds opens the next one.
    static func using(_ amount: Double, of item: FridgeItem, package: Package) -> FridgeItem? {
        let rest = left(item, package: package) - max(0, amount)
        guard rest > tolerance else { return nil }
        var updated = item
        updated.count = Int((rest / package.size - tolerance / package.size).rounded(.up))
        let open = rest - Double(updated.count - 1) * package.size
        updated.openLeft = abs(open - package.size) <= tolerance ? nil : open
        return updated
    }

    /// How many uses the usual amount is learned from.
    static let usesKept = 5

    /// `uses` with `amount` added, the oldest dropped past `usesKept`.
    static func remembering(_ amount: Double, in uses: [Double]?) -> [Double] {
        Array(((uses ?? []) + [amount]).suffix(usesKept))
    }

    /// The amount usually taken: the median of the kept uses, once there
    /// are two, rounded as a person would say it (5 g, whole pieces).
    static func usual(_ uses: [Double]?, unit: Unit) -> Double? {
        guard let uses, uses.count >= 2 else { return nil }
        let sorted = uses.sorted()
        let middle = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        let step: Double = unit == .piece ? 1 : 5
        return max(step, (median / step).rounded() * step)
    }

    /// Under a fifth of the last package left: worth buying again, so it
    /// no longer counts as at home for recipes and the shopping list.
    static func isNearlyEmpty(_ item: FridgeItem, package: Package) -> Bool {
        guard item.count == 1, let open = item.openLeft else { return false }
        return open <= package.size * nearlyEmptyShare + tolerance
    }

    static let nearlyEmptyShare = 0.2

    /// One-tap amounts to use, smallest first, each less than what is left:
    /// steps that suit the package, then half of what is left.
    static func quickAmounts(left: Double, package: Package) -> [Double] {
        let steps: [Double]
        switch package.unit {
        case .piece:
            steps = [1, 2]
        case .gram, .millilitre:
            switch package.size {
            case ..<201: steps = [25, 50]
            case ..<601: steps = [50, 100]
            case ..<1501: steps = [100, 250]
            default: steps = [250, 500]
            }
        }
        var amounts = steps.filter { $0 < left - tolerance }
        let half = package.unit == .piece ? (left / 2).rounded(.down) : roundedHalf(left)
        if half > (amounts.last ?? 0), half < left - tolerance { amounts.append(half) }
        return amounts
    }

    /// Half, rounded to a number that reads well: 5 g under 100, else 10.
    private static func roundedHalf(_ left: Double) -> Double {
        let step: Double = left < 200 ? 5 : 10
        return max(step, (left / 2 / step).rounded() * step)
    }

    static let tolerance = 0.001
}
