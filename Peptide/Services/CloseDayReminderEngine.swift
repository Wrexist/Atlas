import Foundation

/// Tonight's "close the day" ring while the day is still open, naming the
/// day's result as Today last showed it. It belongs to the bedtime
/// reminder: the same switch, the same pause and the same scheduler. When
/// tonight's wind-down rings in the evening first or soon after, the close
/// joins that ring instead of ringing on its own. Moved by the daily cap,
/// it rides on a wind-down later that evening, else rings at the moment
/// the cap joined it to, else at its own time: never lost.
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

    /// Nil when today is closed or the ring has passed. `cappedMinute` is
    /// where the cap puts the ring: `minute` itself while the cap is off
    /// or has room. Moved by the cap, the close rides on any wind-down
    /// still ahead this evening, else rings at `cappedMinute` when that
    /// is in the close window, else at its own time, over the cap.
    static func placement(
        now: Date,
        isClosed: Bool,
        bedtimeRing: Date?,
        cappedMinute: Int,
        closeMinute: Int = minute,
        calendar: Calendar
    ) -> Placement? {
        guard !isClosed else { return nil }
        let moved = cappedMinute != closeMinute
        let latestJoin = moved ? 24 * 60 - 1 : closeMinute + joinMinutes
        if let bedtimeRing, joins(bedtimeRing, upTo: latestJoin, now: now, calendar: calendar) { return .bedtime }
        if moved, let fire = closeRing(at: cappedMinute, now: now, calendar: calendar) { return .own(fire) }
        return closeRing(at: closeMinute, now: now, calendar: calendar).map(Placement.own)
    }

    /// Whether tonight's close at `closeMinute` rings as a moment of its
    /// own rather than joining the wind-down at `bedtimeRing`, as
    /// `placement` decides.
    static func ringsAlone(closeMinute: Int, bedtimeRing: Date?, now: Date, calendar: Calendar) -> Bool {
        if case .own = placement(
            now: now, isClosed: false, bedtimeRing: bedtimeRing,
            cappedMinute: closeMinute, closeMinute: closeMinute, calendar: calendar
        ) { return true }
        return false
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
    /// `latestMinute`.
    private static func joins(_ ring: Date, upTo latestMinute: Int, now: Date, calendar: Calendar) -> Bool {
        guard ring > now, calendar.isDate(ring, inSameDayAs: now) else { return false }
        let ringMinute = NowActionEngine.minuteOfDay(ring, calendar: calendar)
        return (WinsEngine.closeFromMinute...max(WinsEngine.closeFromMinute, latestMinute)).contains(ringMinute)
    }

    /// Today at `minute` when that is in the close window and still ahead.
    private static func closeRing(at minute: Int, now: Date, calendar: Calendar) -> Date? {
        guard minute >= WinsEngine.closeFromMinute, minute < 24 * 60,
              let fire = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: now),
              fire > now
        else { return nil }
        return fire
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
