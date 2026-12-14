import Foundation

/// What moved each day's energy, kept by day for the weekly recap's "what
/// drained you most". Each refresh keeps, per factor, the furthest it has
/// moved the day so far: a running total's end-of-day size, and a passing
/// effect's (a meal's drowsy spell, caffeine) worst moment, whenever the
/// app was last opened. On this device only.
enum EnergyHistory {
    private static let key = "com.peptidesai.app.energyHistory.v1"
    /// Days kept, enough for the recap week and the one before.
    static let keepDays = 21

    /// Points each factor moved the battery, by factor name, per day
    /// (`yyyy-MM-dd`).
    static func days(in defaults: UserDefaults = .standard) -> [String: [String: Int]] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: [String: Int]].self, from: data)) ?? [:]
    }

    static func record(_ day: BodyEnergyEngine.Day, on date: Date, calendar: Calendar = .current, in defaults: UserDefaults = .standard) {
        var stored = days(in: defaults)
        let dayKey = DayKey.dashed(date, calendar: calendar)
        var factors = stored[dayKey] ?? [:]
        for contribution in day.factors {
            let held = factors[contribution.factor.rawValue] ?? 0
            factors[contribution.factor.rawValue] = abs(contribution.points) > abs(held) ? contribution.points : held
        }
        stored[dayKey] = factors
        let kept = stored.keys.sorted().suffix(keepDays)
        stored = stored.filter { kept.contains($0.key) }
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: Self.key)
    }

    static func erase(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }

    /// The days in `range`, keyed by start of day, from stored day keys.
    static func days(_ stored: [String: [String: Int]], in range: Range<Date>, calendar: Calendar) -> [Date: [String: Int]] {
        var result: [Date: [String: Int]] = [:]
        for (key, factors) in stored {
            guard let date = DayKey.date(dashed: key, calendar: calendar).map(calendar.startOfDay), range.contains(date) else { continue }
            result[date] = factors
        }
        return result
    }
}
