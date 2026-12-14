import Foundation

/// What moved each day's energy, kept by day for the weekly recap's "what
/// drained you most". Today's entry is overwritten on every energy
/// refresh, so a day ends holding its last reading. On this device only.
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
        stored[DayKey.dashed(date, calendar: calendar)] = Dictionary(day.factors.map { ($0.factor.rawValue, $0.points) }, uniquingKeysWith: +)
        let kept = stored.keys.sorted().suffix(keepDays)
        stored = stored.filter { kept.contains($0.key) }
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: key)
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
