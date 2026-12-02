import Foundation

/// Turns a reminder's weekly slots into notification triggers that keep
/// firing whether or not Atlas is opened again.
///
/// Repeating calendar triggers carry a reminder indefinitely, where a
/// rolling window of one-shots went silent a few days after the last
/// launch. A repeat cannot skip a single day, so a slot whose next
/// occurrence is already done becomes a one-shot a week later instead;
/// the next re-plan after that occurrence restores the repeat.
///
/// That one-shot is the limit of the approach: once it has fired, its
/// weekday stays quiet until Atlas is opened again, so a skipped weekday
/// goes silent after more than a week without a launch. Every other
/// weekday keeps repeating.
enum ReminderTriggerEngine {
    /// Every slot's next occurrence falls within this many days.
    static let horizonDays = 7

    /// A weekly time slot. `weekday` is a `Calendar` weekday, 1 = Sunday.
    struct Slot: Hashable, Sendable {
        let weekday: Int
        let hour: Int
        let minute: Int
    }

    struct Trigger: Equatable, Sendable {
        /// Stable per slot, so it can end a request identifier: "everyday"
        /// for one every-day repeat, otherwise "w" plus the weekday.
        let key: String
        let components: DateComponents
        let repeats: Bool
        let nextFireDate: Date
    }

    /// One every-day repeat when all seven weekdays share a time and
    /// nothing is skipped, which keeps a daily reminder to one of iOS's
    /// 64 pending slots; otherwise one trigger per weekday. Soonest first.
    ///
    /// - Parameters:
    ///   - isSkipped: whether the occurrence at the given date is already
    ///     done. Only asked about each slot's next occurrence.
    ///   - moved: where a slot's next occurrence really rings: itself, or
    ///     another time that day when that one day differs from the usual
    ///     week (a single shift at work), or nil when that day has no room
    ///     for it. A moved occurrence becomes a one-shot, like a skipped
    ///     one; the next re-plan after it restores the repeat.
    static func triggers(
        for slots: [Slot],
        now: Date,
        calendar: Calendar,
        isSkipped: (Date) -> Bool,
        moved: (Date) -> Date? = { $0 }
    ) -> [Trigger] {
        let upcoming = Set(slots).compactMap { slot -> (slot: Slot, next: Date, skipped: Bool, movedTo: Date?)? in
            guard let next = calendar.nextDate(after: now, matching: weekly(slot), matchingPolicy: .nextTime) else { return nil }
            guard let target = moved(next) else { return (slot, next, true, nil) }
            if target == next { return (slot, next, isSkipped(next), nil) }
            // Moved to before now: that day's chance has passed.
            let skipped = target <= now || isSkipped(target)
            return (slot, next, skipped, skipped ? nil : target)
        }
        let times = Set(upcoming.map { $0.slot.hour * 60 + $0.slot.minute })
        let coversEveryDay = Set(upcoming.map { $0.slot.weekday }) == Set(1...7) && times.count == 1
        let isPlain = !upcoming.contains { $0.skipped || $0.movedTo != nil }
        if coversEveryDay, isPlain, let first = upcoming.min(by: { $0.next < $1.next }) {
            return [Trigger(
                key: "everyday",
                components: DateComponents(hour: first.slot.hour, minute: first.slot.minute),
                repeats: true,
                nextFireDate: first.next
            )]
        }
        return upcoming
            .compactMap { item -> Trigger? in
                if let target = item.movedTo {
                    return oneShot(key: "w\(item.slot.weekday)", at: target, calendar: calendar)
                }
                return trigger(for: item.slot, next: item.next, skipped: item.skipped, calendar: calendar)
            }
            .sorted { ($0.nextFireDate, $0.key) < ($1.nextFireDate, $1.key) }
    }

    private static func oneShot(key: String, at date: Date, calendar: Calendar) -> Trigger {
        Trigger(
            key: key,
            components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date),
            repeats: false,
            nextFireDate: date
        )
    }

    /// Keeps each reminder's triggers whole, in the given priority order,
    /// while their combined size fits in `limit`: cutting a reminder to
    /// some of its weekdays would silence the rest until the next launch.
    /// A reminder that does not fit whole falls back to its next
    /// occurrence alone, as a one-shot, so ticking a few reminders off
    /// early (seven triggers each) can't push another out entirely; the
    /// next re-plan restores its repeats. Only one that can't fit even
    /// that is dropped.
    static func capped<Owner>(
        _ groups: [(owner: Owner, triggers: [Trigger])],
        limit: Int,
        calendar: Calendar
    ) -> [(owner: Owner, trigger: Trigger)] {
        var kept: [(owner: Owner, trigger: Trigger)] = []
        for group in groups {
            let room = limit - kept.count
            if group.triggers.count <= room {
                kept += group.triggers.map { (owner: group.owner, trigger: $0) }
            } else if room > 0, let next = nextOccurrence(of: group.triggers, calendar: calendar) {
                kept.append((owner: group.owner, trigger: next))
            }
        }
        return kept
    }

    /// The soonest of `triggers` as a dated one-shot.
    private static func nextOccurrence(of triggers: [Trigger], calendar: Calendar) -> Trigger? {
        guard let soonest = triggers.min(by: { $0.nextFireDate < $1.nextFireDate }) else { return nil }
        return Trigger(
            key: soonest.key,
            components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: soonest.nextFireDate),
            repeats: false,
            nextFireDate: soonest.nextFireDate
        )
    }

    private static func trigger(for slot: Slot, next: Date, skipped: Bool, calendar: Calendar) -> Trigger? {
        let key = "w\(slot.weekday)"
        guard skipped else {
            return Trigger(key: key, components: weekly(slot), repeats: true, nextFireDate: next)
        }
        guard let following = calendar.date(byAdding: .day, value: 7, to: next),
              let fireDate = calendar.date(bySettingHour: slot.hour, minute: slot.minute, second: 0, of: following)
        else { return nil }
        return Trigger(
            key: key,
            components: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate),
            repeats: false,
            nextFireDate: fireDate
        )
    }

    private static func weekly(_ slot: Slot) -> DateComponents {
        DateComponents(hour: slot.hour, minute: slot.minute, weekday: slot.weekday)
    }
}
