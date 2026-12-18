import Foundation

/// The closed day's three lines: what went well, what to make easier, and
/// one concrete if-then step from tonight's close, or the week's own
/// if-then when nothing needs easing. About tasks, never about
/// the person; a pattern over the week beats a single day, so one evening
/// doesn't become the lesson. After a second hard day in a row, the "make
/// easier" line gives way to a kind one.
///
/// Pure and offline: the caller hands in today's result, the days before
/// it and tonight's choices.
enum DayReviewEngine {
    /// Tonight's close, as the next step needs it.
    struct Tomorrow: Equatable, Sendable {
        /// Tonight's bedtime as a clock label, e.g. "22:30".
        var bedtime: String?
        /// Tomorrow's routine; nil on a rest day or with none picked.
        var routineName: String?
        var isRestDay = false
        /// Tomorrow's prep box.
        var boxName: String?
        /// The if-then from the weekly check-in for tomorrow's week. It is
        /// the next step only on a day with nothing to ease and no hard
        /// day to be kind about.
        var weeklyIfThen: String?
    }

    struct Review: Equatable, Sendable {
        let glow: String?
        /// Nil when nothing needs easing, or when `compassion` takes its place.
        let grow: String?
        let growPart: DayScoreEngine.Part?
        let compassion: String?
        let nextStep: String?
    }

    /// Below this a day counts as hard.
    static let lowScore = 40
    /// A run this long reads as a pattern.
    static let patternDays = 3
    /// Days the week's hit rate needs before it outranks today alone.
    static let rateDays = 3
    /// Wins named on a hard day.
    static let winsNamed = 3

    /// `previous` holds the days before today, yesterday first, nil for a
    /// day not closed. `wins` are today's win titles.
    static func review(today: DayResult, previous: [DayResult?], wins: [String], tomorrow: Tomorrow) -> Review {
        let glowPart = patternPart(today: today, previous: previous)?.part ?? today.earnedParts.first
        let compassionate = needsCompassion(today: today, previous: previous)
        let ease: DayScoreEngine.Part? = compassionate ? nil : growPart(today: today, previous: previous, excluding: glowPart)
        let weekly = ease == nil && !compassionate ? weeklyStep(tomorrow) : nil
        return Review(
            glow: glow(today: today, previous: previous, wins: wins),
            grow: ease.map { growLine($0) },
            growPart: ease,
            compassion: compassionate ? compassionLine : nil,
            nextStep: weekly ?? nextStep(for: ease, tomorrow: tomorrow)
        )
    }

    // MARK: - Glow

    static func glow(today: DayResult, previous: [DayResult?], wins: [String]) -> String? {
        if today.band == .counts { return hardDayLine(wins: wins) }
        if let pattern = patternPart(today: today, previous: previous) {
            return String(localized: "\(pattern.part.title) held \(pattern.days) days in a row.", comment: "Day result: a part earned several days running, e.g. Protein held 4 days in a row.")
        }
        return today.earnedParts.first.map { part in
            String(localized: "\(part.title) went to plan today.", comment: "Day result: the day's strongest part, e.g. Protein went to plan today.")
        }
    }

    /// "Done anyway: …" with the day's own wins. The band above already
    /// says the day counts, so the line doesn't repeat it.
    static func hardDayLine(wins: [String]) -> String {
        let named = Array(wins.prefix(winsNamed))
        guard !named.isEmpty else { return String(localized: "Closing the day was a step too.") }
        return String(localized: "Done anyway: \(named.joined(separator: " · "))", comment: "Day result on a low day, followed by the day's wins separated by middle dots, e.g. Done anyway: Took a walk · Logged your first meal")
    }

    /// The earned part with the longest run of earned days ending today,
    /// when it reaches `patternDays`; the heavier part wins a tie.
    static func patternPart(today: DayResult, previous: [DayResult?]) -> (part: DayScoreEngine.Part, days: Int)? {
        let runs = today.earnedParts.map { part in
            (part: part, days: 1 + previous.prefix(while: { earned(part, on: $0) }).count)
        }
        return runs
            .filter { $0.days >= patternDays }
            .max { $0.days != $1.days ? $0.days < $1.days : $0.part.weight < $1.part.weight }
    }

    private static func earned(_ part: DayScoreEngine.Part, on day: DayResult?) -> Bool {
        (day?.credit(part) ?? 0) >= DayScoreEngine.earnedCredit
    }

    // MARK: - Grow

    /// The part hit least often this week, once the week has enough closed
    /// days; else today's lowest. Never the glow's part, never one in full.
    static func growPart(today: DayResult, previous: [DayResult?], excluding glow: DayScoreEngine.Part?) -> DayScoreEngine.Part? {
        let days = [today] + previous.compactMap { $0 }
        let candidates = today.credits.filter { $0.credit < 1 && $0.part != glow }.map(\.part)
        func byWeight(_ lhs: DayScoreEngine.Part, _ rhs: DayScoreEngine.Part) -> Bool { lhs.weight > rhs.weight }
        if days.count >= rateDays {
            return candidates.min { lhs, rhs in
                let left = hitRate(lhs, days: days), right = hitRate(rhs, days: days)
                return left != right ? left < right : byWeight(lhs, rhs)
            }
        }
        return candidates.min { lhs, rhs in
            let left = today.credit(lhs) ?? 1, right = today.credit(rhs) ?? 1
            return left != right ? left < right : byWeight(lhs, rhs)
        }
    }

    /// Share of the days the part applied on that it was earned.
    static func hitRate(_ part: DayScoreEngine.Part, days: [DayResult]) -> Double {
        let applied = days.filter { $0.credit(part) != nil }
        guard !applied.isEmpty else { return 1 }
        return Double(applied.filter { earned(part, on: $0) }.count) / Double(applied.count)
    }

    static func growLine(_ part: DayScoreEngine.Part) -> String {
        switch part {
        case .move: String(localized: "Make movement easier: decide when it happens.")
        case .protein: String(localized: "Make protein easier: have one ready.")
        case .bedtime: String(localized: "Make bedtime easier: start winding down earlier.")
        case .calories: String(localized: "Make calories easier: plan tomorrow's lunch tonight.")
        case .logging: String(localized: "Make logging easier: log each meal as you eat it.")
        case .habits: String(localized: "Make habits easier: pair one with something you already do.")
        case .checkIn: String(localized: "Make the check-in easier: do it at the same time each day.")
        }
    }

    // MARK: - Compassion

    /// Today hard, and yesterday hard or not closed. A first closed day
    /// has nothing to follow, so it gets the usual line.
    static func needsCompassion(today: DayResult, previous: [DayResult?]) -> Bool {
        guard today.score < lowScore, previous.contains(where: { $0 != nil }) else { return false }
        return (previous.first.flatMap { $0 }?.score ?? 0) < lowScore
    }

    static var compassionLine: String {
        String(localized: "Hard days happen to everyone. Tomorrow, one small step is enough.")
    }

    // MARK: - Next step

    /// The weekly check-in's if-then, quoted. Not "this week": on Sunday
    /// evening it is already next week's plan.
    static func weeklyStep(_ tomorrow: Tomorrow) -> String? {
        tomorrow.weeklyIfThen.map { plan in
            String(localized: "Your plan: \(plan)", comment: "Day result next step quoting the weekly check-in's if-then, e.g. Your plan: When I get home, I change into gym clothes.")
        }
    }

    /// An if-then for the part to ease, from what the close just decided;
    /// without one, tonight's bedtime.
    static func nextStep(for part: DayScoreEngine.Part?, tomorrow: Tomorrow) -> String? {
        switch part {
        case .move?:
            return moveStep(tomorrow)
        case .protein?, .calories?:
            return mealStep(part, box: tomorrow.boxName)
        case .logging?:
            return String(localized: "When you finish a meal tomorrow, log it with a photo.")
        case .habits?:
            return String(localized: "When you brush your teeth tomorrow morning, do one habit right after.")
        case .checkIn?:
            return String(localized: "When you sit down to breakfast tomorrow, do the check-in.")
        case .bedtime?, nil:
            return bedtimeStep(tomorrow.bedtime)
        }
    }

    private static func moveStep(_ tomorrow: Tomorrow) -> String {
        if tomorrow.isRestDay {
            return String(localized: "When tomorrow's rest day starts, take a 10-minute walk.")
        }
        guard let routine = tomorrow.routineName else {
            return String(localized: "When you wake up tomorrow, set the time for your workout.")
        }
        return String(localized: "When you get dressed tomorrow, pack your bag for \(routine).", comment: "Day result next step, e.g. When you get dressed tomorrow, pack your bag for Push A.")
    }

    private static func mealStep(_ part: DayScoreEngine.Part?, box: String?) -> String {
        if let box {
            return String(localized: "When lunch comes tomorrow, eat \(box) first.", comment: "Day result next step naming tomorrow's prep box, e.g. When lunch comes tomorrow, eat Chicken and rice first.")
        }
        return part == .calories
            ? String(localized: "When you log breakfast tomorrow, plan lunch at the same time.")
            : String(localized: "When you eat breakfast tomorrow, start with the protein.")
    }

    private static func bedtimeStep(_ bedtime: String?) -> String? {
        bedtime.map { time in
            String(localized: "When it's \(time) tonight, put the phone away and go to bed.", comment: "Day result next step, e.g. When it's 22:30 tonight, put the phone away and go to bed.")
        }
    }
}
