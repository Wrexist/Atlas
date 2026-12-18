import Foundation

/// Places supplements on the day: which moment each belongs to given its
/// catalog timing, which pairs on the list clash (taken closer than they
/// should be) and which go well together. Moments take their clock time
/// from the user's meal and workout reminder times, so the plan moves
/// with them.
enum SupplementPlanEngine {

    /// How long before the user's bedtime the bedtime moment is, the
    /// same lead as the wind-down reminder (`BedtimeReminderScheduler`).
    static let bedtimeLeadMinutes = 30

    /// The clock time of each moment, as minutes after midnight.
    struct Times: Equatable, Sendable {
        let breakfast: Int
        let lunch: Int
        let dinner: Int
        let workout: Int
        /// The user's bedtime that evening, minutes after its midnight
        /// (past 1440 is after midnight). Nil when not known.
        let bedtime: Int?

        init(breakfast: Int, lunch: Int, dinner: Int, workout: Int, bedtime: Int? = nil) {
            self.breakfast = breakfast
            self.lunch = lunch
            self.dinner = dinner
            self.workout = workout
            self.bedtime = bedtime
        }

        init(settings: DailyReminderSettings, bedtime: Int? = nil) {
            let minute = { (kind: DailyReminderKind) -> Int in
                let slot = settings.slot(kind)
                return slot.hour * 60 + slot.minute
            }
            self.init(
                breakfast: minute(.breakfast), lunch: minute(.lunch),
                dinner: minute(.dinner), workout: minute(.workout), bedtime: bedtime
            )
        }

        func minute(of moment: SupplementMoment) -> Int {
            switch moment {
            case .fasted:     max(breakfast - 30, 0)
            case .breakfast:  breakfast
            case .lunch:      lunch
            case .preWorkout: max(workout - 45, 0)
            case .dinner:     dinner
            case .bedtime:    bedtime.map { (($0 - SupplementPlanEngine.bedtimeLeadMinutes) % 1440 + 1440) % 1440 }
                ?? min(max(dinner + 180, 21 * 60), 22 * 60 + 30)
            }
        }

        /// The moments on one day: each meal and the workout where its
        /// own reminder rings that day (see
        /// `DailyReminderEngine.firedMinute`), and bedtime from that
        /// evening's, so a supplement taken with lunch rings with the
        /// lunch reminder. `blocks` gives the day's work for a schedule;
        /// `beforeWorkday` whether the next day is one.
        func firing(
            work: WorkSchedule?,
            beforeWorkday: Bool,
            blocks: (WorkSchedule?) -> [WorkScheduleEngine.Block]
        ) -> Times {
            Times(
                breakfast: DailyReminderEngine.firedMinute(.breakfast, planned: breakfast, work: work, blocks: blocks) ?? breakfast,
                lunch: DailyReminderEngine.firedMinute(.lunch, planned: lunch, work: work, blocks: blocks) ?? lunch,
                dinner: DailyReminderEngine.firedMinute(.dinner, planned: dinner, work: work, blocks: blocks) ?? dinner,
                workout: DailyReminderEngine.firedMinute(.workout, planned: workout, work: work, blocks: blocks) ?? workout,
                bedtime: SupplementPlanEngine.bedtime(work: work, beforeWorkday: beforeWorkday) ?? bedtime
            )
        }
    }

    /// The bedtime the evening before a workday or a day off: the
    /// user's own, else the learned one, as the evening close picks it.
    /// Nil when neither is known or bedtime doesn't follow work.
    static func bedtime(work: WorkSchedule?, beforeWorkday: Bool) -> Int? {
        guard let sleep = work?.planning(.bedtime) else { return nil }
        return sleep.bedtimeMinutes ?? sleep.usualBedtime(beforeWorkday: beforeWorkday)
    }

    /// Tonight's bedtime, the evening of `now`: the one the wind-down
    /// rings for. The evening close's pick wins, else the planned one,
    /// moved for tomorrow's early shift and tonight's late one
    /// (`BedtimeReminderEngine.plannedBedtime`), so a bedtime supplement
    /// never asks while the user is still at work.
    static func bedtime(
        work: WorkSchedule?,
        tonight now: Date,
        calendar: Calendar,
        closed: EveningClose? = nil
    ) -> Int? {
        closed?.bedtimeMinute ?? BedtimeReminderEngine.plannedBedtime(work: work, evening: now, calendar: calendar)
    }

    /// The cut-off a supplement with caffeine is set past: the latest a
    /// usual coffee still leaves sleep alone (`CaffeineEngine.lastCup`)
    /// before `bedtime`, minutes after `day`'s midnight (past 1440 is
    /// after it). Nil without caffeine or a time, or when it's in time.
    static func caffeineCutoff(for supplement: Supplement, bedtime: Int, on day: Date, calendar: Calendar) -> Date? {
        guard let minute = supplement.minuteOfDay,
              SupplementLabelEngine.amounts(in: supplement).contains(where: { $0.id == "caffeine" && $0.amount > 0 })
        else { return nil }
        let midnight = calendar.startOfDay(for: day)
        guard let bed = calendar.date(byAdding: .minute, value: bedtime, to: midnight),
              let taken = calendar.date(byAdding: .minute, value: minute, to: midnight),
              let cutoff = CaffeineEngine.lastCup([], now: midnight, bedtime: bed),
              taken > cutoff
        else { return nil }
        return cutoff
    }

    /// `rows` for `day` with the caffeine cut-off on each one not taken
    /// yet and set past it, against tonight's bedtime, else 23:00.
    static func markingLateCaffeine(
        _ rows: [SupplementEngine.Row],
        work: WorkSchedule?,
        closed: EveningClose?,
        on day: Date,
        calendar: Calendar
    ) -> [SupplementEngine.Row] {
        let tonight = bedtime(work: work, tonight: day, calendar: calendar, closed: closed) ?? DayRingEngine.defaultBedtime
        return rows.map { row in
            guard !row.isTaken else { return row }
            var marked = row
            marked.caffeineCutoff = caffeineCutoff(for: row.supplement, bedtime: tonight, on: day, calendar: calendar)
            return marked
        }
    }

    struct Clash: Identifiable, Equatable, Sendable {
        let first: Supplement
        let second: Supplement
        let hours: Int
        let why: CatalogText
        var id: String { [first.id.uuidString, second.id.uuidString].sorted().joined() }
    }

    struct Match: Identifiable, Equatable, Sendable {
        let first: Supplement
        let second: Supplement
        let why: CatalogText
        var id: String { [first.id.uuidString, second.id.uuidString].sorted().joined() }
    }

    struct Slot: Identifiable, Equatable, Sendable {
        let moment: SupplementMoment
        let minute: Int
        let supplements: [Supplement]
        var id: SupplementMoment { moment }
    }

    // MARK: - Moments

    /// Where a timing may go, best first.
    static func moments(for timing: SupplementCatalogEntry.Timing) -> [SupplementMoment] {
        switch timing {
        case .emptyStomach: [.fasted, .bedtime]
        case .withMeal:     [.breakfast, .lunch, .dinner]
        case .withFatMeal:  [.lunch, .dinner, .breakfast]
        case .morning:      [.breakfast, .fasted]
        case .evening:      [.dinner, .bedtime]
        case .bedtime:      [.bedtime]
        case .preWorkout:   [.preWorkout]
        case .anyTime:      [.breakfast, .lunch, .dinner, .bedtime]
        }
    }

    /// The moment the catalog says suits it best, ignoring the rest of
    /// the list. Nil for one the catalog doesn't know.
    static func bestMoment(for supplement: Supplement) -> SupplementMoment? {
        SupplementCatalog.entry(for: supplement).flatMap { moments(for: $0.timing).first }
    }

    // MARK: - Suggesting

    /// A moment for every supplement the catalog knows, keeping pairs that
    /// should be apart at least their hours apart and putting a good match
    /// in the same moment where its timing allows. The least flexible go
    /// first so they get their best moment. One the catalog doesn't know
    /// keeps the moment it has.
    static func suggestion(for supplements: [Supplement], times: Times) -> [UUID: SupplementMoment] {
        let known = supplements.compactMap { supplement in
            SupplementCatalog.entry(for: supplement).map { (supplement: supplement, entry: $0) }
        }
        .sorted { lhs, rhs in
            let left = moments(for: lhs.entry.timing).count
            let right = moments(for: rhs.entry.timing).count
            return left != right ? left < right : lhs.supplement.createdAt < rhs.supplement.createdAt
        }

        var placed: [(entry: SupplementCatalogEntry, moment: SupplementMoment)] = []
        var plan: [UUID: SupplementMoment] = [:]
        for item in known {
            let allowed = moments(for: item.entry.timing)
            let fits = { (moment: SupplementMoment) -> Bool in
                placed.allSatisfy { other in
                    guard let hours = separationHours(item.entry, other.entry) else { return true }
                    return LearnedTimeEngine.distance(times.minute(of: moment), times.minute(of: other.moment)) >= hours * 60
                }
            }
            let partnerMoments = placed.filter { pairs(item.entry, $0.entry) }.map(\.moment)
            let choice = partnerMoments.first(where: fits)
                ?? allowed.first(where: fits)
                ?? allowed.first
                ?? .breakfast
            placed.append((entry: item.entry, moment: choice))
            plan[item.supplement.id] = choice
        }
        for supplement in supplements where plan[supplement.id] == nil {
            if let moment = supplement.moment { plan[supplement.id] = moment }
        }
        return plan
    }

    /// The list with `plan` applied: each planned supplement gets its
    /// moment and that moment's time. Reminder switches are kept.
    static func applying(
        _ plan: [UUID: SupplementMoment],
        to supplements: [Supplement],
        times: Times
    ) -> [Supplement] {
        supplements.map { supplement in
            guard let moment = plan[supplement.id] else { return supplement }
            var copy = supplement
            copy.moment = moment
            copy.minuteOfDay = times.minute(of: moment)
            return copy
        }
    }

    /// Whether applying the suggestion would change anything.
    static func differs(_ plan: [UUID: SupplementMoment], from supplements: [Supplement]) -> Bool {
        supplements.contains { supplement in
            plan[supplement.id].map { $0 != supplement.moment } ?? false
        }
    }

    /// Every supplement with a moment, its `minuteOfDay` set to that
    /// moment's time today. Run before reminders are planned, so a moved
    /// lunch moves the "with lunch" reminder too.
    static func resolvingTimes(_ supplements: [Supplement], times: Times) -> [Supplement] {
        supplements.map { supplement in
            guard let moment = supplement.moment else { return supplement }
            var copy = supplement
            copy.minuteOfDay = times.minute(of: moment)
            return copy
        }
    }

    // MARK: - The day

    /// The moments that hold at least one supplement, in clock order.
    static func slots(_ supplements: [Supplement], times: Times) -> [Slot] {
        SupplementMoment.allCases
            .map { moment in
                Slot(
                    moment: moment,
                    minute: times.minute(of: moment),
                    supplements: supplements.filter { $0.moment == moment }
                )
            }
            .filter { !$0.supplements.isEmpty }
            .sorted { ($0.minute, $0.moment.rawValue) < ($1.minute, $1.moment.rawValue) }
    }

    /// Pairs on the list taken closer together than the catalog advises.
    /// Supplements without a time can't clash.
    static func clashes(_ supplements: [Supplement], times: Times) -> [Clash] {
        var clashes: [Clash] = []
        for (index, first) in supplements.enumerated() {
            guard let firstMinute = minute(of: first, times: times),
                  let firstEntry = SupplementCatalog.entry(for: first) else { continue }
            for second in supplements[(index + 1)...] {
                guard let secondMinute = minute(of: second, times: times),
                      let secondEntry = SupplementCatalog.entry(for: second),
                      let rule = separation(firstEntry, secondEntry),
                      LearnedTimeEngine.distance(firstMinute, secondMinute) < rule.hours * 60
                else { continue }
                clashes.append(Clash(first: first, second: second, hours: rule.hours, why: rule.why))
            }
        }
        return clashes
    }

    /// Pairs on the list that go well together and are taken in the same
    /// moment.
    static func matches(_ supplements: [Supplement]) -> [Match] {
        var matches: [Match] = []
        for (index, first) in supplements.enumerated() {
            guard let moment = first.moment, let firstEntry = SupplementCatalog.entry(for: first) else { continue }
            for second in supplements[(index + 1)...] where second.moment == moment {
                guard let secondEntry = SupplementCatalog.entry(for: second),
                      let why = pairing(firstEntry, secondEntry)
                else { continue }
                matches.append(Match(first: first, second: second, why: why))
            }
        }
        return matches
    }

    // MARK: - Catalog relations

    private static func minute(of supplement: Supplement, times: Times) -> Int? {
        supplement.moment.map(times.minute(of:)) ?? supplement.minuteOfDay
    }

    private static func separation(
        _ first: SupplementCatalogEntry,
        _ second: SupplementCatalogEntry
    ) -> SupplementCatalogEntry.Separation? {
        first.separateFrom.first { $0.id == second.id } ?? second.separateFrom.first { $0.id == first.id }
    }

    private static func separationHours(_ first: SupplementCatalogEntry, _ second: SupplementCatalogEntry) -> Int? {
        separation(first, second)?.hours
    }

    private static func pairing(_ first: SupplementCatalogEntry, _ second: SupplementCatalogEntry) -> CatalogText? {
        first.pairsWith.first { $0.id == second.id }?.why ?? second.pairsWith.first { $0.id == first.id }?.why
    }

    private static func pairs(_ first: SupplementCatalogEntry, _ second: SupplementCatalogEntry) -> Bool {
        pairing(first, second) != nil
    }
}
