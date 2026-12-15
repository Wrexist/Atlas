import Foundation

/// Where the day's work sits and what has to step around it. Reminders
/// that would ring at work move to the break or to before or after the
/// shift, a workout only goes where a whole session fits, and a day with
/// no such room is a rest day. Pure, minutes on one day's clock, so every
/// shift shape is pinned by a test.
enum WorkScheduleEngine {
    /// Busy time on one day's clock, the commute included. Starts below
    /// zero for a night shift that began yesterday, ends past 1440 for
    /// one that runs into tomorrow.
    struct Block: Equatable, Sendable {
        let start: Int
        let end: Int
        /// The break, on the same clock.
        let pause: Range<Int>?

        func contains(_ minute: Int) -> Bool { minute >= start && minute < end }
    }

    /// How a reminder that lands at work moves.
    enum Rule: Sendable {
        /// Weigh-in, breakfast: before leaving, else after coming home.
        case beforeWork
        /// Lunch, supplements, habits: the break, else the nearer edge.
        case breakOrNearest
        /// Dinner: after coming home, else before leaving.
        case afterWork
        /// A workout: a whole session clear of work, nearest the planned time.
        case training
    }

    /// How the user's own settings and habits tune a move.
    struct Tuning: Equatable, Sendable {
        /// Gap kept between work and a moved reminder.
        var buffer = WorkScheduleEngine.bufferMinutes
        /// The room a workout needs.
        var session = WorkScheduleEngine.trainingMinutes
        /// When the user usually does it on a workday. Used on workdays
        /// when it is clear of work.
        var preferred: Int?
        /// When the user usually does it on a day without work.
        var preferredOff: Int?

        /// The usual time for a day with `blocks` of work.
        func usual(blocks: [Block]) -> Int? {
            blocks.isEmpty ? preferredOff : preferred
        }
    }

    /// Gap kept between work and a moved reminder, unless set.
    static let bufferMinutes = 15
    /// The room a workout needs, unless set.
    static let trainingMinutes = 60
    static let earliestTraining = 5 * 60 + 30
    static let latestTrainingEnd = 22 * 60
    /// A shift this long or longer earns a lighter session.
    static let longShiftMinutes = 9 * 60
    /// Time from waking to leaving, for tonight's bedtime, unless set or
    /// learned.
    static let morningMinutes = 60
    static let sleepMinutes = 8 * 60
    private static let dayMinutes = 24 * 60

    static func rule(for kind: DailyReminderKind) -> Rule {
        switch kind {
        case .weighIn, .breakfast: .beforeWork
        case .lunch:               .breakOrNearest
        case .dinner:              .afterWork
        case .workout:             .training
        }
    }

    // MARK: - Blocks

    /// The busy blocks of a day whose own shift is `today` and whose
    /// previous day's is `yesterday` (a night shift reaches into it).
    static func blocks(today: WorkSchedule.Shift?, yesterday: WorkSchedule.Shift?, commute: Int) -> [Block] {
        var blocks: [Block] = []
        if let yesterday, yesterday.isOvernight {
            blocks.append(block(yesterday, offset: -dayMinutes, commute: commute))
        }
        if let today {
            blocks.append(block(today, offset: 0, commute: commute))
        }
        return blocks.filter { $0.end > 0 && $0.start < dayMinutes }
    }

    /// The day's blocks, exceptions included.
    static func blocks(on day: Date, schedule: WorkSchedule?, calendar: Calendar) -> [Block] {
        guard let schedule, schedule.isEnabled else { return [] }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        return blocks(
            today: schedule.shift(on: day, calendar: calendar),
            yesterday: schedule.shift(on: yesterday, calendar: calendar),
            commute: schedule.commuteMinutes
        )
    }

    /// A weekday's blocks in the usual week, the shape a weekly repeating
    /// reminder is planned on.
    static func usualBlocks(weekday: Int, schedule: WorkSchedule?) -> [Block] {
        guard let schedule, schedule.isEnabled else { return [] }
        let previous = weekday == 1 ? 7 : weekday - 1
        return blocks(
            today: schedule.usualShift(weekday: weekday),
            yesterday: schedule.usualShift(weekday: previous),
            commute: schedule.commuteMinutes
        )
    }

    private static func block(_ shift: WorkSchedule.Shift, offset: Int, commute: Int) -> Block {
        Block(
            start: shift.start + offset - commute,
            end: shift.endOnStartDay + offset + commute,
            pause: shift.pause.map { ($0.lowerBound + offset)..<($0.upperBound + offset) }
        )
    }

    // MARK: - Moving reminders

    /// Where something planned at `planned` goes given the day's work:
    /// the time the user usually does it on this kind of day when that is
    /// clear, else `planned` itself when it doesn't clash, nil when the
    /// day has no room for it.
    static func minute(for planned: Int, rule: Rule, blocks: [Block], tuning: Tuning = Tuning()) -> Int? {
        if rule == .training { return trainingMinute(near: planned, blocks: blocks, tuning: tuning) }
        if let usual = tuning.usual(blocks: blocks), isFree(usual, blocks: blocks) {
            return usual
        }
        guard let clash = blocks.first(where: { $0.contains(planned) && !($0.pause?.contains(planned) ?? false) }) else {
            return planned
        }
        let before = clash.start - tuning.buffer
        let after = clash.end + tuning.buffer
        let candidates: [Int]
        switch rule {
        case .beforeWork:
            candidates = [before, after]
        case .afterWork:
            candidates = [after, before]
        case .breakOrNearest:
            let edges = planned - before <= after - planned ? [before, after] : [after, before]
            candidates = (clash.pause.map { [$0.lowerBound] } ?? []) + edges
        case .training:
            candidates = []
        }
        return candidates.first { isFree($0, blocks: blocks) }
    }

    /// The user's usual training time for this kind of day when a
    /// session fits there; else `planned` when a whole session from it is
    /// clear of work, else the start nearest it that is, inside the
    /// training hours.
    private static func trainingMinute(near planned: Int, blocks: [Block], tuning: Tuning) -> Int? {
        if let usual = tuning.usual(blocks: blocks), fitsSession(at: usual, blocks: blocks, tuning: tuning) {
            return usual
        }
        if !overlapsWork(from: planned, blocks: blocks, session: tuning.session) { return planned }
        let candidates = [earliestTraining]
            + blocks.flatMap { [$0.end + tuning.buffer, $0.start - tuning.buffer - tuning.session] }
        return candidates
            .filter { fitsSession(at: $0, blocks: blocks, tuning: tuning) }
            .min { (abs($0 - planned), -$0) < (abs($1 - planned), -$1) }
    }

    /// The same move for one dated occurrence of a weekly reminder: its
    /// day's exceptions decide. Nil when that day has no room.
    static func firing(
        _ planned: Int,
        rule: Rule,
        on day: Date,
        schedule: WorkSchedule?,
        calendar: Calendar,
        kind: DailyReminderKind? = nil
    ) -> Date? {
        let start = calendar.startOfDay(for: day)
        let busy = blocks(on: start, schedule: schedule, calendar: calendar)
        guard let moved = minute(for: planned, rule: rule, blocks: busy, tuning: schedule?.tuning(kind, planned: planned) ?? Tuning())
        else { return nil }
        return calendar.date(bySettingHour: moved / 60, minute: moved % 60, second: 0, of: start)
    }

    static func isFree(_ minute: Int, blocks: [Block]) -> Bool {
        (0..<dayMinutes).contains(minute)
            && !blocks.contains { $0.contains(minute) && !($0.pause?.contains(minute) ?? false) }
    }

    private static func fitsSession(at minute: Int, blocks: [Block], tuning: Tuning) -> Bool {
        minute >= earliestTraining && minute + tuning.session <= latestTrainingEnd
            && !overlapsWork(from: minute, blocks: blocks, session: tuning.session)
    }

    private static func overlapsWork(from minute: Int, blocks: [Block], session: Int) -> Bool {
        let end = minute + session
        return blocks.contains { $0.start < end && minute < $0.end }
    }

    // MARK: - The day

    /// Whether a whole session fits somewhere outside work on `day`.
    static func hasRoomToTrain(on day: Date, schedule: WorkSchedule?, calendar: Calendar) -> Bool {
        let busy = blocks(on: day, schedule: schedule, calendar: calendar)
        return busy.isEmpty || trainingMinute(near: 17 * 60, blocks: busy, tuning: schedule?.tuning() ?? Tuning()) != nil
    }

    /// Whether the shift that starts on `day` is long enough to ask for
    /// a lighter session.
    static func isLongShift(on day: Date, schedule: WorkSchedule?, calendar: Calendar) -> Bool {
        (schedule?.shift(on: day, calendar: calendar)?.workMinutes ?? 0) >= longShiftMinutes
    }

    /// Minutes from `now` until it's time to leave for work again, less
    /// the buffer. Nil while at work or with no more work today.
    static func minutesBeforeWork(from now: Int, blocks: [Block], buffer: Int = bufferMinutes) -> Int? {
        guard !blocks.contains(where: { $0.contains(now) }),
              let next = blocks.map(\.start).filter({ $0 > now }).min()
        else { return nil }
        return max(0, next - buffer - now)
    }

    /// Days with a shift in the seven from `weekStart`: the lunch boxes a
    /// week of prep has to cover.
    static func workdays(inWeekStarting weekStart: Date, schedule: WorkSchedule?, calendar: Calendar) -> Int {
        guard let schedule, schedule.isEnabled else { return 0 }
        return (0..<7)
            .compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
            .filter { schedule.shift(on: $0, calendar: calendar) != nil }
            .count
    }

    /// Tonight's bedtime for a full night before tomorrow's shift, on
    /// tonight's clock (past 1440 after midnight), rounded down to the
    /// half hour. Nil when the shift starts late enough not to matter.
    static func bedtime(
        before shift: WorkSchedule.Shift?,
        commute: Int,
        latest: Int,
        sleep: Int = sleepMinutes,
        morning: Int = morningMinutes
    ) -> Int? {
        guard let shift else { return nil }
        let wake = shift.start - commute - morning
        let bed = wake - sleep + dayMinutes
        let rounded = bed - ((bed % 30) + 30) % 30
        return rounded < latest ? rounded : nil
    }

    // MARK: - Short rest

    /// Kept between coming home from a late shift and bed.
    static let homeToBedMinutes = 30
    /// Home later than this on tonight's clock (03:00) is a night shift:
    /// its sleep comes in the morning, which no evening bedtime covers.
    static let latestEveningHome = 27 * 60
    /// The daily rest the Working Hours Act asks between two shifts.
    static let minRestMinutes = 11 * 60

    /// The earliest bed tonight's work leaves: home from today's shift
    /// plus `homeToBedMinutes`, up to the quarter hour, on tonight's clock
    /// (past 1440 after midnight). Nil without an evening shift.
    static func earliestBedtime(after tonight: [Block]) -> Int? {
        guard let home = tonight.map(\.end).filter({ $0 <= latestEveningHome }).max() else { return nil }
        let bed = home + homeToBedMinutes
        return (bed + 14) / 15 * 15
    }

    /// `bedtime`, moved later when tonight's work ends too close to it:
    /// a bedtime while still at work can't be followed.
    static func bedtime(_ bedtime: Int, after tonight: [Block]) -> Int {
        max(bedtime, earliestBedtime(after: tonight) ?? bedtime)
    }

    /// Minutes off between the end of `today`'s shift and the start of
    /// `tomorrow`'s; nil unless both are worked.
    static func restMinutes(after today: WorkSchedule.Shift?, before tomorrow: WorkSchedule.Shift?) -> Int? {
        guard let today, let tomorrow else { return nil }
        return tomorrow.start + dayMinutes - today.endOnStartDay
    }

    /// Whether the two shifts leave less than `minRestMinutes` between them.
    static func isShortRest(after today: WorkSchedule.Shift?, before tomorrow: WorkSchedule.Shift?) -> Bool {
        restMinutes(after: today, before: tomorrow).map { $0 < minRestMinutes } ?? false
    }

    /// Tomorrow's wake on tonight's clock (past 1440), when tonight is a
    /// short rest between `today`'s shift and `tomorrow`'s; nil otherwise,
    /// and after a night shift, whose sleep comes in the morning.
    static func shortRestWake(today: WorkSchedule.Shift?, tomorrow: WorkSchedule.Shift?, commute: Int, morning: Int) -> Int? {
        guard let today, let tomorrow, today.endOnStartDay + commute <= latestEveningHome,
              isShortRest(after: today, before: tomorrow)
        else { return nil }
        return tomorrow.start - commute - morning + dayMinutes
    }

    // MARK: - Words

    /// "08:00–17:00" on the user's clock.
    static func label(_ shift: WorkSchedule.Shift, calendar: Calendar = .current) -> String {
        "\(clock(shift.start, calendar: calendar))–\(clock(shift.end, calendar: calendar))"
    }

    /// A minute of the day as the user's clock shows it.
    static func clock(_ minute: Int, calendar: Calendar = .current) -> String {
        let wall = ((minute % dayMinutes) + dayMinutes) % dayMinutes
        let date = calendar.date(bySettingHour: wall / 60, minute: wall % 60, second: 0, of: Date(timeIntervalSinceReferenceDate: 0)) ?? Date()
        return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
    }
}
