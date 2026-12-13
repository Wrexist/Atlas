import Foundation

/// Tonight's suggested bedtime, moved earlier after a short week. A share
/// of the last seven nights' sleep debt is paid back tonight, in quarter
/// hours, never more than `maxEarlier`, never into work still running
/// tonight, and never later than the bedtime it starts from. Pure, minutes
/// on tonight's clock like `WorkScheduleEngine.bedtime`.
enum SleepDebtBedtimeEngine {
    struct Adjustment: Equatable, Sendable {
        /// The earlier bedtime, on tonight's clock (past 1440 after midnight).
        let bedtime: Int
        let minutesEarlier: Int
        let debt: TimeInterval
    }

    /// Whether the user wants it; on until switched off in Work & sleep.
    static let enabledKey = "atlas.bedtime.paysBackDebt"
    /// Recent nights needed before the debt is trusted: a week with two
    /// unworn nights would otherwise read as rested.
    static let minNights = 5
    /// Debt below this is ordinary night-to-night noise.
    static let minDebt: TimeInterval = 3600
    /// The debt is spread over about this many nights, not paid in one.
    static let paybackNights = 4
    static let step = 15
    /// Further than this and bed lands in the evening's wake-maintenance
    /// zone, the hour or two before the usual sleep onset when falling
    /// asleep is hardest: the extra time is spent lying awake, and the
    /// bedtime's regularity, which matters as much as length, slips.
    static let maxEarlier = 30

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// The shortfall against `targetHours` over the nights that ended in
    /// the last `SleepInsightsEngine.debtWindow` days before `now`. Nil
    /// with fewer than `minNights` of them.
    static func debt(nights: [SleepScoreEngine.Night], targetHours: Double, now: Date, calendar: Calendar) -> TimeInterval? {
        let today = calendar.startOfDay(for: now)
        guard let since = calendar.date(byAdding: .day, value: -SleepInsightsEngine.debtWindow, to: today) else { return nil }
        let recent = nights.filter { $0.end > since && $0.end <= now }.suffix(SleepInsightsEngine.debtWindow)
        guard recent.count >= minNights else { return nil }
        return SleepInsightsEngine.sleepDebt(asleep: recent.map(\.asleep), targetHours: targetHours)
    }

    /// `bedtime` moved earlier for `debt`, or nil when there is no real
    /// debt, it is too small to move a quarter hour, or tonight's work
    /// (`tonight`, today's blocks) leaves no earlier time.
    static func adjusted(bedtime: Int, debt: TimeInterval?, tonight: [WorkScheduleEngine.Block]) -> Adjustment? {
        guard let debt, debt >= minDebt else { return nil }
        let wanted = min(maxEarlier, Int(debt / 60) / paybackNights / step * step)
        guard wanted > 0 else { return nil }
        // At work at the usual bedtime: nothing earlier to offer.
        guard !tonight.contains(where: { $0.start < bedtime && $0.end >= bedtime }) else { return nil }
        let home = tonight.map(\.end).filter { $0 > bedtime - wanted && $0 < bedtime }.max()
        let earliest = home.map { ($0 + step - 1) / step * step } ?? Int.min
        let bed = max(bedtime - wanted, earliest)
        guard bed < bedtime else { return nil }
        return Adjustment(bedtime: bed, minutesEarlier: bedtime - bed, debt: debt)
    }
}
