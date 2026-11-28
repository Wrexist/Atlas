import Foundation

/// Daily Apple Health readings for the screenshot demo, which runs on a
/// simulator with no Apple Watch. The Sleep card and Today's rings show
/// demo values there, so the biomarker cards and Biological Age read
/// these instead of the empty store: one screen must not say "appear here
/// once data arrives" beside a card full of nights.
///
/// The last 14 nights average the Sleep card's demo 5 h 56 min and the
/// newest is Today's 6.9 h. HRV climbs and resting heart rate eases over
/// the months, so the trend reads as a long-running user's.
enum BiologyDemoSeries {

    /// Hours asleep, oldest to newest over a fortnight, repeated further back.
    static let sleepFortnight: [Double] = [5.4, 6.1, 5.6, 6.4, 5.6, 6.2, 5.6, 5.9, 5.4, 6.3, 5.9, 6.0, 5.7, 6.9]

    /// The demo series for one biomarker card, oldest first; nil for the
    /// ones that don't come from a wearable.
    static func series(
        for biomarker: Biomarker,
        days: Int,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [(date: Date, value: Double)]? {
        let values: [BiologicalAgeEngine.DailyValue]
        switch biomarker {
        case .hrvBaseline:   values = daily(days: days, now: now, calendar: calendar, value: hrv)
        case .rhrBaseline:   values = daily(days: days, now: now, calendar: calendar, value: restingHeartRate)
        case .sleepBaseline: values = daily(days: days, now: now, calendar: calendar, value: sleepHours)
        case .stepsBaseline: values = daily(days: days, now: now, calendar: calendar, value: steps)
        case .weight, .bodyFat, .waist, .bloodPressure, .bodyTemperature, .latestLabPanel:
            return nil
        }
        return values.map { (date: $0.date, value: $0.value) }
    }

    /// What Biological Age reads from Apple Health, plus the profile's
    /// own weight log.
    static func dailySeries(
        days: Int,
        vo2Days: Int,
        weightHistory: [WeightEntry],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> BiologicalAgeEngine.DailySeries {
        BiologicalAgeEngine.DailySeries(
            hrv: daily(days: days, now: now, calendar: calendar, value: hrv),
            rhr: daily(days: days, now: now, calendar: calendar, value: restingHeartRate),
            sleepHours: daily(days: days, now: now, calendar: calendar, value: sleepHours),
            steps: daily(days: days, now: now, calendar: calendar, value: steps),
            vo2Max: daily(days: vo2Days, now: now, calendar: calendar, value: vo2Max),
            weightKg: weightHistory.map { .init(date: $0.date, value: $0.kg) }
        )
    }

    // MARK: - Readings by days before today

    /// One value per day that has one, oldest first. `value` takes the
    /// number of days before today (0 is today).
    private static func daily(
        days: Int,
        now: Date,
        calendar: Calendar,
        value: (Int) -> Double?
    ) -> [BiologicalAgeEngine.DailyValue] {
        let today = calendar.startOfDay(for: now)
        return (0..<max(0, days)).reversed().compactMap { daysAgo in
            guard let reading = value(daysAgo),
                  let date = calendar.date(byAdding: .day, value: -daysAgo, to: today) else { return nil }
            return .init(date: date, value: reading)
        }
    }

    private static func hrv(_ daysAgo: Int) -> Double? {
        (58 - 0.1 * Double(daysAgo) + 3 * sin(Double(daysAgo) * 1.3)).rounded()
    }

    private static func restingHeartRate(_ daysAgo: Int) -> Double? {
        (55 + 0.025 * Double(daysAgo) + 1.5 * sin(Double(daysAgo) * 0.9)).rounded()
    }

    private static func sleepHours(_ daysAgo: Int) -> Double? {
        sleepFortnight[sleepFortnight.count - 1 - daysAgo % sleepFortnight.count]
    }

    /// Steps add up through the day, so today has no finished total yet.
    private static func steps(_ daysAgo: Int) -> Double? {
        guard daysAgo > 0 else { return nil }
        return (8_600 + 1_400 * sin(Double(daysAgo) * 0.7)).rounded()
    }

    /// Apple Watch writes cardio fitness only after an outdoor workout.
    private static func vo2Max(_ daysAgo: Int) -> Double? {
        guard daysAgo % 5 == 2 else { return nil }
        return 44.5 - 0.01 * Double(daysAgo)
    }
}
