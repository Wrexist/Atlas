import Foundation

/// The days the nutrition numbers leave out, one rule for every reader:
/// a day the user marked "something's missing" and a paused day (sick,
/// travel, time off) don't count toward average intake, the adaptive
/// expenditure, the weekly check-in or the coach. Weigh-ins on a paused
/// day and the `weighInSettleDays` after it stay out of the weight trend,
/// while water from salty food, travel or illness settles. The day itself
/// stays in the diary; it just isn't read as a full one. Pure, so every
/// rule is pinned by a test.
enum UncountedDaysEngine {
    /// Days after a pause whose weigh-ins still carry its water.
    static let weighInSettleDays = 3
    /// Below this share of the calorie target, the evening close asks
    /// whether everything was logged.
    static let askBelowTargetShare = 0.6
    /// Settings switch for that question; on by default. Device-local.
    static let asksKey = "atlas.incompleteDay.asks"

    /// Day keys (`DayKey.compact`) whose intake doesn't count.
    static func intakeDayKeys(incomplete: Set<String>, paused: Set<String>) -> Set<String> {
        incomplete.union(paused)
    }

    static func intakeDayKeys(of profile: UserProfile) -> Set<String> {
        intakeDayKeys(incomplete: profile.incompleteDays, paused: profile.routinePause?.dayKeys ?? [])
    }

    /// Day keys whose weigh-ins don't count: each paused day and the
    /// `weighInSettleDays` after it.
    static func weighInDayKeys(paused: Set<String>, calendar: Calendar) -> Set<String> {
        var keys = paused
        for key in paused {
            guard let day = DayKey.date(compact: key, calendar: calendar) else { continue }
            for offset in 1...weighInSettleDays {
                if let after = calendar.date(byAdding: .day, value: offset, to: day) {
                    keys.insert(DayKey.compact(after, calendar: calendar))
                }
            }
        }
        return keys
    }

    static func weighInDayKeys(of profile: UserProfile, calendar: Calendar) -> Set<String> {
        weighInDayKeys(paused: profile.routinePause?.dayKeys ?? [], calendar: calendar)
    }

    /// Whether `date` falls on one of `keys`.
    static func contains(_ keys: Set<String>, _ date: Date, calendar: Calendar) -> Bool {
        !keys.isEmpty && keys.contains(DayKey.compact(date, calendar: calendar))
    }

    /// Whether the evening close asks "Did you log everything today?":
    /// something is logged, but under `askBelowTargetShare` of the
    /// target, and no fast explains the low number.
    static func asksIfComplete(caloriesKcal: Int, targetKcal: Int?, fasting: Bool) -> Bool {
        guard !fasting, caloriesKcal > 0, let targetKcal, targetKcal > 0 else { return false }
        return Double(caloriesKcal) < Double(targetKcal) * askBelowTargetShare
    }
}
