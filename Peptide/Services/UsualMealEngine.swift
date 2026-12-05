import Foundation

/// The meal the user usually has in a slot: the same foods logged as
/// that meal on several days of the last four weeks. On a workday it
/// looks at workdays, on a day off at days off, so a lunch box at work
/// and a cooked lunch at home stay apart. Logging "your usual" copies the
/// newest day that had it. Pure, so the choice is pinned by a test.
enum UsualMealEngine {
    /// The same four weeks the usual times are learned from.
    static let windowDays = WorkLearningEngine.windowDays
    /// Fewest days the same meal must have been logged to be the usual.
    static let minimumDays = 3

    /// The newest day before `day` whose `category` holds the usual
    /// meal, nil when no meal repeats often enough.
    /// - Parameter isWorkday: the kind of day, when work hours are set;
    ///   only days of the same kind as `day` count. Nil counts every day.
    static func usualDay(
        for category: MealCategory,
        on day: Date,
        in history: [MealEntry],
        isWorkday: ((Date) -> Bool)? = nil,
        calendar: Calendar
    ) -> Date? {
        let start = calendar.startOfDay(for: day)
        guard let since = calendar.date(byAdding: .day, value: -windowDays, to: start) else { return nil }
        let kind = isWorkday?(start)
        let byDay = Dictionary(
            grouping: history.filter { $0.category == category && $0.date >= since && $0.date < start },
            by: { calendar.startOfDay(for: $0.date) }
        ).filter { entry in kind.map { isWorkday?(entry.key) == $0 } ?? true }
        let bySignature = Dictionary(
            grouping: byDay.map { (day: $0.key, signature: signature($0.value)) }.filter { !$0.signature.isEmpty },
            by: \.signature
        )
        let best = bySignature.values
            .filter { $0.count >= minimumDays }
            .max { lhs, rhs in
                (lhs.count, newest(lhs)) < (rhs.count, newest(rhs))
            }
        return best.map(newest)
    }

    /// The day "Log my usual" copies `category` from onto `day`: the
    /// newest day with the usual meal, else the day before. Workdays and
    /// days off stay apart while `schedule` is switched on.
    static func sourceDay(
        for category: MealCategory,
        on day: Date,
        in history: [MealEntry],
        schedule: WorkSchedule?,
        calendar: Calendar
    ) -> (day: Date, isUsual: Bool)? {
        let work = schedule.flatMap { $0.isEnabled ? $0 : nil }
        let isWorkday: ((Date) -> Bool)? = work.map { work in { WorkLearningEngine.isWorkday($0, schedule: work, calendar: calendar) } }
        if let usual = usualDay(for: category, on: day, in: history, isWorkday: isWorkday, calendar: calendar) {
            return (usual, true)
        }
        return calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: day)).map { ($0, false) }
    }

    /// The foods of one meal, whatever order or case they were logged in.
    /// Unnamed entries leave no trace, so a meal of only those is empty
    /// and never the usual.
    static func signature(_ entries: [MealEntry]) -> String {
        entries
            .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
            .sorted()
            .joined(separator: "\n")
    }

    private static func newest(_ days: [(day: Date, signature: String)]) -> Date {
        days.map(\.day).max() ?? .distantPast
    }
    /// Fewest afternoons with a snack before it counts as a habit.
    static let snackMinimumDays = 5
    /// Afternoon and evening: a morning snack isn't when the day's
    /// protein is caught up.
    static let snackHours = (14 * 60)..<(21 * 60)

    /// When the user usually has an afternoon snack: the middle of each
    /// day's first one in the last four weeks, to five minutes. Nil until
    /// enough afternoons had one.
    static func usualSnackMinute(before day: Date, in history: [MealEntry], calendar: Calendar) -> Int? {
        let start = calendar.startOfDay(for: day)
        guard let since = calendar.date(byAdding: .day, value: -windowDays, to: start) else { return nil }
        let firsts = Dictionary(
            grouping: history.compactMap { entry -> (day: Date, minute: Int)? in
                guard entry.category == .snack, entry.date >= since, entry.date < start else { return nil }
                let minute = NowActionEngine.minuteOfDay(entry.date, calendar: calendar)
                return snackHours.contains(minute) ? (calendar.startOfDay(for: entry.date), minute) : nil
            },
            by: \.day
        ).values.compactMap { $0.map(\.minute).min() }
        guard firsts.count >= snackMinimumDays, let middle = WorkLearningEngine.median(firsts) else { return nil }
        return Int((Double(middle) / 5).rounded()) * 5
    }
}
