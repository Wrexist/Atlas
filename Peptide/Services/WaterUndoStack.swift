import Foundation

/// The water adds a screen has logged, newest last, so a minus or Undo
/// can take back several taps in a row instead of only the last one.
struct WaterUndoStack: Equatable {
    /// Plenty for a burst of mistaken taps without growing forever.
    static let capacity = 20
    /// Below this a day's total is rounding noise, not water.
    private static let emptyEpsilon = 1e-6

    private(set) var logs: [WaterGlassLog] = []

    mutating func push(_ log: WaterGlassLog) {
        logs.append(log)
        if logs.count > Self.capacity { logs.removeFirst(logs.count - Self.capacity) }
    }

    /// Whether an add logged on `day` can still be taken back: the day
    /// must still hold water, since another surface or device may have
    /// removed it since.
    func canUndo(on day: Date, dayTotal: Double, calendar: Calendar = .current) -> Bool {
        dayTotal > Self.emptyEpsilon && logs.contains { calendar.isDate($0.date, inSameDayAs: day) }
    }

    /// The add `popLatest` would take back next on `day`, if any.
    func latest(on day: Date, dayTotal: Double, calendar: Calendar = .current) -> WaterGlassLog? {
        guard canUndo(on: day, dayTotal: dayTotal, calendar: calendar) else { return nil }
        return logs.last { calendar.isDate($0.date, inSameDayAs: day) }
    }

    /// Pops the newest add logged on `day`, capped at what the day still
    /// holds (water removed elsewhere since). Nil when there is none.
    mutating func popLatest(on day: Date, dayTotal: Double, calendar: Calendar = .current) -> WaterGlassLog? {
        guard dayTotal > Self.emptyEpsilon,
              let index = logs.lastIndex(where: { calendar.isDate($0.date, inSameDayAs: day) })
        else { return nil }
        let log = logs.remove(at: index)
        return WaterGlassLog(fluidOunces: min(log.fluidOunces, dayTotal), date: log.date)
    }

    /// What a minus tap takes away on `day`: the newest add from this
    /// stack, else one glass logged at `fallbackDate`, so water from an
    /// earlier session or another device can still be lowered. Never more
    /// than the day holds; nil when it holds none.
    mutating func nextRemoval(
        on day: Date,
        dayTotal: Double,
        glass: Double,
        fallbackDate: Date,
        calendar: Calendar = .current
    ) -> WaterGlassLog? {
        if let log = popLatest(on: day, dayTotal: dayTotal, calendar: calendar) { return log }
        guard dayTotal > Self.emptyEpsilon else { return nil }
        return WaterGlassLog(fluidOunces: min(glass, dayTotal), date: fallbackDate)
    }
}
