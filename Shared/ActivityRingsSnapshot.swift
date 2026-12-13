import Foundation

/// Today's Apple Watch Activity rings (Move, Exercise, Stand) for the
/// Activity rings widget. The app reads them from Health, the only
/// process with Health access, and writes them to the App Group
/// container. Its own file rather than fields on `WidgetData`: active
/// energy changes all day, and rewriting the shared payload for it would
/// spend every other widget's reload budget too.
struct ActivityRingsSnapshot: Codable, Equatable, Sendable {
    /// What the Move ring counts: active calories, or minutes when the
    /// Watch is set to Move time (`HKActivityMoveMode.appleMoveTime`).
    enum MoveUnit: String, Codable, Sendable {
        case kilocalories
        case minutes
    }

    struct Ring: Codable, Equatable, Sendable {
        let value: Double
        let goal: Double

        /// Past 1 once the ring is closed and running a second lap.
        var progress: Double {
            goal > 0 ? max(value, 0) / goal : 0
        }

        /// The same goal with nothing done yet.
        var reset: Ring {
            Ring(value: 0, goal: goal)
        }
    }

    /// Start of the day these rings belong to.
    let day: Date
    let move: Ring
    let moveUnit: MoveUnit
    let exercise: Ring
    let stand: Ring

    /// The rings as of `now`. Past midnight, before the app has read the
    /// new day, that is empty rings with the same goals, which is what
    /// the Watch shows too, not yesterday's closed rings.
    func forDisplay(at now: Date, calendar: Calendar = .current) -> ActivityRingsSnapshot {
        guard !calendar.isDate(day, inSameDayAs: now) else { return self }
        return ActivityRingsSnapshot(
            day: calendar.startOfDay(for: now),
            move: move.reset,
            moveUnit: moveUnit,
            exercise: exercise.reset,
            stand: stand.reset
        )
    }

    /// Matches `ActivityRingsWidget.kind`, so the app can reload just this widget.
    static let widgetKind = "ActivityRingsWidget"
    static let fileName = "activity-rings-widget.json"

    static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)?
            .appendingPathComponent(fileName)
    }

    /// ISO-8601 dates, like `widget-data.json`, so the file reads the
    /// same in either process whatever the default strategy becomes.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    static func decoded(from data: Data) throws -> ActivityRingsSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ActivityRingsSnapshot.self, from: data)
    }
}
