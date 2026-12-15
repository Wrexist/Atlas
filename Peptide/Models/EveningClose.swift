import Foundation

/// The evening's 30-second close: tomorrow's workout, tomorrow's prep box
/// and tonight's bedtime, decided the night before so the morning starts
/// without choices. Today's Now card reads the close made last night as
/// the day's plan, and the one made tonight for the bedtime row.
///
/// Device-local (UserDefaults), like the reminder times: it plans one
/// phone's next day, and a stale copy synced to another device would
/// plan the wrong one.
struct EveningClose: Codable, Equatable, Sendable {
    /// Start of the day whose evening was closed. The plan is for the day after.
    let closedOn: Date
    /// Tomorrow's routine; nil with `isRestDay` false lets the rotation pick.
    var routineID: UUID?
    var isRestDay: Bool
    /// The prep-box batch to eat tomorrow.
    var boxBatchID: UUID?
    /// Tonight's bedtime, in minutes after `closedOn`'s midnight. Past
    /// 1440 is after midnight.
    var bedtimeMinute: Int
    /// Set by tapping the bedtime row, which takes it off tonight's card.
    var bedtimeAcknowledged = false

    private static let key = "atlas.eveningClose.v1"

    /// The closes kept: tonight's and last night's. Older ones plan
    /// nothing any more.
    static func stored(defaults: UserDefaults = .standard) -> [EveningClose] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([EveningClose].self, from: data)) ?? []
    }

    /// The close made on the evening of `day`.
    static func closed(on day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) -> EveningClose? {
        stored(defaults: defaults).first { calendar.isDate($0.closedOn, inSameDayAs: day) }
    }

    /// Last night's close: the plan for `day`.
    static func plan(for day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) -> EveningClose? {
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return nil }
        return closed(on: yesterday, calendar: calendar, defaults: defaults)
    }

    /// Whether `day` is planned as rest: true once "Not today" let its
    /// workout go, else last night's pick. Nil when neither planned it.
    static func plannedRest(for day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) -> Bool? {
        if SkippedTraining.isSkipped(on: day, calendar: calendar, defaults: defaults) { return true }
        return plan(for: day, calendar: calendar, defaults: defaults)?.isRestDay
    }

    /// Replaces any close of the same evening and keeps only last
    /// night's beside it. A close dated later, left by a clock change,
    /// goes too.
    func save(calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: closedOn) ?? closedOn
        let kept = Self.stored(defaults: defaults).filter { calendar.isDate($0.closedOn, inSameDayAs: yesterday) }
        guard let data = try? JSONEncoder().encode(kept + [self]) else { return }
        defaults.set(data, forKey: Self.key)
        NotificationCenter.default.post(name: .eveningCloseDidChange, object: nil)
    }

    /// Delete All Data: the plan names the user's routines, boxes and sleep.
    static func eraseAll(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: BedtimeReminderScheduler.enabledKey)
        NotificationCenter.default.post(name: .eveningCloseDidChange, object: nil)
    }
}

extension Notification.Name {
    /// Posted after an evening close is saved. Today's Now card plans by it.
    static let eveningCloseDidChange = Notification.Name("atlas.eveningCloseDidChange")
}
