import Foundation

/// "Welcome back" after days away: the whole days before today with
/// nothing logged (no meal, habit, dose, workout, weigh-in, check-in,
/// water, supplement or finished fast),
/// offered on the Now card to count as paused in one tap, so a streak or
/// minimum day doesn't open on a loss. Only when something was logged
/// before them, never during a running pause, and at most the
/// `PauseEngine.maxDays` before today. Pure, so every rule is pinned by a
/// test.
enum WelcomeBackEngine {
    /// Fewer empty days than this is an ordinary gap, not an absence.
    static let minimumMissedDays = 2
    /// How far back logs are read to find the last active day.
    static let lookbackDays = 60
    /// Settings → Reminders switch; on by default. Device-local.
    static let enabledKey = "atlas.welcomeBack.enabled"
    /// When "Not now" last hid the line. Device-local.
    static let dismissedKey = "atlas.welcomeBack.dismissedAt"
    /// "Not now" hides the line this long.
    static let dismissSeconds: TimeInterval = 24 * 3600

    /// The empty days to offer, oldest first: the run of days before today
    /// since the last day with a log, capped at `maxDays` back, less those
    /// a pause already covers. Empty when that leaves fewer than
    /// `minimumMissedDays`, or with no log before the gap. Logging today
    /// doesn't close the offer: the days before still count.
    static func missedDays(
        activeDays: [Date],
        pausedDayKeys: Set<String>,
        pauseRunning: Bool,
        now: Date,
        calendar: Calendar
    ) -> [Date] {
        guard !pauseRunning else { return [] }
        let today = calendar.startOfDay(for: now)
        guard let lastActive = activeDays.map({ calendar.startOfDay(for: $0) }).filter({ $0 < today }).max() else { return [] }
        let gap = (calendar.dateComponents([.day], from: lastActive, to: today).day ?? 0) - 1
        guard gap >= minimumMissedDays else { return [] }
        let missed = (1...min(gap, PauseEngine.maxDays)).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today)
        }
        let open = missed.filter { !pausedDayKeys.contains(DayKey.compact($0, calendar: calendar)) }
        return open.count >= minimumMissedDays ? open : []
    }

    /// Whether "Not now" still hides the line at `now`.
    static func isDismissed(at now: Date, dismissedAt: Date?) -> Bool {
        guard let dismissedAt else { return false }
        return now.timeIntervalSince(dismissedAt) < dismissSeconds && now >= dismissedAt
    }
}
