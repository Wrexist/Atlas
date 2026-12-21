import Foundation

/// Today's Now row: the one thing to do next, picked from the clock and
/// what is still open, plus the two after it. It only reads what Today
/// already knows (the checklist, reminder times, routines, prep boxes,
/// doses), so nothing new has to be set up. Pure so every time of day is
/// pinned by a test.
enum NowActionEngine {
    enum Kind: Equatable, Sendable {
        case resumeWorkout
        /// The line written in last night's close ("Empty your head"),
        /// first thing in the morning until ticked off.
        case carryOver(String)
        /// Lunch is still open at 14:00. Stimulant medication blunts
        /// appetite, and this is where the day's protein usually goes.
        case eatNow(box: String?)
        /// Half an hour before leaving for a long shift: pack the prep
        /// box, or eat first when there's none.
        case beforeLeaving(box: String?, leaveMinute: Int)
        /// True while breakfast is still open, so "Before breakfast" holds.
        case weighIn(beforeBreakfast: Bool)
        case checkIn
        /// `useFirst` names a fridge item going off soon, offered when
        /// there's no prep box to eat instead.
        case meal(MealCategory, box: String?, beforeDose: Bool, useFirst: String? = nil)
        case dose(name: String, entryID: UUID)
        /// Nil plans a workout instead. `lighter` makes it a short, easy
        /// one built in the session builder, and says why.
        case workout(Routine?, lighter: LighterDayEngine.Reason? = nil)
        /// A training day with no routine to start: the muscle to train or
        /// easy cardio, from `DayPlanEngine`. A tap shows why.
        case dayPlan(DayPlanEngine.Plan)
        /// `perMeal` splits what is left over two or more meals still
        /// open today, so the gram count turns into a portion.
        /// `afterWorkout` brings it forward after today's workout; the
        /// copy says a meal fits, never that a window is closing.
        case protein(grams: Int, perMeal: Int? = nil, afterWorkout: Bool = false)
        case water
        /// The evening's 30-second close: tomorrow's workout, box and bedtime.
        case closeDay
        /// Tonight's bedtime from the close; the minute is past midnight's
        /// 1440 when it's after midnight.
        case bedtime(minute: Int)
        /// Next week is the training period's planned deload, the program
        /// week given. Shown on this week's last training day, so the
        /// lighter week doesn't first appear mid-workout on Monday.
        case deloadAhead(week: Int)
        /// The training period's milestone review ("Day 28: see how it
        /// went"), the program day given. Due from the morning.
        case milestone(day: Int)
        /// Supplements of the moment now, not taken yet. `minute` names
        /// the moment, so a Done for the morning ones doesn't also count
        /// for the evening's.
        case supplements(ids: [UUID], names: [String], minute: Int)
        /// A habit whose time is now and isn't done today. A countable one
        /// needs a number, so it opens Habits rather than ticking off.
        case habit(id: UUID, name: String, isCountable: Bool)
        /// Time is free and a personal goal needs it: one sitting of
        /// `minutes`, offered only inside a gap that holds it.
        case goal(id: UUID, name: String, minutes: Int)
        /// The body has sat in High stress for half an hour: a minute of
        /// slow breathing, there and then.
        case breathe

        /// Breaks ties between actions at the same minute.
        fileprivate var rank: Int {
            switch self {
            case .resumeWorkout: 0
            // Never beside "Eat something now": one ends at noon, the
            // other starts at 14:00.
            case .carryOver:     1
            case .eatNow:        1
            case .beforeLeaving, .breathe: 2
            case .weighIn:       3
            case .checkIn:       4
            case .meal:          5
            case .dose:          6
            case .workout, .dayPlan: 7
            case .protein:       8
            case .water:         9
            case .closeDay:      10
            case .bedtime:       11
            case .deloadAhead:   12
            case .milestone:     13
            case .supplements:   14
            case .habit:         15
            case .goal:          16
            }
        }

        /// Habits, supplements and the milestone review wait behind every
        /// other due action, so they never push a meal, a dose or the
        /// protein left off the row.
        fileprivate var waitsBehindDue: Bool {
            switch self {
            case .supplements, .habit, .milestone, .goal: true
            default: false
            }
        }

        /// A habit or the supplements: one at most in the row, so a
        /// handful due at once never pushes the next meal off it.
        fileprivate var isRoutine: Bool {
            switch self {
            case .supplements, .habit, .goal: true
            default: false
            }
        }
    }

    struct Action: Equatable, Sendable {
        let kind: Kind
        /// True when it's for now. A later action shows `minute` as its time.
        let isDue: Bool
        /// Minute of the day it's planned for; nil for the ones with no
        /// set time (protein, water), which show no time.
        let minute: Int?
    }

    struct Routine: Equatable, Sendable {
        let id: UUID
        let name: String
        /// Picked in last night's close rather than by the rotation.
        var isPlanned = false
    }

    struct Morning: Equatable, Sendable {
        let weighIn: Int
        let breakfast: Int
    }

    struct Dose: Equatable, Sendable {
        let name: String
        let entryID: UUID
        let minute: Int
    }

    /// A supplement with a time today, not taken yet.
    struct OpenSupplement: Equatable, Sendable {
        let id: UUID
        let name: String
        let minute: Int
    }

    /// A habit due today with a time, not done yet.
    struct OpenHabit: Equatable, Sendable {
        let id: UUID
        let name: String
        let minute: Int
        let isCountable: Bool
    }

    /// A personal goal that needs time today, most needing first.
    struct OpenGoal: Equatable, Sendable {
        let id: UUID
        let name: String
        /// The sitting the goal asks for, in minutes.
        let minutes: Int
        /// The part of the day the goal is for ("Evening"); any time by default.
        var span: Range<Int> = 0..<24 * 60
    }

    /// Everything but the clock, so Today can build it once per store
    /// change and re-pick every minute.
    struct Input: Equatable, Sendable {
        var checkedIn = false
        var weighedIn = false
        var loggedMeals: Set<MealCategory> = []
        /// The meals the user counts (Today's checklist goals). A meal
        /// they skip on purpose is never asked for.
        var countedMeals: [MealCategory] = TodayChecklistEngine.countableMeals
        /// Planned minute of each main meal, from the meal reminder times.
        var mealMinutes: [MealCategory: Int] = [:]
        var weighInMinute = 7 * 60 + 30
        /// The reminder clock's weigh-in and breakfast when a late wake
        /// moved today's; tomorrow starts from these again.
        var clockMorning: Morning?
        var isTrainingDay = false
        var trainedToday = false
        var workoutActive = false
        /// Planned start, from the workout reminder time.
        var workoutMinute = 17 * 60
        /// The routine next in the rotation; nil plans a workout instead.
        var nextRoutine: Routine?
        /// Why today's workout should be short and light; nil for a usual day.
        var lighterDay: LighterDayEngine.Reason?
        /// What to train when there's no routine; nil leaves "Plan today's
        /// workout".
        var dayPlan: DayPlanEngine.Plan?
        /// The minutes today the open fast runs toward its target; meals
        /// inside them and the protein row wait. Nil without a fast.
        var fastWindow: Range<Int>?
        /// Nil without a protein target.
        var proteinRemainingG: Int?
        /// Minute today the latest finished workout ended; nil before one.
        var workoutEndedMinute: Int?
        /// When the protein row comes due: the usual afternoon snack, else
        /// the evening.
        var proteinMinute = NowActionEngine.proteinDueMinute
        var waterDone = false
        /// Today's doses not yet taken.
        var openDoses: [Dose] = []
        /// The prep box to eat next, if one is in the fridge.
        var box: String?
        /// A fridge item going off today or soon, by name.
        var useFirst: String?
        /// When the user leaves for today's long shift; nil on a shorter
        /// one or a day off.
        var longShiftLeaveMinute: Int?
        /// The box already went in the bag today.
        var boxPacked = false
        /// Tonight's evening close isn't done yet.
        var needsClose = false
        /// When the close is due: `closeDayMinute`, or later once home
        /// from tonight's shift (see `NowInputEngine.closeDayMinute`).
        var closeFromMinute = NowActionEngine.closeDayMinute
        /// Tonight's bedtime from the close, unless already tapped away.
        var bedtimeMinute: Int?
        /// Next week's planned deload week, set only on this week's last
        /// training day.
        var deloadAheadWeek: Int?
        /// The milestone review open today, by program day; nil on other
        /// days, once done, or once put off today.
        var milestoneDay: Int?
        /// Empty with "Habits and supplements in Now" off.
        var openSupplements: [OpenSupplement] = []
        var openHabits: [OpenHabit] = []
        /// Goals still open today and the gaps of the day nothing else
        /// claims (work, the planned workout), both read once; the clock
        /// picks the gap.
        var openGoals: [OpenGoal] = []
        var goalWindows: [Range<Int>] = []
        /// A pause covers today: a weigh-in then never counts, so it
        /// isn't asked for.
        var isPaused = false
        /// Last night's "Empty your head" line for this morning; nil
        /// without one, once ticked off, or with the switch off.
        var carryOver: String?
        /// Minute of the newest still reading when the body has been in
        /// High stress for `StressEngine.sustainedHighMinutes`; nil otherwise.
        var stressHighAt: Int?
    }

    /// Lead time before a planned minute at which an action counts as due.
    static let leadMinutes = 30
    static let workoutLeadMinutes = 60
    /// Lunch still unlogged at this minute becomes "Eat something now".
    static let eatNowMinute = 14 * 60
    /// The evening protein reminder is due from here, without a usual
    /// snack time.
    static let proteinDueMinute = 20 * 60
    /// Protein left below this isn't worth a row.
    static let proteinMinimumG = 15
    /// How long the protein row leads after a workout: about the gap to
    /// the next meal. Not a timing claim; the day's total and its spread
    /// over meals matter more, so the row then falls back to its usual time.
    static let afterWorkoutMinutes = 3 * 60
    static let maxActions = 3
    /// The breathing row stays this long after the High reading behind it.
    static let breatheWindowMinutes = 30
    /// Last night's line shows from here, or from an earlier morning's
    /// weigh-in, until noon.
    static let carryOverStartMinute = 6 * 60
    /// The evening close is due from here, and shows as next an hour before.
    static let closeDayMinute = 21 * 60
    /// A dose still open this long after its time stops leading the row
    /// and waits at the end: it may have been skipped on purpose, and it
    /// can still be logged from there.
    static let doseWindowMinutes = 3 * 60

    /// Each meal's window closes when the next one opens, the same hours
    /// `MealCategory.auto(for:)` files a meal under.
    private static let mealWindowEnd: [MealCategory: Int] = [
        .breakfast: 11 * 60, .lunch: 16 * 60, .dinner: 23 * 60,
    ]
    /// A reminder set late still gets this long after its time before
    /// its window closes, so it can't fall outside its own window.
    private static let windowGraceMinutes = 60
    private static let morningEnd = 12 * 60
    private static let weighInEnd = 11 * 60
    private static let workoutEnd = 22 * 60
    private static let afternoonStart = 12 * 60
    private static let dayMinutes = 24 * 60
    /// The bedtime row shows as next this long before bed.
    private static let bedtimeShowMinutes = 90
    /// A habit or supplement is due from `leadMinutes` before its time
    /// until this long after; past it, it waits in its own section.
    static let routineWindowMinutes = 45

    /// Up to three actions, the first one being "now". Empty when the
    /// day has nothing left.
    static func actions(_ input: Input, minute now: Int) -> [Action] {
        var candidates: [(action: Action, sortMinute: Int)] = []
        func add(_ kind: Kind, planned: Int?, dueFrom: Int, sortMinute: Int? = nil) {
            let due = now >= dueFrom
            let action = Action(kind: kind, isDue: due, minute: planned)
            candidates.append((action, sortMinute ?? planned ?? Int.max))
        }

        if input.workoutActive {
            add(.resumeWorkout, planned: nil, dueFrom: 0, sortMinute: -1)
        } else if let high = input.stressHighAt, now >= high, now < high + breatheWindowMinutes {
            add(.breathe, planned: nil, dueFrom: 0, sortMinute: now)
        }

        // The morning's first decision, already made last night.
        if let note = input.carryOver,
           now >= min(carryOverStartMinute, input.weighInMinute - leadMinutes), now < morningEnd {
            add(.carryOver(note), planned: nil, dueFrom: 0, sortMinute: -1)
        }

        // A morning dose wants food first, so breakfast moves up to it.
        let morningDose = input.openDoses
            .filter { $0.minute < weighInEnd }
            .map(\.minute)
            .min()
        let breakfastMinute = min(
            input.mealMinutes[.breakfast] ?? 8 * 60 + 30,
            morningDose ?? .max
        )
        // A fast the user is running isn't broken by a nudge to eat: a
        // meal planned inside it waits until it reaches its target, and
        // one already past its time waits while the fast runs.
        func fastHolds(_ minute: Int) -> Bool {
            guard let fast = input.fastWindow, now < fast.upperBound else { return false }
            return fast.contains(minute) || (fast.contains(now) && minute <= now)
        }
        let breakfastOpen = input.countedMeals.contains(.breakfast)
            && !input.loggedMeals.contains(.breakfast)
            && now < windowEnd(.breakfast, planned: breakfastMinute)
            && !fastHolds(breakfastMinute)

        if !input.weighedIn, !input.isPaused, now < max(weighInEnd, input.weighInMinute + windowGraceMinutes) {
            let planned = min(input.weighInMinute, breakfastOpen ? breakfastMinute : .max)
            add(.weighIn(beforeBreakfast: breakfastOpen), planned: planned, dueFrom: planned - leadMinutes)
        }
        if !input.checkedIn {
            let planned = input.weighInMinute
            // Due through the morning, or an hour past a late wake's
            // check-in; after that it waits at the end.
            if now < max(morningEnd, planned + windowGraceMinutes) {
                add(.checkIn, planned: planned, dueFrom: planned - leadMinutes)
            } else {
                add(.checkIn, planned: nil, dueFrom: .max)
            }
        }

        let meals = TodayChecklistEngine.countableMeals.filter(input.countedMeals.contains)
        var mealsLeft = 0
        // The earliest meal due now: protein after a workout waits behind it.
        var dueMealMinute: Int?
        for meal in meals where !input.loggedMeals.contains(meal) {
            let planned = meal == .breakfast
                ? breakfastMinute
                : input.mealMinutes[meal] ?? defaultMealMinute(meal)
            guard now < windowEnd(meal, planned: planned) else { continue }
            if fastHolds(planned) { continue }
            mealsLeft += 1
            if meal == .lunch, now >= max(eatNowMinute, planned + windowGraceMinutes) {
                add(.eatNow(box: input.box), planned: nil, dueFrom: 0, sortMinute: -1)
                continue
            }
            let beforeDose = meal == .breakfast && morningDose != nil
            let box = meal == .breakfast ? nil : input.box
            let useFirst = meal == .breakfast || box != nil ? nil : input.useFirst
            if now >= planned - leadMinutes { dueMealMinute = min(dueMealMinute ?? planned, planned) }
            add(
                .meal(meal, box: box, beforeDose: beforeDose, useFirst: useFirst),
                planned: planned, dueFrom: planned - leadMinutes
            )
        }

        // The meal at work comes from home: the box goes in the bag, or
        // without one the user eats the meal of the leaving hour first.
        // Gone once packed, or once that meal is logged.
        if let leave = input.longShiftLeaveMinute, now < leave {
            let meal = mealAt(leave)
            let open = input.countedMeals.contains(meal) && !input.loggedMeals.contains(meal)
            if input.box != nil ? !input.boxPacked : open && !fastHolds(leave) {
                let planned = leave - leadMinutes
                add(.beforeLeaving(box: input.box, leaveMinute: leave), planned: planned, dueFrom: planned)
            }
        }

        for dose in input.openDoses {
            let kind = Kind.dose(name: dose.name, entryID: dose.entryID)
            if now < dose.minute + doseWindowMinutes {
                add(kind, planned: dose.minute, dueFrom: dose.minute - leadMinutes)
            } else {
                add(kind, planned: nil, dueFrom: .max)
            }
        }

        if input.isTrainingDay, !input.trainedToday, !input.workoutActive, now < workoutEnd {
            // A lighter day builds a short session rather than the
            // rotation's full one.
            let kind: Kind = if let lighter = input.lighterDay {
                .workout(nil, lighter: lighter)
            } else if input.nextRoutine == nil, let plan = input.dayPlan {
                .dayPlan(plan)
            } else {
                .workout(input.nextRoutine)
            }
            add(
                kind,
                planned: input.workoutMinute,
                dueFrom: input.workoutMinute - workoutLeadMinutes
            )
        }

        // A heads-up, never due: it waits behind the workout, trained or not.
        if let week = input.deloadAheadWeek {
            add(.deloadAhead(week: week), planned: nil, dueFrom: .max, sortMinute: input.workoutMinute)
        }

        // A minute's look back, due once the morning starts. It waits
        // behind everything else that is due, so it never holds the row
        // over a meal, a dose or the workout.
        if let day = input.milestoneDay, now >= input.weighInMinute {
            add(.milestone(day: day), planned: nil, dueFrom: input.weighInMinute, sortMinute: .max)
        }

        if let moment = dueSupplements(input.openSupplements, now: now) {
            add(moment.kind, planned: nil, dueFrom: 0, sortMinute: moment.minute)
        }
        for habit in input.openHabits where isInRoutineWindow(habit.minute, now: now) {
            add(.habit(id: habit.id, name: habit.name, isCountable: habit.isCountable), planned: nil, dueFrom: 0, sortMinute: habit.minute)
        }

        if let goal = goalForNow(input, now: now) {
            add(.goal(id: goal.id, name: goal.name, minutes: goal.minutes), planned: nil, dueFrom: 0, sortMinute: .max)
        }

        if let grams = proteinLeft(input.proteinRemainingG), input.fastWindow?.contains(now) != true {
            let perMeal = mealsLeft >= 2 ? Int((Double(grams) / Double(mealsLeft)).rounded()) : nil
            if let ended = input.workoutEndedMinute, now >= ended, now < ended + afterWorkoutMinutes {
                add(
                    .protein(grams: grams, perMeal: perMeal, afterWorkout: true),
                    planned: nil, dueFrom: ended, sortMinute: max(ended, dueMealMinute ?? ended)
                )
            } else if now >= afternoonStart {
                add(.protein(grams: grams, perMeal: perMeal), planned: nil, dueFrom: input.proteinMinute, sortMinute: input.proteinMinute)
            }
        }

        if !input.waterDone, now >= afternoonStart {
            add(.water, planned: nil, dueFrom: .max)
        }

        // Moved past 21:00 by a late shift, it isn't shown before then:
        // the hour ahead is still at work.
        let closeFrom = input.closeFromMinute
        if input.needsClose, now >= (closeFrom > closeDayMinute ? closeFrom : closeFrom - workoutLeadMinutes) {
            add(.closeDay, planned: closeFrom, dueFrom: closeFrom)
        }

        if let bed = input.bedtimeMinute, now >= bed - bedtimeShowMinutes, now < bed + leadMinutes {
            // A bedtime after midnight still comes due before the day ends.
            add(
                .bedtime(minute: bed),
                planned: bed < dayMinutes ? bed : nil,
                dueFrom: min(bed, dayMinutes) - leadMinutes,
                sortMinute: bed
            )
        }

        let ordered = candidates
            .sorted { lhs, rhs in
                if lhs.action.isDue != rhs.action.isDue { return lhs.action.isDue }
                if lhs.action.kind.waitsBehindDue != rhs.action.kind.waitsBehindDue { return !lhs.action.kind.waitsBehindDue }
                if lhs.sortMinute != rhs.sortMinute { return lhs.sortMinute < rhs.sortMinute }
                return lhs.action.kind.rank < rhs.action.kind.rank
            }
            .map(\.action)
        let routine = ordered.first { $0.kind.isRoutine }
        return Array(ordered.filter { !$0.kind.isRoutine || $0 == routine }.prefix(maxActions))
    }

    /// The goal that fits the free gap `now` is in, once the gap is long
    /// enough to be worth starting.
    private static func goalForNow(_ input: Input, now: Int) -> OpenGoal? {
        guard !input.isPaused, !input.workoutActive,
              let gap = input.goalWindows.first(where: { $0.contains(now) })
        else { return nil }
        let left = gap.upperBound - now
        guard left >= GoalEngine.minimumWindow else { return nil }
        return input.openGoals.first { $0.minutes <= left && $0.span.contains(now) }
    }

    /// The protein still to eat today when it's enough to act on; nil
    /// without a target or once it's nearly met. The workout recap reads
    /// it too, so the two never disagree.
    static func proteinLeft(_ remainingG: Int?) -> Int? {
        remainingG.flatMap { $0 >= proteinMinimumG ? $0 : nil }
    }

    /// The supplements of the moment now, as one press of "Supplements
    /// taken" finds them (`SupplementDueEngine`): the latest time inside
    /// its window, with the ones up to `leadMinutes` before it.
    private static func dueSupplements(_ open: [OpenSupplement], now: Int) -> (kind: Kind, minute: Int)? {
        let due = open.filter { isInRoutineWindow($0.minute, now: now) }
        guard let latest = due.map(\.minute).max() else { return nil }
        let moment = due.filter { $0.minute >= latest - leadMinutes }
        return (.supplements(ids: moment.map(\.id), names: moment.map(\.name), minute: latest), latest)
    }

    private static func isInRoutineWindow(_ minute: Int, now: Int) -> Bool {
        now >= minute - leadMinutes && now < minute + routineWindowMinutes
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// The meal whose window holds `minute`.
    private static func mealAt(_ minute: Int) -> MealCategory {
        if minute < mealWindowEnd[.breakfast, default: 0] { return .breakfast }
        return minute < mealWindowEnd[.lunch, default: 0] ? .lunch : .dinner
    }

    static func windowEnd(_ meal: MealCategory, planned: Int) -> Int {
        max(mealWindowEnd[meal] ?? 0, planned + windowGraceMinutes)
    }

    private static func defaultMealMinute(_ meal: MealCategory) -> Int {
        switch meal {
        case .breakfast: 8 * 60 + 30
        case .lunch:     12 * 60 + 30
        default:         19 * 60
        }
    }
}
