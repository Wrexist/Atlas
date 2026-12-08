import Foundation

/// What is at home, as lines for the diet coach's brief, so "what should
/// I eat tonight" starts from the fridge and from what has to go first.
///
/// English, since the brief is read by the model, not the user. Pure: the
/// clock and the calendar are passed in.
enum FridgeBriefEngine {

    /// Most items named per line: a full fridge would crowd out the week's
    /// log, which the proxy keeps first.
    static let maxItems = 25

    static func lines(
        items: [FridgeItem],
        products: [UUID: FridgeProduct],
        now: Date,
        calendar: Calendar
    ) -> [String] {
        let known = FridgeEngine.sorted(items, products: products).compactMap { item in
            products[item.productID].map { (item, $0) }
        }
        guard !known.isEmpty else { return [] }
        let first = known.filter { FridgeEngine.freshness($0.0.expiresOn, now: now, calendar: calendar).needsUse }
        let rest = known.filter { pair in !first.contains { $0.0.id == pair.0.id } }

        var lines: [String] = []
        if !first.isEmpty {
            let named = first.prefix(maxItems).map { item, product in
                "\(described(item, product)) (\(useBy(item, now: now, calendar: calendar)))"
            }
            lines.append("Use first: " + named.joined(separator: "; ") + ".")
        }
        for place in FridgePlace.allCases {
            let here = rest.filter { $0.0.place == place }
            guard !here.isEmpty else { continue }
            let named = here.prefix(maxItems).map { described($0.0, $0.1) }
            let more = here.count > maxItems ? " and \(here.count - maxItems) more" : ""
            lines.append("\(heading(place)): " + named.joined(separator: "; ") + more + ".")
        }
        return lines
    }

    /// "Milk, 400 ml left", "Eggs, 2 × 6 pcs", "Garlic".
    static func described(_ item: FridgeItem, _ product: FridgeProduct) -> String {
        let name = product.displayName
        if let package = FridgeAmountEngine.package(product.amount) {
            if item.openLeft != nil {
                return "\(name), \(amount(FridgeAmountEngine.left(item, package: package), unit: package.unit)) left"
            }
            let size = amount(package.size, unit: package.unit)
            return item.count > 1 ? "\(name), \(item.count) × \(size)" : "\(name), \(size)"
        }
        return item.count > 1 ? "\(name), \(item.count) pcs" : name
    }

    private static func useBy(_ item: FridgeItem, now: Date, calendar: Calendar) -> String {
        switch FridgeEngine.freshness(item.expiresOn, now: now, calendar: calendar) {
        case .expired(let days): days == 1 ? "past use-by since yesterday" : "past use-by \(days) days ago"
        case .today: "use by today"
        case .soon(let days): days == 1 ? "use by tomorrow" : "use within \(days) days"
        case .fresh, .unknown: "use soon"
        }
    }

    private static func amount(_ value: Double, unit: FridgeAmountEngine.Unit) -> String {
        let rounded = value.rounded()
        switch unit {
        case .gram: return rounded >= 1000 ? "\(trimmed(value / 1000)) kg" : "\(Int(rounded)) g"
        case .millilitre: return rounded >= 1000 ? "\(trimmed(value / 1000)) l" : "\(Int(rounded)) ml"
        case .piece: return "\(trimmed(value)) pcs"
        }
    }

    private static func trimmed(_ value: Double) -> String {
        let tenths = (value * 10).rounded() / 10
        return tenths == tenths.rounded() ? "\(Int(tenths))" : "\(tenths)"
    }

    private static func heading(_ place: FridgePlace) -> String {
        switch place {
        case .fridge: "In the fridge"
        case .freezer: "In the freezer"
        case .pantry: "In the cupboard"
        }
    }
}
