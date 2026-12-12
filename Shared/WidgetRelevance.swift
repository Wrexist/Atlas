import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// The times today's plan puts a meal and the workout at, so the widgets
/// can tell the Smart Stack when they matter without the app running.
/// Written by the app from the same input the Now line is planned from,
/// so the stack rotates on the times Today shows: the reminder clock,
/// moved around work shifts.
struct WidgetDayPlan: Codable, Equatable, Sendable {
    struct Meal: Codable, Equatable, Sendable {
        /// Planned minute of the day.
        let minute: Int
        let logged: Bool
        /// Inside today's running fast: skipped today, kept for tomorrow.
        var fasted = false
    }

    /// Start of the day the plan was made for.
    let day: Date
    /// The meals the user counts, in time order. One inside a running
    /// fast is marked `fasted`: the stack doesn't nudge someone fasting
    /// to eat today, and still opens that meal's window tomorrow.
    let meals: [Meal]
    /// Planned workout start as a minute of `day`; nil on a rest day or
    /// once today's workout is done.
    let workoutMinute: Int?
}

/// When a widget belongs at the top of the Smart Stack: the Now line
/// while its action is due, Training in the hour before the planned
/// workout and during one, Nutrition around each meal not yet logged,
/// and last night's sleep and recovery in the morning. Pure so every
/// window is pinned by a test; the widgets only attach the result.
///
/// One scale for every widget: `score` when relevant, zero otherwise,
/// which tells WidgetKit not to rotate the widget up at all. WidgetKit
/// weighs scores against the provider's own entries, so a single level
/// is all a yes-or-no window needs.
enum WidgetRelevanceEngine {
    struct Relevance: Equatable, Sendable {
        let score: Float
        /// Seconds from the entry's date that the score holds.
        let duration: TimeInterval

        static let none = Relevance(score: 0, duration: 0)
    }

    static let score: Float = 1

    /// How long a Now action that just came due keeps the widget up. An
    /// action can stay due all morning; past this it waits to be looked at.
    static let nowDueMinutes = 45
    /// The Now line's own heads-up before a workout
    /// (`NowActionEngine.workoutLeadMinutes`), and how long past the
    /// planned start a workout not yet begun still counts.
    static let workoutLeadMinutes = 60
    static let workoutTrailMinutes = 30
    /// How long a running workout keeps Training up per entry. The
    /// timeline reloads well inside this while a workout runs.
    static let activeWorkoutMinutes = 120
    /// The Now line's meal heads-up (`NowActionEngine.leadMinutes`) and
    /// its grace after the planned time (`windowGraceMinutes`).
    static let mealLeadMinutes = 30
    static let mealTrailMinutes = 60
    /// How long after waking last night's sleep and recovery stay up.
    static let morningMinutes = 180

    // MARK: - Now

    /// Relevant from the moment the item takes over, for
    /// `nowDueMinutes`; never for an item shown ahead of time or the
    /// day's "Nothing left" one.
    static func now(isDue: Bool, isDone: Bool, startsAt: Date, at date: Date) -> Relevance {
        guard isDue, !isDone else { return .none }
        return remaining(until: startsAt.addingTimeInterval(minutes(nowDueMinutes)), from: date)
    }

    // MARK: - Training

    /// A running workout, or the window around today's planned one.
    static func training(_ plan: WidgetDayPlan?, workoutActive: Bool, at date: Date, calendar: Calendar = .current) -> Relevance {
        if workoutActive { return Relevance(score: score, duration: minutes(activeWorkoutMinutes)) }
        return relevance(in: trainingWindows(plan, calendar: calendar), at: date)
    }

    /// Where Training's windows open after `date`, for timeline entries.
    static func trainingStarts(_ plan: WidgetDayPlan?, after date: Date, calendar: Calendar = .current) -> [Date] {
        starts(of: trainingWindows(plan, calendar: calendar), after: date)
    }

    // MARK: - Nutrition

    /// Around each meal still to log. On a later day than the plan's,
    /// nothing is logged yet and the same meal times hold: they are the
    /// user's usual ones.
    static func nutrition(_ plan: WidgetDayPlan?, at date: Date, calendar: Calendar = .current) -> Relevance {
        relevance(in: mealWindows(plan, around: date, calendar: calendar), at: date)
    }

    /// Where Nutrition's windows open in the day after `date`.
    static func nutritionStarts(_ plan: WidgetDayPlan?, after date: Date, calendar: Calendar = .current) -> [Date] {
        starts(of: mealWindows(plan, around: date, calendar: calendar), after: date)
    }

    // MARK: - Morning

    /// Last night's sleep and this morning's recovery, from waking.
    static func morning(sleepEnd: Date?, at date: Date) -> Relevance {
        guard let sleepEnd, sleepEnd <= date else { return .none }
        return remaining(until: sleepEnd.addingTimeInterval(minutes(morningMinutes)), from: date)
    }

    // MARK: - Windows

    private static func trainingWindows(_ plan: WidgetDayPlan?, calendar: Calendar) -> [Range<Date>] {
        guard let plan, let minute = plan.workoutMinute,
              let start = time(minute, on: plan.day, calendar: calendar)
        else { return [] }
        return [window(around: start, lead: workoutLeadMinutes, trail: workoutTrailMinutes)]
    }

    /// The meal windows of `date`'s day and the next, so a timeline
    /// built in the evening already holds tomorrow's breakfast.
    private static func mealWindows(_ plan: WidgetDayPlan?, around date: Date, calendar: Calendar) -> [Range<Date>] {
        guard let plan else { return [] }
        let today = calendar.startOfDay(for: date)
        let days = [today, calendar.date(byAdding: .day, value: 1, to: today)].compactMap { $0 }
        return days.flatMap { day -> [Range<Date>] in
            let isPlanDay = calendar.isDate(day, inSameDayAs: plan.day)
            return plan.meals
                .filter { !(isPlanDay && ($0.logged || $0.fasted)) }
                .compactMap { meal in
                    time(meal.minute, on: day, calendar: calendar)
                        .map { window(around: $0, lead: mealLeadMinutes, trail: mealTrailMinutes) }
                }
        }
    }

    private static func relevance(in windows: [Range<Date>], at date: Date) -> Relevance {
        guard let end = windows.filter({ $0.contains(date) }).map(\.upperBound).max() else { return .none }
        return remaining(until: end, from: date)
    }

    private static func starts(of windows: [Range<Date>], after date: Date) -> [Date] {
        let horizon = date.addingTimeInterval(24 * 3600)
        return Set(windows.map(\.lowerBound).filter { $0 > date && $0 < horizon }).sorted()
    }

    private static func remaining(until end: Date, from date: Date) -> Relevance {
        let left = end.timeIntervalSince(date)
        return left > 0 ? Relevance(score: score, duration: left) : .none
    }

    private static func window(around time: Date, lead: Int, trail: Int) -> Range<Date> {
        time.addingTimeInterval(-minutes(lead))..<time.addingTimeInterval(minutes(trail))
    }

    /// The wall-clock time `minute` names on `day`, as the reminder
    /// clock reads it, so a daylight-saving day keeps 12:30 at 12:30.
    private static func time(_ minute: Int, on day: Date, calendar: Calendar) -> Date? {
        guard (0..<24 * 60).contains(minute) else { return nil }
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
    }

    private static func minutes(_ count: Int) -> TimeInterval { TimeInterval(count * 60) }
}

#if canImport(WidgetKit)
extension WidgetRelevanceEngine.Relevance {
    /// The form a timeline entry carries.
    var timelineRelevance: TimelineEntryRelevance {
        TimelineEntryRelevance(score: score, duration: duration)
    }
}
#endif
