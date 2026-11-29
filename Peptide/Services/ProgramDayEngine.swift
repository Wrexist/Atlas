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
        let offset = days(from: plan.start, to: date, calendar: calendar)
        if offset < 0 { return .upcoming(daysUntil: -offset) }
        if offset >= plan.lengthDays { return .finished(length: plan.lengthDays) }
        return .running(day: offset + 1, length: plan.lengthDays)
    }

    /// The period's last day, the goal date it counts toward.
    static func lastDay(of plan: ProgramPlan, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: plan.start)
        return calendar.date(byAdding: .day, value: plan.lengthDays - 1, to: start) ?? start
    }

    /// Whether `date` falls in the window where day 1's weigh-in, photos
    /// and waist belong.
    static func isDayOneWindow(_ plan: ProgramPlan, on date: Date, calendar: Calendar) -> Bool {
        (-dayOneLeadDays...dayOneGraceDays).contains(days(from: plan.start, to: date, calendar: calendar))
    }

    /// The weigh-in day 1 compares against: the latest one in the day-one
    /// window, so a redo on the morning itself replaces last night's.
    static func baselineWeight(_ history: [WeightEntry], plan: ProgramPlan, calendar: Calendar) -> WeightEntry? {
        history
            .filter { isDayOneWindow(plan, on: $0.date, calendar: calendar) }
            .max { $0.date < $1.date }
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

    /// The coming 1 January when it's December, else the start of today,
    /// so the first plan defaults to the start Isac is aiming at.
    static func defaultStart(now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        guard calendar.component(.month, from: today) == 12,
              let nextYear = calendar.date(byAdding: .year, value: 1, to: today),
              let newYear = calendar.date(from: DateComponents(year: calendar.component(.year, from: nextYear), month: 1, day: 1))
        else { return today }
        return newYear
    }

    private static func days(from start: Date, to date: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: date)).day ?? 0
    }
}
