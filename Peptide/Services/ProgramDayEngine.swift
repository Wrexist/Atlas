import Foundation

/// Where today sits in the training period, and what day 1 still needs.
enum ProgramDayEngine {
    enum Status: Equatable {
        case upcoming(daysUntil: Int)
        case running(day: Int, length: Int)
        case finished(length: Int)
    }

    /// A day-one weigh-in or photo counts from the evening before (31
    /// December for a 1 January start) through the day after.
    static let dayOneLeadDays = 1
    static let dayOneGraceDays = 1

    static func status(of plan: ProgramPlan, on date: Date, calendar: Calendar) -> Status {
        let offset = dayIndex(of: date, in: plan, calendar: calendar)
        if offset < 0 { return .upcoming(daysUntil: -offset) }
        if offset >= plan.lengthDays { return .finished(length: plan.lengthDays) }
        return .running(day: offset + 1, length: plan.lengthDays)
    }

    /// The period's last day, the goal date it counts toward.
    static func lastDay(of plan: ProgramPlan, calendar: Calendar) -> Date {
        let start = plan.start(in: calendar)
        return calendar.date(byAdding: .day, value: plan.lengthDays - 1, to: start) ?? start
    }

    /// The day before counts from this hour: the evening.
    static let eveningStartHour = 17

    /// Whether `date` falls in the window where day 1's weigh-in, photos
    /// and waist belong. The day before opens at `eveningStartHour`, so
    /// the prompt only asks when a weigh-in or photo will count.
    static func isDayOneWindow(_ plan: ProgramPlan, on date: Date, calendar: Calendar) -> Bool {
        let index = dayIndex(of: date, in: plan, calendar: calendar)
        if index < 0 {
            return index >= -dayOneLeadDays && calendar.component(.hour, from: date) >= eveningStartHour
        }
        return index <= dayOneGraceDays
    }

    /// The weigh-in day 1 compares against: the start day's own, else the
    /// evening before's, else the first one the day after. A weigh-in on
    /// day 2 never replaces day 1's.
    static func baselineWeight(_ history: [WeightEntry], plan: ProgramPlan, calendar: Calendar) -> WeightEntry? {
        func on(_ index: Int) -> [WeightEntry] {
            history.filter { dayIndex(of: $0.date, in: plan, calendar: calendar) == index }
        }
        return on(0).max { $0.date < $1.date }
            ?? on(-dayOneLeadDays).filter { calendar.component(.hour, from: $0.date) >= eveningStartHour }.max { $0.date < $1.date }
            ?? on(dayOneGraceDays).min { $0.date < $1.date }
    }

    /// True on the day before day 1, before the evening: a weigh-in made
    /// now wouldn't count as day 1's yet.
    static func isBeforeEveningWeighIn(_ plan: ProgramPlan, on date: Date, calendar: Calendar) -> Bool {
        dayIndex(of: date, in: plan, calendar: calendar) == -dayOneLeadDays
            && calendar.component(.hour, from: date) < eveningStartHour
    }

    /// Change in kilograms from day 1's weigh-in to the latest one on or
    /// before `date`. Nil until a later day has its own weigh-in.
    static func weightChange(_ history: [WeightEntry], plan: ProgramPlan, on date: Date, calendar: Calendar) -> Double? {
        guard let baseline = baselineWeight(history, plan: plan, calendar: calendar),
              let latest = history.filter({ $0.date <= date }).max(by: { $0.date < $1.date }),
              !calendar.isDate(latest.date, inSameDayAs: baseline.date),
              latest.date > baseline.date
        else { return nil }
        return latest.kg - baseline.kg
    }

    struct DayOne: Equatable {
        var weighed: Bool
        var photographed: Bool
        var waist: Bool
        var isComplete: Bool { weighed && photographed && waist }
    }

    static func dayOne(
        _ plan: ProgramPlan,
        weights: [WeightEntry],
        photoFilenames: [String],
        calendar: Calendar
    ) -> DayOne {
        DayOne(
            weighed: baselineWeight(weights, plan: plan, calendar: calendar) != nil,
            photographed: photoFilenames.contains { name in
                ProgressPhotoMetadata.date(forFilename: name).map { isDayOneWindow(plan, on: $0, calendar: calendar) } ?? false
            },
            waist: plan.waistLogged
        )
    }

    /// The coming 1 January when it's December, else the start of today:
    /// a plan made in December is almost always for the new year.
    static func defaultStart(now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        guard calendar.component(.month, from: today) == 12,
              let nextYear = calendar.date(byAdding: .year, value: 1, to: today),
              let newYear = calendar.date(from: DateComponents(year: calendar.component(.year, from: nextYear), month: 1, day: 1))
        else { return today }
        return newYear
    }

    /// The photo day 1 compares against, picked like its weigh-in: the
    /// start day's last, else the evening before's, else the first one
    /// the day after.
    static func startPhoto(_ filenames: [String], plan: ProgramPlan, calendar: Calendar) -> String? {
        let dated = filenames.compactMap { name in
            ProgressPhotoMetadata.date(forFilename: name).map { (name: name, date: $0) }
        }
        func on(_ index: Int) -> [(name: String, date: Date)] {
            dated.filter { dayIndex(of: $0.date, in: plan, calendar: calendar) == index }
        }
        let photo = on(0).max { $0.date < $1.date }
            ?? on(-dayOneLeadDays).filter { calendar.component(.hour, from: $0.date) >= eveningStartHour }.max { $0.date < $1.date }
            ?? on(dayOneGraceDays).min { $0.date < $1.date }
        return photo?.name
    }

    /// The photo the compare view opens against: day 1's when there is
    /// one, else whichever end of the timeline lies further from
    /// `primary`, since "today vs. the oldest" is the striking one.
    static func comparePhoto(for primary: String, in filenames: [String], startPhoto: String?) -> String? {
        if let startPhoto, startPhoto != primary, filenames.contains(startPhoto) { return startPhoto }
        guard filenames.count >= 2 else { return nil }
        guard let primaryIndex = filenames.firstIndex(of: primary) else { return filenames.first }
        let distanceToFirst = primaryIndex
        let distanceToLast = (filenames.count - 1) - primaryIndex
        return distanceToFirst > distanceToLast ? filenames.first : filenames.last
    }

    /// Where a chart spanning `domain` marks day 1, or nil when there's
    /// no plan or day 1 falls outside it. The domain's end is exclusive:
    /// it's the midnight after the last charted day.
    static func chartMarker(for plan: ProgramPlan?, in domain: ClosedRange<Date>, calendar: Calendar) -> Date? {
        guard let start = plan?.start(in: calendar),
              start >= domain.lowerBound, start < domain.upperBound
        else { return nil }
        return start
    }

    /// Days from day 1 to `date`: 0 on day 1, negative before it.
    private static func dayIndex(of date: Date, in plan: ProgramPlan, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: plan.start(in: calendar), to: calendar.startOfDay(for: date)).day ?? 0
    }
}
