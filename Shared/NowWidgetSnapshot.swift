import Foundation

/// Today's Now line for the lock screen and home screen, written by the
/// app as a timeline for the rest of the day: each item takes over at
/// `startsAt`, so the widget moves from "Log lunch" to "Eat something now"
/// at 14:00 without the app running. Titles are localized app-side; the
/// widget can't see the app's model types.
struct NowWidgetSnapshot: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        let startsAt: Date
        let title: String
        let detail: String?
        let systemImage: String
        /// False for a later action shown ahead of time ("At 12:30").
        let isDue: Bool
        /// Names a compound or a dish: hidden on a locked lock screen.
        let isSensitive: Bool
    }

    /// In time order, the first at the day's start, then the next
    /// morning's. Never empty: a day with nothing left has a "Nothing
    /// left for today" item.
    let items: [Item]
    /// Noon the next day: past it the timeline is yesterday's.
    let validUntil: Date

    /// The item showing at `date`, or nil past `validUntil`.
    func item(at date: Date) -> Item? {
        guard date < validUntil else { return nil }
        return items.last { $0.startsAt <= date } ?? items.first
    }

    /// `NowWidget`'s kind, so the app can reload just that widget.
    static let widgetKind = "NowWidget"
    static let fileName = "now-widget.json"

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

    static func decoded(from data: Data) throws -> NowWidgetSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(NowWidgetSnapshot.self, from: data)
    }
}
