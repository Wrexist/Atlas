import Foundation

/// Tonight's "close the day" ring while the day is still open, naming the
/// day's result as Today last showed it. It belongs to the bedtime
/// reminder: the same switch, the same pause and the same scheduler. When
/// tonight's wind-down rings in the evening first or soon after, the close
/// joins that ring instead of ringing on its own. Past the daily cap with
/// no evening moment to join, it stays quiet.
enum CloseDayReminderEngine {
    /// Half an hour after the Now card's close is due on an evening off.
    static let minute = NowActionEngine.closeDayMinute + 30

    /// Half an hour after the Now card's close is due tonight: later once
    /// home from a late shift (`NowInputEngine.closeDayMinute`), so it
    /// never rings at work.
    static func minute(after tonight: [WorkScheduleEngine.Block]) -> Int {
        NowInputEngine.closeDayMinute(after: tonight) + 30
    }
    /// A wind-down ringing up to this long after `minute` carries the close.
    static let joinMinutes = 60

    enum Placement: Equatable, Sendable {
        /// Rings on its own at this time.
        case own(Date)
        /// Joins tonight's bedtime ring.
        case bedtime
    }

    /// Nil when today is closed, the ring has passed, or the daily cap
    /// moved it before the evening. `cappedMinute` is where the cap puts
    /// the ring: `minute` itself while the cap is off or has room.
    static func placement(
        now: Date,
        isClosed: Bool,
        bedtimeRing: Date?,
        cappedMinute: Int,
        closeMinute: Int = minute,
        calendar: Calendar
    ) -> Placement? {
        guard !isClosed else { return nil }
        if let bedtimeRing, joins(bedtimeRing, closeMinute: closeMinute, now: now, calendar: calendar) { return .bedtime }
        guard cappedMinute >= WinsEngine.closeFromMinute, cappedMinute < 24 * 60,
              let fire = calendar.date(bySettingHour: cappedMinute / 60, minute: cappedMinute % 60, second: 0, of: now),
              fire > now
        else { return nil }
        return .own(fire)
    }

    /// Whether tonight's close at `closeMinute` rings as a moment of its
    /// own rather than joining the wind-down at `bedtimeRing`, as
    /// `placement` decides.
    static func ringsAlone(closeMinute: Int, bedtimeRing: Date?, now: Date, calendar: Calendar) -> Bool {
        placement(
            now: now, isClosed: false, bedtimeRing: bedtimeRing,
            cappedMinute: closeMinute, closeMinute: closeMinute, calendar: calendar
        ) != .bedtime
    }

    /// "Today so far: 68. Close the day in 30 seconds.", without the number
    /// while Today hasn't scored the day.
    static func body(score: Int?) -> String {
        guard let score else {
            return String(localized: "Close the day in 30 seconds.", comment: "Evening close reminder body when the day has no result yet")
        }
        return String(
            localized: "Today so far: \(score). Close the day in 30 seconds.",
            comment: "Evening close reminder body: the day's result when the reminder was planned, e.g. Today so far: 68. Close the day in 30 seconds."
        )
    }

    /// A wind-down still ahead this evening, from the close's own hour to
    /// `joinMinutes` past tonight's close minute.
    private static func joins(_ ring: Date, closeMinute: Int, now: Date, calendar: Calendar) -> Bool {
        guard ring > now, calendar.isDate(ring, inSameDayAs: now) else { return false }
        let ringMinute = NowActionEngine.minuteOfDay(ring, calendar: calendar)
        return (WinsEngine.closeFromMinute...(closeMinute + joinMinutes)).contains(ringMinute)
    }
}

/// Today's result as Today last showed it, kept on this device so a
/// reminder planned while the app is in the background can name it.
enum LiveDayScore {
    private static let dayKey = "atlas.liveDayScore.day"
    private static let scoreKey = "atlas.liveDayScore.score"

    /// Nil forgets it: the day has no result yet.
    static func save(_ score: Int?, on day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) {
        guard let score else {
            erase(defaults: defaults)
            return
        }
        defaults.set(HealthJournalEntry.dayKey(for: day, calendar: calendar), forKey: dayKey)
        defaults.set(score, forKey: scoreKey)
    }

    /// The result saved for `day`; nil when the one kept is another day's.
    static func score(on day: Date, calendar: Calendar = .current, defaults: UserDefaults = .standard) -> Int? {
        guard defaults.string(forKey: dayKey) == HealthJournalEntry.dayKey(for: day, calendar: calendar) else { return nil }
        return defaults.object(forKey: scoreKey) as? Int
    }

    static func erase(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: dayKey)
        defaults.removeObject(forKey: scoreKey)
    }
}
