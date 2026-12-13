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
        /// The day's "Nothing left for today" item, which has nothing to
        /// do now or next.
        var isDone = false
        /// What the widget's Done button does for this item; nil when it
        /// takes a choice (scan, workout, a weight) and only opens Atlas.
        var doneAction: DoneAction?

        private enum CodingKeys: String, CodingKey {
            case startsAt, title, detail, systemImage, isDue, isSensitive, isDone, doneAction
        }
    }

    /// One tap that finishes a Now item without opening Atlas.
    struct DoneAction: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable {
            /// Copies the slot's usual meal, as the meal reminder's "Log my usual".
            case usualMeal
            /// Eats the planned prep box as the slot's meal.
            case prepBox
            case water
            case dose
            /// Checks off the supplements due now, as the Control Center
            /// control does.
            case supplements
            /// Ticks a yes/no habit off for today.
            case habit
        }

        let kind: Kind
        /// The meal slot's raw value for a meal, the dose's entry UUID,
        /// the supplements' minute of the day, the habit's UUID; nil for
        /// water.
        let entity: String?

        /// The item this finishes, the same all day: with the day, what a
        /// second tap is matched against.
        var itemID: String {
            entity.map { "\(kind.rawValue).\($0)" } ?? kind.rawValue
        }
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

extension NowWidgetSnapshot.Item {
    /// A snapshot written before `isDone` or `doneAction` existed
    /// decodes them as false and nil. An action a later build added is
    /// dropped rather than failing the whole snapshot.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        startsAt = try container.decode(Date.self, forKey: .startsAt)
        title = try container.decode(String.self, forKey: .title)
        detail = try container.decodeIfPresent(String.self, forKey: .detail)
        systemImage = try container.decode(String.self, forKey: .systemImage)
        isDue = try container.decode(Bool.self, forKey: .isDue)
        isSensitive = try container.decode(Bool.self, forKey: .isSensitive)
        isDone = try container.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
        doneAction = try? container.decodeIfPresent(NowWidgetSnapshot.DoneAction.self, forKey: .doneAction)
    }
}
