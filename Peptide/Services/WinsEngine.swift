import Foundation

/// Today's wins: what the user did today, read from facts the app already
/// derives, plus the wins they added themselves. Behaviour only — a win is
/// something done (a workout, a meal logged, bed on time), never a reading
/// like a sleep score or stress, which the user can't simply do.
///
/// Small wins noticed and written down keep a day's progress in view;
/// the occasional "one good thing" prompt rotates to two evenings a week,
/// since gratitude asked daily wears off faster than asked weekly.
enum WinsEngine {
    enum Kind: Hashable, Sendable {
        case workout
        case personalRecord
        case protein
        case calories
        case water
        case steps
        case bedtime
        case firstMeal
        case weeklyPlan
        case habit(UUID)
        case added(UUID)
    }

    struct Win: Identifiable, Equatable, Sendable {
        let kind: Kind
        let title: String
        let systemImage: String

        var id: Kind { kind }
    }

    /// Today's facts. Every flag is false and every list empty until the
    /// thing happens, so a fresh day has no wins and nothing reads as owed.
    struct Context: Equatable, Sendable {
        struct DoneHabit: Equatable, Sendable {
            let id: UUID
            let name: String
            let systemImage: String
        }

        var workoutDone = false
        var personalRecordSet = false
        var proteinTargetHit = false
        var caloriesInRange = false
        var waterTargetHit = false
        var stepsTargetHit = false
        /// Last night in bed by the bedtime picked at the close. False
        /// when no bedtime was planned or Health has no sleep start.
        var inBedByPlan = false
        var firstMealLogged = false
        /// True on the day the week's plan from the check-in was reached.
        var weeklyPlanMet = false
        var habitsDone: [DoneHabit] = []
        /// True on a planned training day not yet trained, so the empty
        /// day suggests the workout instead of a walk.
        var workoutPlanned = false
    }

    enum Suggestion: Equatable, Sendable {
        case walk
        case workout

        var line: String {
            switch self {
            case .walk:
                String(localized: "The day is open. One small win: a 10-minute walk.")
            case .workout:
                String(localized: "The day is open. One small win: today's workout.")
            }
        }
    }

    enum PromptKind: Equatable, Sendable {
        case oneGoodThing
    }

    /// Wins shown before "and N more".
    static let visibleLimit = 5
    /// The count shows from here: one or two wins read better as a list
    /// than as a number.
    static let countThreshold = 3
    /// Calories count as on target within this share of the target.
    static let calorieTolerance = 0.1
    /// In bed within this many minutes of the planned bedtime still counts.
    static let bedtimeGrace: TimeInterval = 15 * 60

    /// Added wins first, newest last, so the one just added shows at
    /// once; then the day's own wins in a fixed order, the habits last.
    static func wins(_ context: Context, added: [WinsDay.AddedWin] = []) -> [Win] {
        let own: [Win] = added.map { Win(kind: .added($0.id), title: $0.text, systemImage: "star.fill") }
        return own + automatic(context)
    }

    private static func automatic(_ context: Context) -> [Win] {
        var wins: [Win] = []
        func add(_ isWon: Bool, _ kind: Kind, _ title: String, _ systemImage: String) {
            if isWon { wins.append(Win(kind: kind, title: title, systemImage: systemImage)) }
        }
        add(context.workoutDone, .workout, String(localized: "Finished a workout"), "dumbbell.fill")
        add(context.personalRecordSet, .personalRecord, String(localized: "Set a personal record"), "trophy.fill")
        add(context.proteinTargetHit, .protein, String(localized: "Reached your protein target"), "fork.knife")
        add(context.caloriesInRange, .calories, String(localized: "Kept calories on target"), "flame.fill")
        add(context.waterTargetHit, .water, String(localized: "Reached your water goal"), "drop.fill")
        add(context.stepsTargetHit, .steps, String(localized: "Reached your step goal"), "figure.walk")
        add(context.inBedByPlan, .bedtime, String(localized: "Went to bed as planned"), "bed.double.fill")
        add(context.firstMealLogged, .firstMeal, String(localized: "Logged your first meal"), "square.and.pencil")
        add(context.weeklyPlanMet, .weeklyPlan, String(localized: "Reached this week's plan"), "flag.checkered")
        for habit in context.habitsDone {
            add(true, .habit(habit.id), habit.name, habit.systemImage)
        }
        return wins
    }

    /// "Close the day" joins the card from 19:00.
    static let closeFromMinute = 19 * 60

    static func offersClose(minuteOfDay: Int) -> Bool {
        minuteOfDay >= closeFromMinute
    }

    /// One-tap wins for "Add a win", each a thing done.
    static var addSuggestions: [String] {
        [
            String(localized: "Took a walk"),
            String(localized: "Stretched"),
            String(localized: "Cooked at home"),
            String(localized: "Got outside"),
        ]
    }

    /// The count only once it says something. The week's plan is left
    /// out: on a workout day it is the same session counted twice.
    static func showsCount(_ wins: [Win]) -> Bool {
        wins.filter { $0.kind != .weeklyPlan }.count >= countThreshold
    }

    /// The empty day's one small next step, from the day's plan.
    static func suggestion(_ context: Context) -> Suggestion {
        context.workoutPlanned && !context.workoutDone ? .workout : .walk
    }

    /// "One good thing" on Wednesday and Sunday evenings; nil otherwise.
    static func promptKind(for date: Date, calendar: Calendar) -> PromptKind? {
        // Gregorian weekday numbers: 1 is Sunday, 4 is Wednesday.
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 || weekday == 4 ? .oneGoodThing : nil
    }

    /// Chips for "One good thing today", from today's wins. Titles are
    /// unique, since an added win can repeat another's words.
    static func goodThingSuggestions(_ wins: [Win], limit: Int = 3) -> [String] {
        var seen = Set<String>()
        return Array(wins.map(\.title).filter { seen.insert($0).inserted }.prefix(limit))
    }

    // MARK: - Facts

    static func caloriesInRange(eaten: Int, target: Int?) -> Bool {
        guard let target, target > 0, eaten > 0 else { return false }
        return abs(Double(eaten - target)) <= Double(target) * calorieTolerance
    }

    static func proteinTargetHit(eatenG: Int, targetG: Int?) -> Bool {
        guard let targetG, targetG > 0 else { return false }
        return eatenG >= targetG
    }

    /// `plannedBedtime` is the close's minute after `closedOn`'s midnight
    /// (past 1440 is after midnight); `sleepStart` the night's first sleep.
    /// Read as wall-clock time, so a daylight-saving day's plan holds.
    static func inBedByPlan(closedOn: Date?, plannedBedtime: Int?, sleepStart: Date?, calendar: Calendar) -> Bool {
        guard let closedOn, let plannedBedtime, let sleepStart,
              let planned = plannedBedtimeDate(closedOn: closedOn, minute: plannedBedtime, calendar: calendar)
        else { return false }
        return sleepStart <= planned.addingTimeInterval(bedtimeGrace) && isSameNight(sleepStart, planned: planned)
    }

    /// The close's bedtime as an instant: `minute` after `closedOn`'s
    /// midnight, set as wall-clock time.
    static func plannedBedtimeDate(closedOn: Date, minute: Int, calendar: Calendar) -> Date? {
        let minutesPerDay = 24 * 60
        let wall = minute % minutesPerDay
        guard let night = calendar.date(byAdding: .day, value: minute / minutesPerDay, to: calendar.startOfDay(for: closedOn)) else { return nil }
        return calendar.date(bySettingHour: wall / 60, minute: wall % 60, second: 0, of: night)
    }

    /// A sleep start long before the plan is another night's.
    static func isSameNight(_ sleepStart: Date, planned: Date) -> Bool {
        sleepStart >= planned.addingTimeInterval(-6 * 3600)
    }

    /// True when any of the records was set on `day`.
    static func personalRecordSet(_ records: [PersonalRecord], on day: Date, calendar: Calendar) -> Bool {
        records.contains { record in
            [record.bestEstimatedOneRepMaxAt, record.bestAbsoluteWeightAt, record.bestSessionVolumeAt, record.bestRepsBodyweightAt]
                .contains { date in date.map { calendar.isDate($0, inSameDayAs: day) } ?? false }
        }
    }
}
