import Foundation

/// When the user is at work: a usual week (or a rotation of up to four
/// weeks) plus single days that differ (an extra shift, a swapped one, a
/// day off), and how the user's day around work runs. Reminders, Today's
/// plan, the evening close and the session builder read it through
/// `WorkScheduleEngine`, so nothing asks for a workout mid-shift.
/// Rides the profile blob (`ProfileExtension`), so no new CloudKit field.
struct WorkSchedule: Codable, Equatable, Sendable {
    /// One shift, on the clock of the day it starts.
    struct Shift: Codable, Hashable, Sendable {
        /// Minutes after midnight.
        var start: Int
        /// Minutes after midnight. At or before `start` it ends the next
        /// morning: a night shift.
        var end: Int
        /// Start of the break, minutes after the shift day's midnight; nil
        /// without one.
        var breakStart: Int?
        var breakMinutes: Int

        /// The usual office day new weekdays start from.
        static let standard = Shift(start: 8 * 60, end: 17 * 60, breakStart: 12 * 60, breakMinutes: 30)
        static let breakLengths = [15, 30, 45, 60]

        /// Common shapes, one tap each in the shift editor.
        static let presets: [Shift] = [
            standard,
            Shift(start: 7 * 60, end: 16 * 60, breakStart: 11 * 60 + 30, breakMinutes: 30),
            Shift(start: 9 * 60, end: 18 * 60, breakStart: 13 * 60, breakMinutes: 30),
            Shift(start: 6 * 60, end: 14 * 60, breakStart: 10 * 60, breakMinutes: 30),
            Shift(start: 14 * 60, end: 22 * 60, breakStart: 18 * 60, breakMinutes: 30),
            Shift(start: 22 * 60, end: 6 * 60, breakStart: 2 * 60, breakMinutes: 30),
        ]

        var isOvernight: Bool { end <= start }

        /// The end on the start day's clock: past 1440 for a night shift.
        var endOnStartDay: Int { isOvernight ? end + 24 * 60 : end }

        /// Time at work, less a break that falls inside the shift.
        var workMinutes: Int { endOnStartDay - start - (pause == nil ? 0 : breakMinutes) }

        /// The break on the start day's clock, when it falls inside the shift.
        var pause: Range<Int>? {
            guard let breakStart, breakMinutes > 0 else { return nil }
            let begins = breakStart < start ? breakStart + 24 * 60 : breakStart
            let ends = begins + breakMinutes
            guard begins >= start, ends <= endOnStartDay else { return nil }
            return begins..<ends
        }
    }

    /// What Atlas plans around work. Each can be switched off on its own.
    enum Area: String, Codable, CaseIterable, Sendable {
        case reminders, training, bedtime, prep
    }

    /// Settings Atlas can learn. One the user sets by hand is pinned and
    /// left alone until they let Atlas learn it again.
    enum Learnable: String, Codable, CaseIterable, Sendable {
        case sleep, morning
    }

    /// What Atlas picked up from the last four weeks of sleep, meals,
    /// weigh-ins and workouts. Nil fields didn't have enough data yet.
    struct Learned: Codable, Equatable, Sendable {
        /// Sleep the user gets when nothing wakes them: nights before a
        /// day off.
        var sleepMinutes: Int?
        /// Waking to leaving on a workday.
        var morningMinutes: Int?
        /// `DailyReminderKind.rawValue` to the minute it usually happens
        /// on a workday: weigh-in, breakfast, lunch, dinner and workout.
        var workdayTimes: [String: Int]
        /// The same on a day without work.
        var dayOffTimes: [String: Int] = [:]
        /// When the user usually falls asleep before a workday, in minutes
        /// after the evening's midnight (past 1440 is after midnight).
        var workBedtime: Int?
        /// The same before a day off.
        var offBedtime: Int?
        /// How many days, nights or workouts each finding not learned yet
        /// has so far, by `WorkLearningEngine.ProgressKey`. Nothing it
        /// has never seen.
        var progress: [String: Int] = [:]
        var nights: Int
        var learnedAt: Date

        init(
            sleepMinutes: Int?,
            morningMinutes: Int?,
            workdayTimes: [String: Int],
            dayOffTimes: [String: Int] = [:],
            workBedtime: Int? = nil,
            offBedtime: Int? = nil,
            progress: [String: Int] = [:],
            nights: Int,
            learnedAt: Date
        ) {
            self.sleepMinutes = sleepMinutes
            self.morningMinutes = morningMinutes
            self.workdayTimes = workdayTimes
            self.dayOffTimes = dayOffTimes
            self.workBedtime = workBedtime
            self.offBedtime = offBedtime
            self.progress = progress
            self.nights = nights
            self.learnedAt = learnedAt
        }

        /// Reads findings saved before days off were learned.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            sleepMinutes = try c.decodeIfPresent(Int.self, forKey: .sleepMinutes)
            morningMinutes = try c.decodeIfPresent(Int.self, forKey: .morningMinutes)
            workdayTimes = try c.decode([String: Int].self, forKey: .workdayTimes)
            dayOffTimes = try c.decodeIfPresent([String: Int].self, forKey: .dayOffTimes) ?? [:]
            workBedtime = try c.decodeIfPresent(Int.self, forKey: .workBedtime)
            offBedtime = try c.decodeIfPresent(Int.self, forKey: .offBedtime)
            progress = try c.decodeIfPresent([String: Int].self, forKey: .progress) ?? [:]
            nights = try c.decode(Int.self, forKey: .nights)
            learnedAt = try c.decode(Date.self, forKey: .learnedAt)
        }

        private enum CodingKeys: String, CodingKey {
            case sleepMinutes, morningMinutes, workdayTimes, dayOffTimes, workBedtime, offBedtime, progress, nights, learnedAt
        }

        /// Whether any time was found, on either kind of day.
        var hasTimes: Bool { !workdayTimes.isEmpty || !dayOffTimes.isEmpty }

        /// Same findings, whenever, from however many nights and however
        /// far the missing ones have come: only a finding re-plans.
        func sameFindings(as other: Learned?) -> Bool {
            guard let other else { return false }
            return sleepMinutes == other.sleepMinutes
                && morningMinutes == other.morningMinutes
                && workdayTimes == other.workdayTimes
                && dayOffTimes == other.dayOffTimes
                && workBedtime == other.workBedtime
                && offBedtime == other.offBedtime
        }
    }

    var isEnabled: Bool
    /// Rotation week index × 7 + `Calendar` weekday (1 = Sunday) to its
    /// usual shift; week one is plain 1...7. A day missing here is off.
    var weekly: [Int: Shift]
    /// Single days, `DayKey.dashed`, that work a different shift than
    /// the usual week, or one on a usual day off.
    var extraShifts: [String: Shift]
    /// Single days, `DayKey.dashed`, off although the week works them.
    var daysOff: Set<String>
    /// Travel each way, counted as busy around every shift.
    var commuteMinutes: Int
    /// When it was last changed, so a sync keeps the newer one.
    var updatedAt: Date

    /// Weeks before the pattern repeats: 1 is the same every week.
    var rotationWeeks: Int = 1
    /// A day in rotation week one.
    var rotationStart: Date?
    /// Gap kept between work and a moved reminder.
    var bufferMinutes: Int = WorkScheduleEngine.bufferMinutes
    /// The room a workout needs.
    var trainingMinutes: Int = WorkScheduleEngine.trainingMinutes
    /// Sleep the user needs, by hand.
    var sleepMinutes: Int = WorkScheduleEngine.sleepMinutes
    /// Waking to leaving, by hand.
    var morningMinutes: Int = WorkScheduleEngine.morningMinutes
    /// The usual bedtime, by hand, minutes after the evening's midnight
    /// (past 1440 is after midnight). Nil until set: then the learned or
    /// last-picked one is used.
    var bedtimeMinutes: Int?
    var adapts: Set<Area> = Set(Area.allCases)
    var learns: Bool = true
    var pinned: Set<Learnable> = []
    var learned: Learned?
    /// `LearnedTimeEngine.key`s whose learned time the user took on,
    /// however far it moves their own.
    var acceptedTimes: Set<String> = []
    /// `LearnedTimeEngine.key`s the user keeps at their own time.
    var ignoredTimes: Set<String> = []

    private enum CodingKeys: String, CodingKey {
        case isEnabled, weekly, extraShifts, daysOff, commuteMinutes, updatedAt
        case rotationWeeks, rotationStart, bufferMinutes, trainingMinutes
        case sleepMinutes, morningMinutes, bedtimeMinutes, adapts, learns, pinned, learned
        case acceptedTimes, ignoredTimes
    }

    static let commuteChoices = [0, 15, 30, 45, 60]
    static let bufferChoices = [0, 10, 15, 30]
    static let trainingChoices = [30, 45, 60, 75, 90]
    static let sleepChoices = [390, 420, 450, 480, 510, 540]
    static let morningChoices = [30, 45, 60, 75, 90]
    static let rotationChoices = [1, 2, 3, 4]

    /// Monday to Friday, eight to five, off until switched on.
    static func starter(updatedAt: Date = Date()) -> WorkSchedule {
        WorkSchedule(
            isEnabled: false,
            weekly: Dictionary(uniqueKeysWithValues: (2...6).map { ($0, Shift.standard) }),
            extraShifts: [:],
            daysOff: [],
            commuteMinutes: 0,
            updatedAt: updatedAt
        )
    }

    // MARK: - Days

    /// The shift worked on `day`: that day's exception when there is one,
    /// else the rotation week's. Nil on a day off or while switched off.
    func shift(on day: Date, calendar: Calendar) -> Shift? {
        guard isEnabled else { return nil }
        let key = DayKey.dashed(day, calendar: calendar)
        if daysOff.contains(key) { return nil }
        return extraShifts[key] ?? weekly[Self.key(week: rotationWeek(of: day, calendar: calendar), weekday: calendar.component(.weekday, from: day))]
    }

    /// Week one's shift on a weekday, the shape a weekly repeating
    /// reminder is planned on.
    func usualShift(weekday: Int) -> Shift? {
        isEnabled ? weekly[weekday] : nil
    }

    /// A rotation week's shift on a weekday, for editing.
    func patternShift(week: Int, weekday: Int) -> Shift? {
        weekly[Self.key(week: week, weekday: weekday)]
    }

    /// Whether `day` differs from week one's shape: a single-day change,
    /// or another week of a rotation. Such a day plans its reminders once.
    func isException(_ day: Date, calendar: Calendar) -> Bool {
        hasSingleDayChange(day, calendar: calendar)
            || shift(on: day, calendar: calendar) != usualShift(weekday: calendar.component(.weekday, from: day))
    }

    /// Whether the user changed `day` on its own.
    func hasSingleDayChange(_ day: Date, calendar: Calendar) -> Bool {
        let key = DayKey.dashed(day, calendar: calendar)
        return daysOff.contains(key) || extraShifts[key] != nil
    }

    /// Which week of the rotation `day` falls in, from 0.
    func rotationWeek(of day: Date, calendar: Calendar) -> Int {
        guard rotationWeeks > 1, let rotationStart,
              let anchor = calendar.dateInterval(of: .weekOfYear, for: rotationStart)?.start,
              let week = calendar.dateInterval(of: .weekOfYear, for: day)?.start,
              let days = calendar.dateComponents([.day], from: anchor, to: week).day
        else { return 0 }
        let weeks = Int((Double(days) / 7).rounded(.down))
        return ((weeks % rotationWeeks) + rotationWeeks) % rotationWeeks
    }

    /// Makes `day`'s week rotation week `week`.
    mutating func anchor(week: Int, at day: Date, calendar: Calendar) {
        rotationStart = calendar.date(byAdding: .weekOfYear, value: -week, to: day)
    }

    /// Changes how many weeks the pattern runs, keeping the current week
    /// where it is and filling new weeks from week one.
    mutating func setRotation(weeks: Int, now: Date, calendar: Calendar) {
        let current = min(rotationWeek(of: now, calendar: calendar), weeks - 1)
        for week in 0..<weeks where week >= rotationWeeks {
            for weekday in 1...7 {
                weekly[Self.key(week: week, weekday: weekday)] = weekly[weekday]
            }
        }
        weekly = weekly.filter { ($0.key - 1) / 7 < weeks }
        rotationWeeks = weeks
        anchor(week: current, at: now, calendar: calendar)
    }

    static func key(week: Int, weekday: Int) -> Int { week * 7 + weekday }

    /// Exceptions before `day` plan nothing any more.
    func pruned(before day: Date, calendar: Calendar) -> WorkSchedule {
        let today = DayKey.dashed(day, calendar: calendar)
        var copy = self
        copy.extraShifts = extraShifts.filter { $0.key >= today }
        copy.daysOff = daysOff.filter { $0 >= today }
        return copy
    }

    // MARK: - Settings in use

    /// Self when work is switched on and `area` plans around it.
    func planning(_ area: Area) -> WorkSchedule? {
        isEnabled && adapts.contains(area) ? self : nil
    }

    /// Whether `value` comes from what Atlas learned rather than by hand.
    func isLearned(_ value: Learnable) -> Bool {
        guard learns, !pinned.contains(value) else { return false }
        switch value {
        case .sleep:   return learned?.sleepMinutes != nil
        case .morning: return learned?.morningMinutes != nil
        }
    }

    /// The sleep the bedtime is planned on.
    var sleepNeed: Int { isLearned(.sleep) ? learned?.sleepMinutes ?? sleepMinutes : sleepMinutes }

    /// Waking to leaving, as the bedtime plans it.
    var morningNeed: Int { isLearned(.morning) ? learned?.morningMinutes ?? morningMinutes : morningMinutes }

    /// When the user usually falls asleep before a workday or a day off,
    /// once learned and while learning is on.
    func usualBedtime(beforeWorkday: Bool) -> Int? {
        guard learns else { return nil }
        return beforeWorkday ? learned?.workBedtime : learned?.offBedtime
    }

    /// The bedtime the night before a workday or a day off is drawn and
    /// planned from: the user's own, else the learned one, else 23:00.
    func bedtime(beforeWorkday: Bool) -> Int {
        bedtimeMinutes ?? usualBedtime(beforeWorkday: beforeWorkday) ?? DayRingEngine.defaultBedtime
    }

    /// Bedtimes offered for the usual bedtime, 21:00 to 00:30.
    static let bedtimeChoices = Array(stride(from: 21 * 60, through: 24 * 60 + 30, by: 30))

    /// The usual workout time learned for a day with or without work, once
    /// `LearnedTimeEngine` lets it replace `planned`: a move under 45
    /// minutes or one the user took on; nil while it asks or they kept theirs.
    func learnedWorkoutMinute(workday: Bool, planned: Int) -> Int? {
        guard learns,
              let minute = (workday ? learned?.workdayTimes : learned?.dayOffTimes)?[DailyReminderKind.workout.rawValue],
              LearnedTimeEngine.decision(learned: minute, planned: planned, kind: .workout, workday: workday, schedule: self) == .use
        else { return nil }
        return minute
    }

    /// How moves are tuned for a supplement or habit.
    func tuning() -> WorkScheduleEngine.Tuning {
        tuning(nil, planned: 0)
    }

    /// How moves are tuned for `kind` set at `planned`: a learned time
    /// only once `LearnedTimeEngine` says it may replace the user's own.
    func tuning(_ kind: DailyReminderKind?, planned: Int) -> WorkScheduleEngine.Tuning {
        func usable(_ times: [String: Int]?, workday: Bool) -> Int? {
            guard learns, let kind, let minute = times?[kind.rawValue],
                  LearnedTimeEngine.decision(learned: minute, planned: planned, kind: kind, workday: workday, schedule: self) == .use
            else { return nil }
            return minute
        }
        return WorkScheduleEngine.Tuning(
            buffer: bufferMinutes,
            session: trainingMinutes,
            preferred: usable(learned?.workdayTimes, workday: true),
            preferredOff: usable(learned?.dayOffTimes, workday: false)
        )
    }
}

extension WorkSchedule {
    /// Reads a schedule saved before the newer settings existed.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decode(Bool.self, forKey: .isEnabled)
        weekly = try c.decode([Int: Shift].self, forKey: .weekly)
        extraShifts = try c.decode([String: Shift].self, forKey: .extraShifts)
        daysOff = try c.decode(Set<String>.self, forKey: .daysOff)
        commuteMinutes = try c.decode(Int.self, forKey: .commuteMinutes)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        rotationWeeks = try c.decodeIfPresent(Int.self, forKey: .rotationWeeks) ?? 1
        rotationStart = try c.decodeIfPresent(Date.self, forKey: .rotationStart)
        bufferMinutes = try c.decodeIfPresent(Int.self, forKey: .bufferMinutes) ?? WorkScheduleEngine.bufferMinutes
        trainingMinutes = try c.decodeIfPresent(Int.self, forKey: .trainingMinutes) ?? WorkScheduleEngine.trainingMinutes
        sleepMinutes = try c.decodeIfPresent(Int.self, forKey: .sleepMinutes) ?? WorkScheduleEngine.sleepMinutes
        morningMinutes = try c.decodeIfPresent(Int.self, forKey: .morningMinutes) ?? WorkScheduleEngine.morningMinutes
        bedtimeMinutes = try c.decodeIfPresent(Int.self, forKey: .bedtimeMinutes)
        adapts = try c.decodeIfPresent(Set<Area>.self, forKey: .adapts) ?? Set(Area.allCases)
        learns = try c.decodeIfPresent(Bool.self, forKey: .learns) ?? true
        pinned = try c.decodeIfPresent(Set<Learnable>.self, forKey: .pinned) ?? []
        learned = try c.decodeIfPresent(Learned.self, forKey: .learned)
        acceptedTimes = try c.decodeIfPresent(Set<String>.self, forKey: .acceptedTimes) ?? []
        ignoredTimes = try c.decodeIfPresent(Set<String>.self, forKey: .ignoredTimes) ?? []
    }
}

extension Notification.Name {
    /// Posted after the work hours are saved. Today plans around them.
    static let workScheduleDidChange = Notification.Name("atlas.workScheduleDidChange")
}
