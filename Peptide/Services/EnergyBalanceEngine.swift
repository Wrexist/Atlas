import Foundation

/// The week's energy balance against the plan: what was eaten on the last
/// seven complete days against what the body burned, as Atlas's
/// expenditure estimate reads it from the weight trend. Bevel shows a live
/// "+153 kcal surplus" bar; a watch's burned calories are 20–40 % off, so
/// a single day's balance is inside the error. A week's average against
/// the trend-based estimate is a number worth acting on.
enum EnergyBalanceEngine {

    struct Balance: Equatable, Sendable {
        /// Complete days behind the average.
        let days: Int
        /// Average intake minus expenditure, to the nearest 50 kcal: the
        /// estimate isn't finer than that.
        let perDay: Int
        /// The plan's daily offset (deficit negative), when there is a plan.
        let planned: Int?
        /// True when the expenditure comes from the weight trend rather
        /// than the formula.
        let isMeasured: Bool

        var verdict: Verdict {
            guard let planned else { return .noPlan }
            let gap = perDay - planned
            if abs(gap) <= EnergyBalanceEngine.onPlanKcal { return .onPlan }
            return gap > 0 ? .above : .below
        }
    }

    enum Verdict: Equatable, Sendable {
        case noPlan, onPlan, above, below
    }

    static let windowDays = 7
    static let minimumDays = 4
    static let onPlanKcal = 150
    static let rounding = 50

    static func week(
        intake: [DailyConsumption],
        expenditure: AdaptiveTDEEEngine.Estimate?,
        plannedOffset: Double?,
        uncountedDays: Set<String>,
        now: Date,
        calendar: Calendar
    ) -> Balance? {
        guard let expenditure else { return nil }
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -windowDays, to: today) else { return nil }
        let days = intake.filter { day in
            let date = calendar.startOfDay(for: day.date)
            return date >= start && date < today
                && day.caloriesKcal >= AdaptiveTDEEEngine.minLoggedDayKcal
                && !uncountedDays.contains(DayKey.compact(date, calendar: calendar))
        }
        guard days.count >= minimumDays else { return nil }
        let average = Double(days.map(\.caloriesKcal).reduce(0, +)) / Double(days.count)
        return Balance(
            days: days.count,
            perDay: rounded(average - Double(expenditure.kcal)),
            planned: plannedOffset.map(rounded),
            isMeasured: expenditure.source == .adaptive
        )
    }

    static func rounded(_ kcal: Double) -> Int {
        Int((kcal / Double(rounding)).rounded()) * rounding
    }
}
