import Foundation

/// The routine the user trains on a weekday: legs every Monday, upper
/// body every Thursday. It leads the suggestion over the plain rotation
/// once it has held on most of the last six such weekdays. Pure, so the
/// rule is pinned by a test.
enum UsualRoutineEngine {
    static let windowDays = 42
    /// Fewest times the routine was trained on that weekday.
    static let minimumSessions = 3
    /// A routine trained this recently is resting, whatever the weekday says.
    static let restDays = 2

    /// The routine usually trained on `day`'s weekday, among `ready`.
    /// Nil when no routine holds that weekday, or it was trained in the
    /// last `restDays` days.
    static func usualRoutine(
        on day: Date,
        ready: Set<UUID>,
        history: [(start: Date, routineID: UUID)],
        calendar: Calendar
    ) -> UUID? {
        let start = calendar.startOfDay(for: day)
        guard let since = calendar.date(byAdding: .day, value: -windowDays, to: start),
              let restStart = calendar.date(byAdding: .day, value: -restDays, to: start),
              let dayEnd = calendar.date(byAdding: .day, value: 1, to: start)
        else { return nil }
        let weekday = calendar.component(.weekday, from: start)
        let recent = history.filter { $0.start >= since && $0.start < start && ready.contains($0.routineID) }
        // One session per weekday date: the day's first.
        let sameWeekday = Dictionary(
            grouping: recent.filter { calendar.component(.weekday, from: $0.start) == weekday },
            by: { calendar.startOfDay(for: $0.start) }
        ).compactMap { $0.value.min { $0.start < $1.start }?.routineID }
        let counts = Dictionary(sameWeekday.map { ($0, 1) }, uniquingKeysWith: +)
        guard let (routine, count) = counts.max(by: { $0.value < $1.value }),
              count >= minimumSessions, count * 2 > sameWeekday.count,
              // Today counts as rest too: a routine already done today
              // isn't suggested again.
              !history.contains(where: { $0.routineID == routine && $0.start >= restStart && $0.start < dayEnd })
        else { return nil }
        return routine
    }
}
