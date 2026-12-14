import Foundation

/// Today's energy for the Energy widget: the reading when the app last
/// worked it out, and the expected curve on to bedtime, so the widget can
/// step along the curve on its own between app refreshes. Written by the
/// app, the only process with Health access, to the App Group container;
/// its own file, like `ActivityRingsSnapshot`, so a refresh doesn't spend
/// the other widgets' reload budget.
struct EnergyWidgetSnapshot: Codable, Equatable, Sendable {
    struct Point: Codable, Equatable, Sendable {
        let date: Date
        /// Energy, 0…100.
        let value: Int
    }

    /// When the app worked out `now`.
    let updated: Date
    /// Energy at `updated`.
    let now: Int
    /// The expected curve after `updated`, ending at bedtime; empty
    /// without a bedtime to come.
    let ahead: [Point]
    /// The bottom of a dip worth knowing about, if one is coming.
    let dip: Point?

    /// The reading for `date`: `now` until the curve's first point after
    /// it, then the latest point at or before `date`. Nil once the curve
    /// has run out, or more than `staleAfter` past the update without
    /// one: the widget shows nothing rather than an old guess.
    func value(at date: Date) -> Int? {
        if let last = ahead.last, date > last.date { return nil }
        if ahead.isEmpty, date.timeIntervalSince(updated) > Self.staleAfter { return nil }
        return ahead.last(where: { $0.date <= date })?.value ?? now
    }

    /// A reading with no curve ahead holds this long.
    static let staleAfter: TimeInterval = 2 * 3600

    /// Matches `EnergyWidget.kind`, so the app can reload just this widget.
    static let widgetKind = "EnergyWidget"
    static let fileName = "energy-widget.json"

    static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)?
            .appendingPathComponent(fileName)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    static func decoded(from data: Data) throws -> EnergyWidgetSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(EnergyWidgetSnapshot.self, from: data)
    }
}
