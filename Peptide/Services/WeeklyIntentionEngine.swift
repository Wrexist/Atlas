import Foundation

/// The week's plan, WOOP style (Oettingen): a process goal from the user's
/// own targets, a feasibility check that can shrink it, an inner obstacle,
/// and a pre-written if-then plan (Gollwitzer) matched to both. Pure: the
/// caller passes the calendar, the clock and the week's facts.
///
/// Weeks are ISO weeks, Monday first, whatever the user's locale says, so
/// a plan made on Sunday evening is always for the Monday ahead.
enum WeeklyIntentionEngine {
    typealias Wish = WeeklyIntention.Wish
    typealias Obstacle = WeeklyIntention.Obstacle

    /// No wish shrinks below this, and none is suggested below it.
    static let minimumCount = 2
    /// Days or nights a daily wish asks for: most of the week, not all.
    static let suggestedDays = 5
    /// Sessions suggested when no weekly training target is set.
    static let defaultSessions = 3
    /// Suggestions shown at most.
    static let suggestionLimit = 4
    /// The if-then joins Today's line from here, or from the end of the
    /// workday when that comes earlier.
    static let eveningMinute = 17 * 60

    /// What the user's own data offers to build a wish from.
    struct Inputs: Equatable, Sendable {
        var sessionsPerWeek: Int?
        var proteinTargetG: Int?
        var bedtimeMinute: Int?
        var stepGoal: Int?
        /// Sleep and steps can only be counted with Health connected.
        var healthConnected = false
    }

    /// The week's facts the plan is counted against.
    struct Facts {
        var workoutDates: [Date] = []
        var proteinByDay: [(date: Date, value: Double)] = []
        var proteinTargetG: Int?
        var stepsByDay: [(date: Date, value: Double)] = []
        var sleepStarts: [Date] = []
    }

    // MARK: - Weeks

    /// ISO 8601 weeks in `calendar`'s time zone: Monday first, week one
    /// holding the year's first Thursday.
    static func weekCalendar(_ calendar: Calendar) -> Calendar {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = calendar.timeZone
        iso.locale = calendar.locale
        return iso
    }

    /// Monday-to-Monday week holding `date`.
    static func week(containing date: Date, calendar: Calendar) -> Range<Date>? {
        guard let interval = weekCalendar(calendar).dateInterval(of: .weekOfYear, for: date) else { return nil }
        return interval.start..<interval.end
    }

    /// "2026-W51".
    static func weekKey(for date: Date, calendar: Calendar) -> String {
        let iso = weekCalendar(calendar)
        let parts = iso.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        let week = parts.weekOfYear ?? 0
        return "\(parts.yearForWeekOfYear ?? 0)-W\(week < 10 ? "0" : "")\(week)"
    }

    /// The week a check-in plans: on Sunday the one ahead, else this one.
    static func plannedWeekStart(now: Date, calendar: Calendar) -> Date? {
        guard let thisWeek = week(containing: now, calendar: calendar) else { return nil }
        let isSunday = weekCalendar(calendar).component(.weekday, from: now) == 1
        return isSunday ? thisWeek.upperBound : thisWeek.lowerBound
    }

    // MARK: - Wish

    /// One wish per target the user already has, sessions first. Sleep
    /// and steps need Health to be counted, so they need it to be offered.
    static func suggestions(_ inputs: Inputs) -> [Wish] {
        var wishes = [Wish(kind: .sessions, count: max(inputs.sessionsPerWeek ?? defaultSessions, minimumCount))]
        if let protein = inputs.proteinTargetG, protein > 0 {
            wishes.append(Wish(kind: .protein, count: suggestedDays))
        }
        if inputs.healthConnected, let bedtime = inputs.bedtimeMinute {
            wishes.append(Wish(kind: .bedtime, count: suggestedDays, bedtimeMinute: bedtime))
        }
        if inputs.healthConnected, let steps = inputs.stepGoal, steps > 0 {
            wishes.append(Wish(kind: .steps, count: suggestedDays, stepGoal: steps))
        }
        return Array(wishes.prefix(suggestionLimit))
    }

    /// "Make it smaller": one session, day or night fewer. Nil at the floor.
    static func smaller(_ wish: Wish) -> Wish? {
        guard wish.count > minimumCount else { return nil }
        var smaller = wish
        smaller.count -= 1
        return smaller
    }

    static func title(_ wish: Wish, calendar: Calendar) -> String {
        switch wish.kind {
        case .sessions:
            String(localized: "\(wish.count) sessions", comment: "Weekly plan wish: training sessions this week")
        case .protein:
            String(localized: "Protein target \(wish.count) days", comment: "Weekly plan wish")
        case .bedtime:
            String(localized: "\(wish.count) nights in bed by \(clock(wish.bedtimeMinute, calendar: calendar))", comment: "Weekly plan wish")
        case .steps:
            String(localized: "\(wish.count) days at \(stepCount(wish.stepGoal)) steps", comment: "Weekly plan wish")
        }
    }

    // MARK: - Plan

    /// Two concrete if-then plans for the wish and obstacle: a cue the
    /// day already holds, then one small first action.
    static func ifThens(for kind: Wish.Kind, obstacle: Obstacle) -> [String] {
        switch kind {
        case .sessions: sessionPlans(obstacle)
        case .protein: proteinPlans(obstacle)
        case .bedtime: bedtimePlans(obstacle)
        case .steps: stepPlans(obstacle)
        }
    }

    /// The plan the user picked, in today's language.
    static func ifThen(_ intention: WeeklyIntention) -> String {
        let plans = ifThens(for: intention.wish.kind, obstacle: intention.obstacle)
        return plans[min(max(intention.planIndex, 0), plans.count - 1)]
    }

    /// Last week's plan when the planned week has none yet: one tap
    /// carries it over.
    static func keepOffer(_ intentions: [WeeklyIntention], now: Date, calendar: Calendar) -> WeeklyIntention? {
        guard let start = plannedWeekStart(now: now, calendar: calendar),
              let previousDay = calendar.date(byAdding: .day, value: -1, to: start)
        else { return nil }
        let planned = weekKey(for: start, calendar: calendar)
        guard !intentions.contains(where: { $0.weekKey == planned }) else { return nil }
        let previous = weekKey(for: previousDay, calendar: calendar)
        return intentions.first { $0.weekKey == previous }
    }

    /// Last week's outcome asks for a fresh plan only when it didn't go;
    /// unanswered, yes or partly, keeping it stays the first offer.
    static func suggestsKeeping(_ outcome: WeeklyIntention.Outcome?) -> Bool {
        outcome != .no
    }

    /// The if-then of the plan for the week holding tomorrow, for the
    /// evening close. Nil when that week has no plan.
    static func tomorrowsIfThen(_ intentions: [WeeklyIntention], now: Date, calendar: Calendar) -> String? {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else { return nil }
        let key = weekKey(for: tomorrow, calendar: calendar)
        return intentions.first { $0.weekKey == key }.map { ifThen($0) }
    }

    /// `previous` carried into the planned week: same wish, obstacle and plan.
    static func kept(_ previous: WeeklyIntention, now: Date, calendar: Calendar) -> WeeklyIntention? {
        guard let start = plannedWeekStart(now: now, calendar: calendar) else { return nil }
        return WeeklyIntention(
            weekKey: weekKey(for: start, calendar: calendar),
            weekStart: start,
            wish: previous.wish,
            obstacle: previous.obstacle,
            planIndex: previous.planIndex,
            setAt: now
        )
    }

    /// A fresh plan for the week the check-in plans.
    static func intention(wish: Wish, obstacle: Obstacle, planIndex: Int, now: Date, calendar: Calendar) -> WeeklyIntention? {
        guard let start = plannedWeekStart(now: now, calendar: calendar) else { return nil }
        return WeeklyIntention(
            weekKey: weekKey(for: start, calendar: calendar),
            weekStart: start,
            wish: wish,
            obstacle: obstacle,
            planIndex: planIndex,
            setAt: now
        )
    }

    // MARK: - Progress

    /// The plan's line on Today.
    struct Progress: Equatable, Sendable {
        let text: String
        let ifThen: String
        let isMet: Bool
        /// The week's count reached the wish today: one of today's wins.
        let metToday: Bool
    }

    /// `intention` counted in the week holding `now`; nil when that week
    /// has no plan.
    static func progress(_ intention: WeeklyIntention?, facts: Facts, now: Date, calendar: Calendar) -> Progress? {
        guard let intention, let thisWeek = week(containing: now, calendar: calendar),
              intention.weekKey == weekKey(for: now, calendar: calendar)
        else { return nil }
        let count = done(intention.wish, facts: facts, in: thisWeek, calendar: calendar)
        return Progress(
            text: progressText(intention.wish, done: count, calendar: calendar),
            ifThen: ifThen(intention),
            isMet: isMet(intention.wish, done: count),
            metToday: metToday(intention.wish, facts: facts, week: thisWeek, now: now, calendar: calendar)
        )
    }

    /// Sessions, days or nights done in `week`, from the facts.
    static func done(_ wish: Wish, facts: Facts, in week: Range<Date>, calendar: Calendar) -> Int {
        switch wish.kind {
        case .sessions:
            return TrainingWeekEngine.trainedDays(dates: facts.workoutDates, in: week, calendar: calendar)
        case .protein:
            guard let target = facts.proteinTargetG, target > 0 else { return 0 }
            return daysReaching(Double(target), in: facts.proteinByDay, week: week, calendar: calendar)
        case .steps:
            guard let goal = wish.stepGoal, goal > 0 else { return 0 }
            return daysReaching(Double(goal), in: facts.stepsByDay, week: week, calendar: calendar)
        case .bedtime:
            guard let minute = wish.bedtimeMinute else { return 0 }
            return nightsInBed(by: minute, sleepStarts: facts.sleepStarts, week: week, calendar: calendar)
        }
    }

    static func isMet(_ wish: Wish, done: Int) -> Bool {
        done >= wish.count
    }

    /// True on the day the week's count reached the wish: today's win.
    /// Last night's sleep counts for yesterday's evening but is won this
    /// morning, so a bedtime wish compares against the week before that
    /// evening.
    static func metToday(_ wish: Wish, facts: Facts, week: Range<Date>, now: Date, calendar: Calendar) -> Bool {
        let today = calendar.startOfDay(for: now)
        guard week.contains(today) else { return false }
        let cutoff = wish.kind == .bedtime ? (calendar.date(byAdding: .day, value: -1, to: today) ?? today) : today
        let before = week.lowerBound..<max(week.lowerBound, cutoff)
        let throughToday = done(wish, facts: facts, in: week, calendar: calendar)
        let beforeToday = before.isEmpty ? 0 : done(wish, facts: facts, in: before, calendar: calendar)
        return isMet(wish, done: throughToday) && !isMet(wish, done: beforeToday)
    }

    /// "2 of 4 sessions": the count only goes up and never shows zero;
    /// before the first one the line names the plan instead.
    static func progressText(_ wish: Wish, done: Int, calendar: Calendar) -> String {
        guard done > 0 else {
            return String(localized: "This week's plan: \(title(wish, calendar: calendar))")
        }
        let shown = min(done, wish.count)
        return switch wish.kind {
        case .sessions:
            String(localized: "\(shown) of \(wish.count) sessions", comment: "Weekly plan progress on Today")
        case .protein:
            String(localized: "Protein target: \(shown) of \(wish.count) days", comment: "Weekly plan progress on Today")
        case .bedtime:
            String(localized: "\(shown) of \(wish.count) nights in bed by \(clock(wish.bedtimeMinute, calendar: calendar))", comment: "Weekly plan progress on Today")
        case .steps:
            String(localized: "\(shown) of \(wish.count) days at \(stepCount(wish.stepGoal)) steps", comment: "Weekly plan progress on Today")
        }
    }

    /// The if-then joins Today's line in the evening, or once the workday
    /// and the commute home are over, whichever comes first.
    static func showsIfThen(minuteOfDay: Int, afterWorkMinute: Int?) -> Bool {
        minuteOfDay >= min(afterWorkMinute ?? eveningMinute, eveningMinute)
    }

    // MARK: - Counting

    static func daysReaching(
        _ threshold: Double,
        in values: [(date: Date, value: Double)],
        week: Range<Date>,
        calendar: Calendar
    ) -> Int {
        Set(values.filter { week.contains($0.date) && $0.value >= threshold }.map { calendar.startOfDay(for: $0.date) }).count
    }

    /// Nights whose evening falls in `week` with sleep starting by the
    /// bedtime, within the wins card's grace. A sleep start after
    /// midnight belongs to the evening before; one long before the
    /// bedtime, such as an afternoon nap, is no night's.
    static func nightsInBed(by minute: Int, sleepStarts: [Date], week: Range<Date>, calendar: Calendar) -> Int {
        let evenings = sleepStarts.compactMap { start -> Date? in
            let evening = calendar.startOfDay(for: start.addingTimeInterval(-12 * 3600))
            guard week.contains(evening),
                  let planned = calendar.date(byAdding: .minute, value: minute, to: evening),
                  start <= planned.addingTimeInterval(WinsEngine.bedtimeGrace),
                  start >= planned.addingTimeInterval(-6 * 3600)
            else { return nil }
            return evening
        }
        return Set(evenings).count
    }

    // MARK: - Formatting

    private static func clock(_ minute: Int?, calendar: Calendar) -> String {
        let minute = (minute ?? 0) % (24 * 60)
        let midnight = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
        guard let time = calendar.date(byAdding: .minute, value: minute, to: midnight) else { return "" }
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = calendar.timeZone
        return time.formatted(style)
    }

    private static func stepCount(_ steps: Int?) -> String {
        (steps ?? 0).formatted(.number)
    }
}

// MARK: - If-then plans

private extension WeeklyIntentionEngine {
    static func sessionPlans(_ obstacle: Obstacle) -> [String] {
        switch obstacle {
        case .tooTired: [
            String(localized: "When I get home and put my bag down, I change into gym clothes."),
            String(localized: "When I feel too tired after work, I do just the first warm-up set."),
        ]
        case .notInMood: [
            String(localized: "When I don't feel like training, I put my shoes on and start for 5 minutes."),
            String(localized: "When I think about skipping, I start the first exercise and decide after it."),
        ]
        case .phoneScrolling: [
            String(localized: "When I pick up my phone after work, I open my workout first."),
            String(localized: "When I get home, I leave my phone in the hallway and change clothes."),
        ]
        case .lowEnergyOrMood: [
            String(localized: "When my energy is low, I do a short 20-minute session."),
            String(localized: "When I feel low, I step outside and walk for 10 minutes first."),
        ]
        }
    }

    static func proteinPlans(_ obstacle: Obstacle) -> [String] {
        switch obstacle {
        case .tooTired: [
            String(localized: "When I'm too tired to cook, I take a ready protein meal from the fridge."),
            String(localized: "When I come home tired, I eat a yogurt or cottage cheese first."),
        ]
        case .notInMood: [
            String(localized: "When I don't feel like cooking, I build the meal around eggs or tuna."),
            String(localized: "When I open the fridge, I take the protein first."),
        ]
        case .phoneScrolling: [
            String(localized: "When I sit down to eat, I log the meal before I scroll."),
            String(localized: "When I reach for my phone at snack time, I grab a protein snack first."),
        ]
        case .lowEnergyOrMood: [
            String(localized: "When my energy is low, I have a protein shake instead of skipping the meal."),
            String(localized: "When I make breakfast, I add a protein source first."),
        ]
        }
    }

    static func bedtimePlans(_ obstacle: Obstacle) -> [String] {
        switch obstacle {
        case .tooTired: [
            String(localized: "When I notice I'm tired in the evening, I start brushing my teeth."),
            String(localized: "When the bedtime reminder rings, I turn off the TV."),
        ]
        case .notInMood: [
            String(localized: "When I don't feel like going to bed, I dim the lights and read one page."),
            String(localized: "When the episode ends, I stand up and go to the bathroom."),
        ]
        case .phoneScrolling: [
            String(localized: "When it's half an hour before bed, I put my phone to charge outside the bedroom."),
            String(localized: "When I get into bed, I put my phone face down out of reach."),
        ]
        case .lowEnergyOrMood: [
            String(localized: "When I feel low in the evening, I make a cup of tea and dim the lights."),
            String(localized: "When my mind is busy at night, I write down one thing for tomorrow and turn off the light."),
        ]
        }
    }

    static func stepPlans(_ obstacle: Obstacle) -> [String] {
        switch obstacle {
        case .tooTired: [
            String(localized: "When I travel home, I get off one stop early."),
            String(localized: "When I finish lunch, I walk for 10 minutes."),
        ]
        case .notInMood: [
            String(localized: "When I don't feel like walking, I walk just to the end of the street."),
            String(localized: "When I make a phone call, I take it walking."),
        ]
        case .phoneScrolling: [
            String(localized: "When I reach for my phone to scroll, I put on a podcast and go out instead."),
            String(localized: "When dinner is done, I put my shoes on before I sit down."),
        ]
        case .lowEnergyOrMood: [
            String(localized: "When my mood is low, I step outside for a 10-minute walk."),
            String(localized: "When my energy dips at work, I take the stairs."),
        ]
        }
    }
}
